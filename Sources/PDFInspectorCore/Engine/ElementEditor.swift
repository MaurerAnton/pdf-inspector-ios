// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation

/// Page-space edit for one element: translate by dx,dy, scale by scaleX,scaleY
/// about the element's lower-left, recolor, and/or replace text.
public struct EditRequest: Equatable, Sendable {
    public var dx: Float
    public var dy: Float
    public var scaleX: Float
    public var scaleY: Float
    public var fillArgb: UInt32?
    public var strokeArgb: UInt32?
    public var newText: String?
    public var fontEntryId: String?

    public init(
        dx: Float = 0,
        dy: Float = 0,
        scaleX: Float = 1,
        scaleY: Float = 1,
        fillArgb: UInt32? = nil,
        strokeArgb: UInt32? = nil,
        newText: String? = nil,
        fontEntryId: String? = nil
    ) {
        self.dx = dx
        self.dy = dy
        self.scaleX = scaleX
        self.scaleY = scaleY
        self.fillArgb = fillArgb
        self.strokeArgb = strokeArgb
        self.newText = newText
        self.fontEntryId = fontEntryId
    }
}

/// What the edit form may offer for a given node.
public struct EditCaps: Equatable, Sendable {
    public let canGeom: Bool
    public let canFill: Bool
    public let canStroke: Bool
    public let canText: Bool

    public init(canGeom: Bool, canFill: Bool, canStroke: Bool, canText: Bool) {
        self.canGeom = canGeom
        self.canFill = canFill
        self.canStroke = canStroke
        self.canText = canText
    }
}

public enum EditResult: Equatable, Sendable {
    case applied(tokens: [PDFObject])
    case noChange
    case degenerate
    case textEncodeFailed(chars: String?)
}

/// Utilities for parsing and writing PDF `/ToUnicode` CMaps.
public enum CMapCodec {
    /// Parses a `/ToUnicode` CMap byte stream (`beginbfchar` and `beginbfrange`) into a code -> Unicode string table.
    public static func parse(_ bytes: [UInt8]) -> [UInt16: String] {
        var map: [UInt16: String] = [:]
        let scanner = PDFScanner(bytes: bytes)
        var mode = ""
        var pending: [PDFObject] = []

        while !scanner.isAtEnd {
            guard let obj = scanner.readObject(allowStream: false, parser: nil, contentStreamMode: true) else {
                break
            }
            if let op = obj.opName {
                switch op {
                case "beginbfchar":
                    mode = "bfchar"
                    pending.removeAll(keepingCapacity: true)
                case "endbfchar":
                    mode = ""
                    var i = 0
                    while i + 1 < pending.count {
                        if case .string(let srcBytes) = pending[i],
                           case .string(let dstBytes) = pending[i + 1],
                           let code = parseSourceCode(srcBytes),
                           let text = decodeUnicodeBytes(dstBytes) {
                            map[code] = text
                        }
                        i += 2
                    }
                    pending.removeAll(keepingCapacity: true)
                case "beginbfrange":
                    mode = "bfrange"
                    pending.removeAll(keepingCapacity: true)
                case "endbfrange":
                    mode = ""
                    do {
                        var i = 0
                        while i + 2 < pending.count {
                            if case .string(let loBytes) = pending[i],
                               case .string(let hiBytes) = pending[i + 1],
                               let lo = parseSourceCode(loBytes),
                               let hi = parseSourceCode(hiBytes),
                               hi >= lo {
                                let count = min(Int(hi - lo) + 1, 65535)
                                switch pending[i + 2] {
                                case .string(let dstBytes):
                                    if let baseVal = parseUnicodeValue(dstBytes) {
                                        let byteWidth = max(2, dstBytes.count)
                                        for offset in 0..<count {
                                            let code = UInt16(Int(lo) + offset)
                                            let val = baseVal + UInt32(offset)
                                            if let s = unicodeString(fromValue: val, byteWidth: byteWidth) {
                                                map[code] = s
                                            }
                                        }
                                    }
                                case .array(let dsts):
                                    for offset in 0..<min(count, dsts.count) {
                                        if case .string(let dstBytes) = dsts[offset],
                                           let s = decodeUnicodeBytes(dstBytes) {
                                            let code = UInt16(Int(lo) + offset)
                                            map[code] = s
                                        }
                                    }
                                default:
                                    break
                                }
                            }
                            i += 3
                        }
                    }
                    pending.removeAll(keepingCapacity: true)
                default:
                    if mode.isEmpty {
                        pending.removeAll(keepingCapacity: true)
                    }
                }
            } else if !mode.isEmpty {
                if pending.count > 8192 {
                    pending.removeFirst(4096)
                }
                pending.append(obj)
            }
        }
        return map
    }

    /// Generates a standards-compliant `/ToUnicode` CMap stream mapping Identity-H GIDs to Unicode code points.
    public static func buildToUnicodeCMap(glyphToUnicode: [(glyphID: UInt16, unicode: UInt32)]) -> [UInt8] {
        var lines: [String] = [
            "/CIDInit /ProcSet findresource begin",
            "12 dict begin",
            "begincmap",
            "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def",
            "/CMapName /Adobe-Identity-UCS def",
            "/CMapType 2 def",
            "1 begincodespacerange",
            "<0000> <FFFF>",
            "endcodespacerange",
        ]
        let sorted = glyphToUnicode.sorted { $0.glyphID < $1.glyphID }
        var index = 0
        while index < sorted.count {
            let end = min(index + 100, sorted.count)
            let chunk = sorted[index..<end]
            lines.append("\(chunk.count) beginbfchar")
            for pair in chunk {
                let dst = formatUnicodeHex(pair.unicode)
                lines.append(String(format: "<%04X>", pair.glyphID) + " <" + dst + ">")
            }
            lines.append("endbfchar")
            index = end
        }
        lines.append("endcmap")
        lines.append("CMapName currentdict /CMap defineresource pop")
        lines.append("end")
        lines.append("end")
        return Array(lines.joined(separator: "\n").utf8)
    }

    private static func parseSourceCode(_ bytes: [UInt8]) -> UInt16? {
        guard !bytes.isEmpty else { return nil }
        if bytes.count == 1 {
            return UInt16(bytes[0])
        }
        return (UInt16(bytes[0]) << 8) | UInt16(bytes[bytes.count - 1])
    }

    private static func parseUnicodeValue(_ bytes: [UInt8]) -> UInt32? {
        guard !bytes.isEmpty, bytes.count <= 4 else { return nil }
        var val: UInt32 = 0
        for b in bytes {
            val = (val << 8) | UInt32(b)
        }
        return val
    }

    private static func decodeUnicodeBytes(_ bytes: [UInt8]) -> String? {
        guard !bytes.isEmpty else { return nil }
        if bytes.count == 1 {
            if let scalar = Unicode.Scalar(UInt32(bytes[0])) {
                return String(Character(scalar))
            }
        }
        if bytes.count % 2 == 0 {
            if let s = String(bytes: bytes, encoding: .utf16BigEndian), !s.isEmpty {
                return s
            }
        }
        if let s = String(bytes: bytes, encoding: .utf8), !s.isEmpty {
            return s
        }
        return nil
    }

    private static func unicodeString(fromValue value: UInt32, byteWidth: Int) -> String? {
        if value <= 0xFFFF, let scalar = Unicode.Scalar(value) {
            return String(Character(scalar))
        }
        if let scalar = Unicode.Scalar(value) {
            return String(Character(scalar))
        }
        // Surrogate pair encoded directly as 32-bit UTF-16BE
        if byteWidth >= 4 {
            let bytes: [UInt8] = [
                UInt8((value >> 24) & 0xFF),
                UInt8((value >> 16) & 0xFF),
                UInt8((value >> 8) & 0xFF),
                UInt8(value & 0xFF),
            ]
            return String(bytes: bytes, encoding: .utf16BigEndian)
        }
        return nil
    }

    private static func formatUnicodeHex(_ scalar: UInt32) -> String {
        if scalar <= 0xFFFF {
            return String(format: "%04X", scalar)
        }
        let v = scalar - 0x10000
        let hi = 0xD800 | ((v >> 10) & 0x3FF)
        let lo = 0xDC00 | (v & 0x3FF)
        return String(format: "%04X%04X", hi, lo)
    }
}

/// In-memory editable PDF document maintaining original page streams, incremental
/// write-back state, embedded TrueType font resources, and object-level updates
/// without external libraries.
public final class PDFDocumentSession {
    public let originalBytes: Data
    public let parser: PDFParser
    public var pageReferences: [PDFReference]
    public private(set) var pageContents: [Int: [UInt8]] = [:]
    public private(set) var updatedResourceFonts: [Int: [String: PDFFont]] = [:]
    public private(set) var nextObjectNumber: Int
    public private(set) var revision: Int = 0
    private var allocatedSubstituteFonts: [String: PDFFont] = [:]

    public init(data: Data) throws {
        self.originalBytes = data
        self.parser = try PDFParser(data: data)
        self.pageReferences = parser.pageReferences()
        var maxNum = 5
        if let root = parser.rootReference {
            maxNum = max(maxNum, root.number)
        }
        if let infoRef = parser.trailerDictionary["Info"]?.referenceValue {
            maxNum = max(maxNum, infoRef.number)
        }
        for num in parser.allObjectNumbers() {
            maxNum = max(maxNum, num)
        }
        for ref in pageReferences {
            maxNum = max(maxNum, ref.number)
            let page = parser.loadPage(reference: ref, index: 0)
            if let maxContent = page.contentObjectNumbers.max() {
                maxNum = max(maxNum, maxContent)
            }
            pageContents[ref.number] = page.contentBytes
        }
        // Also scan all object numbers from trailer Size.
        if let size = parser.trailerDictionary["Size"]?.intValue {
            maxNum = max(maxNum, size - 1)
        }
        self.nextObjectNumber = maxNum + 1
    }

    public func pageModel(at index: Int) -> PDFPageModel? {
        guard index >= 0 && index < pageReferences.count else { return nil }
        let ref = pageReferences[index]
        var model = parser.loadPage(reference: ref, index: index)
        if let override = pageContents[ref.number] {
            model = PDFPageModel(
                index: model.index,
                reference: model.reference,
                dictionary: model.dictionary,
                resources: model.resources,
                mediaBox: model.mediaBox,
                cropBox: model.cropBox,
                rotation: model.rotation,
                contentBytes: override,
                contentObjectNumbers: model.contentObjectNumbers
            )
        }
        return model
    }

    public func snapshot(pageIndex: Int) -> [UInt8]? {
        pageModel(at: pageIndex)?.contentBytes
    }

    public func restore(pageIndex: Int, content: [UInt8]) {
        guard pageIndex >= 0 && pageIndex < pageReferences.count else { return }
        pageContents[pageReferences[pageIndex].number] = content
        revision += 1
    }

    public func setPageContent(pageIndex: Int, content: [UInt8]) {
        guard pageIndex >= 0 && pageIndex < pageReferences.count else { return }
        pageContents[pageReferences[pageIndex].number] = content
        revision += 1
    }

    public func registerFont(pageIndex: Int, resourceName: String, font: PDFFont) {
        guard pageIndex >= 0 && pageIndex < pageReferences.count else { return }
        let pageNum = pageReferences[pageIndex].number
        var fonts = updatedResourceFonts[pageNum] ?? [:]
        fonts[resourceName] = font
        updatedResourceFonts[pageNum] = fonts
    }

    /// Allocates a unique font resource name (e.g. `FSub1`, `FSub2`, ...) for the page,
    /// avoiding collisions with existing `/Resources /Font` keys and previously allocated names.
    public func allocateFontResourceName(pageIndex: Int, proposed: String? = nil) -> String {
        guard pageIndex >= 0 && pageIndex < pageReferences.count else {
            return proposed ?? "FSub1"
        }
        let pageNum = pageReferences[pageIndex].number
        var used = Set<String>()
        if let pageDict = parser.resolveDictionary(.reference(pageReferences[pageIndex])),
           let resDict = parser.resolveDictionary(pageDict["Resources"] ?? .null),
           let fontDict = parser.resolveDictionary(resDict["Font"] ?? .null) {
            used.formUnion(fontDict.keys)
        }
        if let existing = updatedResourceFonts[pageNum] {
            used.formUnion(existing.keys)
        }
        if let p = proposed, !p.isEmpty, !used.contains(p) {
            return p
        }
        var idx = 1
        while used.contains("FSub\(idx)") || allocatedSubstituteFonts["\(pageNum):FSub\(idx)"] != nil {
            idx += 1
        }
        return "FSub\(idx)"
    }

    /// Writes an updated PDF document preserving non-edited objects (including PDF 1.5+ `/ObjStm`
    /// compressed objects) and replacing edited page content streams with a valid xref table and trailer.
    public func saveIncremental() -> Data {
        return serialize(recompress: false)
    }

    /// Writes a complete fresh PDF structure with FlateDecode-compressed streams and embedded TrueType fonts.
    public func saveFull() -> Data {
        return serialize(recompress: true)
    }

    private func serialize(recompress: Bool) -> Data {
        // Parse original objects by number from parser's xref table, linear scan,
        // or PDF 1.5+ `/ObjStm` compressed object streams.
        let objStmContainers = Set(parser.compressedObjects.values.map(\.container))
        var objectBodies: [Int: Data] = [:]
        let allObjectNums = parser.allObjectNumbers()
        for num in allObjectNums {
            if objStmContainers.contains(num) { continue }
            guard let rawObj = parser.resolveObject(number: num) else { continue }
            if case .stream(let dict, let payload) = rawObj {
                if recompress && dict["Filter"] == nil, let encoded = try? Flate.encode(payload) {
                    var d = dict
                    d["Filter"] = .name("FlateDecode")
                    objectBodies[num] = PDFObject.stream(dictionary: d, data: encoded).serialize()
                } else {
                    objectBodies[num] = PDFObject.stream(dictionary: dict, data: payload).serialize()
                }
            } else {
                objectBodies[num] = rawObj.serialize()
            }
        }

        // Replace edited page contents, update /Resources font dictionaries,
        // and embed TrueType font programs for any substituted/imported fonts.
        var overrides: [Int: Data] = [:]
        for (idx, ref) in pageReferences.enumerated() {
            guard let content = pageContents[ref.number] else { continue }
            var pageDict = parser.resolveDictionary(.reference(ref)) ?? PDFDictionary()
            let existingContents = pageDict["Contents"]
            let contentObjNum: Int
            if case .reference(let contentRef) = existingContents, objectBodies[contentRef.number] != nil {
                contentObjNum = contentRef.number
            } else if case .reference(let contentRef) = existingContents, parser.xrefOffsets[contentRef.number] != nil {
                contentObjNum = contentRef.number
            } else {
                contentObjNum = nextObjectNumber
                nextObjectNumber += 1
            }
            pageDict["Contents"] = .reference(PDFReference(number: contentObjNum, generation: 0))

            let encoded: [UInt8]
            let filterNeeded: Bool
            if recompress {
                if let compressed = try? Flate.encode(content) {
                    encoded = compressed
                    filterNeeded = true
                } else {
                    encoded = content
                    filterNeeded = false
                }
            } else {
                encoded = content
                filterNeeded = false
            }
            var streamDict = PDFDictionary()
            streamDict["Length"] = .integer(encoded.count)
            if filterNeeded {
                streamDict["Filter"] = .name("FlateDecode")
            }
            overrides[contentObjNum] = PDFObject.stream(dictionary: streamDict, data: encoded).serialize()

            if let sr = updatedResourceFonts[ref.number], !sr.isEmpty {
                var resDict = parser.resolveDictionary(pageDict["Resources"] ?? .null) ?? PDFDictionary()
                var fontDict = parser.resolveDictionary(resDict["Font"] ?? .null) ?? PDFDictionary()
                for (fname, font) in sr {
                    let fontObjNum = nextObjectNumber
                    nextObjectNumber += 1
                    fontDict[fname] = .reference(PDFReference(number: fontObjNum, generation: 0))
                    embedFontObjects(
                        font: font,
                        fontObjNum: fontObjNum,
                        recompress: recompress,
                        into: &overrides
                    )
                }
                resDict["Font"] = .dictionary(fontDict)
                pageDict["Resources"] = .dictionary(resDict)
            }
            overrides[ref.number] = PDFObject.dictionary(pageDict).serialize()
            _ = idx
        }

        for (k, v) in overrides {
            objectBodies[k] = v
        }

        // Guarantee standard 5 core objects exist if input was minimal.
        if objectBodies[1] == nil {
            objectBodies[1] = "<< /Type /Catalog /Pages 2 0 R >>".data(using: .utf8)!
        }
        if objectBodies[2] == nil {
            let kids = pageReferences.map { "\($0.number) 0 R" }.joined(separator: " ")
            objectBodies[2] = "<< /Type /Pages /Kids [\(kids)] /Count \(pageReferences.count) >>".data(using: .utf8)!
        }
        if objectBodies[3] == nil && pageReferences.isEmpty {
            objectBodies[3] = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> /Contents 4 0 R >>".data(using: .utf8)!
        }

        let rootNum = parser.rootReference?.number ?? 1
        let pageMax = pageReferences.map(\.number).max() ?? 0
        let maxId = max(objectBodies.keys.max() ?? 5, max(5, max(rootNum, pageMax)))
        var out = Data("%PDF-1.4\n%\u{00E2}\u{00E3}\u{00CF}\u{00D3}\n".utf8)
        var offsets = [Int](repeating: 0, count: maxId + 1)

        for id in 1...maxId {
            guard let body = objectBodies[id] else { continue }
            offsets[id] = out.count
            out.append(contentsOf: "\(id) 0 obj\n".utf8)
            out.append(body)
            out.append(contentsOf: "\nendobj\n".utf8)
        }

        let xrefOffset = out.count
        out.append(contentsOf: "xref\n0 \(maxId + 1)\n".utf8)
        out.append(contentsOf: "0000000000 65535 f \n".utf8)
        for id in 1...maxId {
            if offsets[id] > 0 {
                out.append(contentsOf: String(format: "%010d 00000 n \n", offsets[id]).utf8)
            } else {
                out.append(contentsOf: "0000000000 65535 f \n".utf8)
            }
        }
        var trailerParts = "/Size \(maxId + 1) /Root \(rootNum) 0 R"
        if let infoRef = parser.trailerDictionary["Info"]?.referenceValue {
            trailerParts += " /Info \(infoRef.number) \(infoRef.generation) R"
        }
        out.append(contentsOf: "trailer\n<< \(trailerParts) >>\n".utf8)
        out.append(contentsOf: "startxref\n\(xrefOffset)\n%%EOF\n".utf8)
        return out
    }

    /// Embeds a `PDFFont` into the output PDF object table. Fonts carrying TrueType data are
    /// written as full Type0 / CIDFontType2 fonts with `/FontFile2`, `/W`, and `/ToUnicode` CMap
    /// so PDFKit/CoreGraphics render the actual chosen font including Unicode glyphs.
    private func embedFontObjects(
        font: PDFFont,
        fontObjNum: Int,
        recompress: Bool,
        into overrides: inout [Int: Data]
    ) {
        guard let fontData = font.embeddedFontData, fontData.count > 12 else {
            var fDict = PDFDictionary()
            fDict["Type"] = .name("Font")
            fDict["Subtype"] = .name("Type1")
            fDict["BaseFont"] = .name(font.baseFontName)
            overrides[fontObjNum] = PDFObject.dictionary(fDict).serialize()
            return
        }

        let tt = font.trueType ?? TrueTypeFont(data: fontData)
        let psName = font.postScriptName.flatMap { $0.isEmpty ? nil : $0 } ?? font.baseFontName
        let baseName = psName.replacingOccurrences(of: " ", with: "-")
        let desc = font.fontDescriptor

        // 1) /FontFile2 stream (compressed TrueType program)
        let fontFileNum = nextObjectNumber
        nextObjectNumber += 1
        let filePayload: [UInt8]
        var fontFileDict = PDFDictionary()
        if recompress, let compressed = try? Flate.encode(Array(fontData)) {
            filePayload = compressed
            fontFileDict["Filter"] = .name("FlateDecode")
        } else {
            filePayload = Array(fontData)
        }
        fontFileDict["Length"] = .integer(filePayload.count)
        fontFileDict["Length1"] = .integer(fontData.count)
        overrides[fontFileNum] = PDFObject.stream(dictionary: fontFileDict, data: filePayload).serialize()

        // 2) FontDescriptor
        let descriptorNum = nextObjectNumber
        nextObjectNumber += 1
        var fd = PDFDictionary()
        fd["Type"] = .name("FontDescriptor")
        fd["FontName"] = .name(baseName)
        fd["Flags"] = .integer(desc.pdfFlags)
        if let tt {
            let b = tt.fontBBox
            fd["FontBBox"] = .array([
                .integer(Int(b.minX.rounded())),
                .integer(Int(b.minY.rounded())),
                .integer(Int(b.maxX.rounded())),
                .integer(Int(b.maxY.rounded())),
            ])
            let scale = 1000.0 / Float(max(1, tt.unitsPerEm))
            fd["Ascent"] = .integer(Int((Float(tt.ascender) * scale).rounded()))
            fd["Descent"] = .integer(Int((Float(tt.descender) * scale).rounded()))
            fd["CapHeight"] = .integer(Int((Float(tt.capHeight) * scale).rounded()))
        } else {
            fd["FontBBox"] = .array([.integer(-200), .integer(-250), .integer(1100), .integer(950)])
            fd["Ascent"] = .integer(800)
            fd["Descent"] = .integer(-200)
            fd["CapHeight"] = .integer(700)
        }
        fd["ItalicAngle"] = .real(desc.italicAngle)
        fd["StemV"] = .integer(desc.isForceBold ? 140 : 80)
        if let panose = desc.panose {
            fd["Panose"] = .string(panose.pdfPanoseBytes)
        }
        fd["FontFile2"] = .reference(PDFReference(number: fontFileNum, generation: 0))
        overrides[descriptorNum] = PDFObject.dictionary(fd).serialize()

        // 3) CIDFontType2 with /W widths and Identity CIDToGIDMap
        let cidFontNum = nextObjectNumber
        nextObjectNumber += 1
        var cid = PDFDictionary()
        cid["Type"] = .name("Font")
        cid["Subtype"] = .name("CIDFontType2")
        cid["BaseFont"] = .name(baseName)
        cid["CIDSystemInfo"] = .dictionary(PDFDictionary([
            ("Registry", .string(Array("Adobe".utf8))),
            ("Ordering", .string(Array("Identity".utf8))),
            ("Supplement", .integer(0)),
        ]))
        cid["FontDescriptor"] = .reference(PDFReference(number: descriptorNum, generation: 0))
        cid["CIDToGIDMap"] = .name("Identity")

        if let tt {
            let glyphs = tt.allGlyphWidths1000()
            let defaultW = Int((glyphs.first(where: { $0 > 0 }) ?? 1000).rounded())
            cid["DW"] = .integer(defaultW)
            var wEntries: [PDFObject] = []
            wEntries.reserveCapacity(glyphs.count * 2)
            let limit = min(glyphs.count, 8192)
            for gid in 0..<limit {
                wEntries.append(.integer(gid))
                wEntries.append(.array([.integer(Int(glyphs[gid].rounded()))]))
            }
            cid["W"] = .array(wEntries)
        } else {
            cid["DW"] = .integer(1000)
        }
        overrides[cidFontNum] = PDFObject.dictionary(cid).serialize()

        // 4) Type0 top-level font with Identity-H + ToUnicode CMap
        let toUnicodeNum = nextObjectNumber
        nextObjectNumber += 1
        var tuDict = PDFDictionary()
        if let tt {
            let g2u = tt.glyphToUnicodeMap()
            let pairs = g2u.map { (glyphID: $0.key, unicode: $0.value) }.sorted { $0.glyphID < $1.glyphID }
            let cmapBytes = CMapCodec.buildToUnicodeCMap(glyphToUnicode: pairs)
            let payload: [UInt8]
            if recompress, let comp = try? Flate.encode(cmapBytes) {
                payload = comp
                tuDict["Filter"] = .name("FlateDecode")
            } else {
                payload = cmapBytes
            }
            tuDict["Length"] = .integer(payload.count)
            overrides[toUnicodeNum] = PDFObject.stream(dictionary: tuDict, data: payload).serialize()
        } else {
            let fallbackBytes = Array("beginbfchar\n0000 <0020>\nendbfchar\n".utf8)
            tuDict["Length"] = .integer(fallbackBytes.count)
            overrides[toUnicodeNum] = PDFObject.stream(dictionary: tuDict, data: fallbackBytes).serialize()
        }

        var t0 = PDFDictionary()
        t0["Type"] = .name("Font")
        t0["Subtype"] = .name("Type0")
        t0["BaseFont"] = .name(baseName)
        t0["Encoding"] = .name("Identity-H")
        t0["DescendantFonts"] = .array([.reference(PDFReference(number: cidFontNum, generation: 0))])
        t0["ToUnicode"] = .reference(PDFReference(number: toUnicodeNum, generation: 0))
        overrides[fontObjNum] = PDFObject.dictionary(t0).serialize()
    }
}

public enum ElementEditor {

    /// Drops tokens `[start, end]` and rewrites the page content stream. Everything
    /// outside the range is preserved verbatim through `ContentStreamWriter`.
    @discardableResult
    public static func deleteRange(
        document: PDFDocumentSession,
        pageIndex: Int,
        tokens: [PDFObject],
        start: Int,
        end: Int
    ) -> [PDFObject] {
        var kept: [PDFObject] = []
        kept.reserveCapacity(max(0, tokens.count - (end - start + 1)))
        for i in 0..<tokens.count {
            if i < start || i > end {
                kept.append(tokens[i])
            }
        }
        writeStream(document: document, pageIndex: pageIndex, tokens: kept)
        return kept
    }

    /// Standalone token-list delete helper (useful in unit tests).
    public static func deleteTokens(
        _ tokens: [PDFObject],
        start: Int,
        end: Int
    ) -> [PDFObject] {
        var kept: [PDFObject] = []
        for i in 0..<tokens.count {
            if i < start || i > end {
                kept.append(tokens[i])
            }
        }
        return kept
    }

    private static func writeStream(
        document: PDFDocumentSession,
        pageIndex: Int,
        tokens: [PDFObject]
    ) {
        let encoded = ContentStreamWriter.writeTokens(tokens)
        document.setPageContent(pageIndex: pageIndex, content: Array(encoded))
    }

    /// Captures the page's current content stream so an edit can be reverted.
    public static func snapshot(pageIndex: Int, document: PDFDocumentSession) -> [UInt8]? {
        document.snapshot(pageIndex: pageIndex)
    }

    public static func restore(document: PDFDocumentSession, pageIndex: Int, content: [UInt8]) {
        document.restore(pageIndex: pageIndex, content: content)
    }

    /// Geometry needs a `q/cm/Q` wrapper, illegal inside a text object, so it is
    /// offered on paths, images and whole text objects (`BT..ET`) but never runs.
    public static func capabilities(tokens: [PDFObject], node: DrawNode) -> EditCaps {
        let startOp = node.startIndex < tokens.count ? tokens[node.startIndex].opName : nil
        let textObject = node.kind == .text && startOp == "BT"
        let textRun = node.kind == .text && !textObject
        let path = node.kind == .path
        let image = node.kind == .image
        let wrappable = path || image || textObject
        let canGeom = wrappable && node.bounds != nil && (node.ctm?.inverse() != nil)
        let paint = (node.endIndex < tokens.count ? tokens[node.endIndex].opName : nil) ?? ""
        let pathFill = path && (paint == "f" || paint == "F" || paint == "f*" ||
            paint.hasPrefix("B") || paint.hasPrefix("b"))
        let pathStroke = path && (paint == "S" || paint == "s" ||
            paint.hasPrefix("B") || paint.hasPrefix("b"))
        let hasColor = node.colorArgb != nil
        return EditCaps(
            canGeom: canGeom,
            canFill: pathFill || ((textObject || textRun) && hasColor),
            canStroke: pathStroke,
            canText: textRun
        )
    }

    public static func editElement(
        document: PDFDocumentSession,
        pageIndex: Int,
        tokens: [PDFObject],
        node: DrawNode,
        request: EditRequest,
        substituteFont: PDFFont? = nil,
        subScale: Float = 1.0
    ) -> EditResult {
        var chosenFont = substituteFont
        if let sub = substituteFont {
            let resName = document.allocateFontResourceName(pageIndex: pageIndex, proposed: sub.resourceName)
            if let rebound = PDFFontCatalog.rebind(font: sub, resourceName: resName) {
                chosenFont = rebound
            }
        }
        let result = rebuild(tokens: tokens, node: node, request: request, substituteFont: chosenFont, subScale: subScale)
        if case .applied(let updatedTokens) = result {
            if let font = chosenFont {
                document.registerFont(pageIndex: pageIndex, resourceName: ensureFontResource(font: font), font: font)
            }
            writeStream(document: document, pageIndex: pageIndex, tokens: updatedTokens)
        }
        return result
    }

    public static func rebuild(
        tokens: [PDFObject],
        node: DrawNode,
        request: EditRequest,
        substituteFont: PDFFont? = nil,
        subScale: Float = 1.0
    ) -> EditResult {
        let startOp = node.startIndex < tokens.count ? tokens[node.startIndex].opName : nil
        let textObject = node.kind == .text && startOp == "BT"
        let textRun = node.kind == .text && !textObject
        if textRun {
            return rebuildTextRun(tokens: tokens, node: node, request: request, substituteFont: substituteFont, subScale: subScale)
        }

        let wrappable = node.kind == .path || node.kind == .image || textObject
        let wantsGeom = request.dx != 0 || request.dy != 0 || request.scaleX != 1 || request.scaleY != 1
        let wantsColor = request.fillArgb != nil || request.strokeArgb != nil
        if !wrappable || (!wantsGeom && !wantsColor) { return .noChange }

        guard node.endIndex < tokens.count, node.startIndex <= node.endIndex else { return .degenerate }

        var prefix: [PDFObject] = [.op("q")]
        if wantsGeom {
            guard let m = node.ctm, let b = node.bounds, let inv = m.inverse() else {
                return .degenerate
            }
            let t = Affine.scaleAbout(sx: request.scaleX, sy: request.scaleY, ax: b.minX, ay: b.minY)
                .then(Affine.translate(tx: request.dx, ty: request.dy))
            let c = m.then(t).then(inv)
            prefix.append(.real(c.a))
            prefix.append(.real(c.b))
            prefix.append(.real(c.c))
            prefix.append(.real(c.d))
            prefix.append(.real(c.e))
            prefix.append(.real(c.f))
            prefix.append(.op("cm"))
        }

        if !textObject {
            if let fill = request.fillArgb { appendColor(&prefix, argb: fill, stroke: false) }
            if let stroke = request.strokeArgb { appendColor(&prefix, argb: stroke, stroke: true) }
        }

        var out: [PDFObject] = []
        out.reserveCapacity(tokens.count + prefix.count + 8)
        if node.startIndex > 0 {
            out.append(contentsOf: tokens[0..<node.startIndex])
        }
        out.append(contentsOf: prefix)

        let blockFill: UInt32? = textObject ? request.fillArgb : nil
        if let bf = blockFill {
            let runStarts = Set(node.children.map(\.startIndex))
            for i in node.startIndex...node.endIndex {
                if runStarts.contains(i) {
                    appendColor(&out, argb: bf, stroke: false)
                }
                out.append(tokens[i])
            }
        } else {
            out.append(contentsOf: tokens[node.startIndex...node.endIndex])
        }
        out.append(.op("Q"))
        if node.endIndex + 1 < tokens.count {
            out.append(contentsOf: tokens[(node.endIndex + 1)...])
        }
        return .applied(tokens: out)
    }

    /// Rewrites one show-text run. When `substituteFont` is given the run is
    /// re-encoded with it: a `Tf` selecting the new resource is emitted before the
    /// run and the original `Tf` restated after, since `q/Q` cannot wrap text.
    private static func rebuildTextRun(
        tokens: [PDFObject],
        node: DrawNode,
        request: EditRequest,
        substituteFont: PDFFont?,
        subScale: Float
    ) -> EditResult {
        let wantsColor = request.fillArgb != nil
        let newText = request.newText
        if !wantsColor && newText == nil { return .noChange }
        guard node.endIndex < tokens.count, node.startIndex <= node.endIndex else { return .degenerate }

        var out: [PDFObject] = []
        out.reserveCapacity(tokens.count + 8)
        if node.startIndex > 0 {
            out.append(contentsOf: tokens[0..<node.startIndex])
        }
        if let fill = request.fillArgb {
            appendColor(&out, argb: fill, stroke: false)
        }
        if let text = newText {
            let font = substituteFont ?? node.font
            guard let font else {
                return .textEncodeFailed(chars: nil)
            }
            let bytes: [UInt8]
            do {
                bytes = try font.encode(text)
            } catch {
                return .textEncodeFailed(chars: unsupportedChars(font: font, text: text))
            }
            var newName: String?
            if substituteFont != nil {
                let resName = ensureFontResource(font: font)
                newName = resName
            }
            if let nn = newName {
                out.append(.name(nn))
                out.append(.real(node.fontSize * subScale))
                out.append(.op("Tf"))
            }
            if node.endIndex > node.startIndex + 1 {
                for i in node.startIndex..<(node.endIndex - 1) {
                    out.append(tokens[i])
                }
            }
            if font.isEmbeddableTrueType {
                out.append(.string(bytes))
                // Reset horizontal scaling when switching from a different encoding space
                out.append(.op("Tj"))
            } else {
                out.append(.string(bytes))
                let opName = tokens[node.endIndex].opName
                out.append(opName == "TJ" ? .op("Tj") : tokens[node.endIndex])
            }
            if let nn = newName, let origName = node.fontResourceName, !origName.isEmpty {
                out.append(.name(origName))
                out.append(.real(node.fontSize))
                out.append(.op("Tf"))
                _ = nn
            }
        } else {
            out.append(contentsOf: tokens[node.startIndex...node.endIndex])
        }
        if node.endIndex + 1 < tokens.count {
            out.append(contentsOf: tokens[(node.endIndex + 1)...])
        }
        return .applied(tokens: out)
    }

    private static func ensureFontResource(font: PDFFont) -> String {
        if let existing = font.resourceName, !existing.isEmpty {
            return existing
        }
        return "FSub1"
    }

    private static func unsupportedChars(font: PDFFont, text: String) -> String {
        var seen = Set<Character>()
        var ordered: [String] = []
        for ch in text {
            if !ch.isWhitespace && !font.canEncode(String(ch)) && !seen.contains(ch) {
                seen.insert(ch)
                ordered.append(String(ch))
            }
        }
        return ordered.joined(separator: " ")
    }

    private static func appendColor(_ out: inout [PDFObject], argb: UInt32, stroke: Bool) {
        let r = Float((argb >> 16) & 0xFF) / 255.0
        let g = Float((argb >> 8) & 0xFF) / 255.0
        let b = Float(argb & 0xFF) / 255.0
        out.append(.real(r))
        out.append(.real(g))
        out.append(.real(b))
        out.append(.op(stroke ? "RG" : "rg"))
    }
}

extension PDFParser {
    public func allObjectNumbers() -> [Int] {
        Array(Set(xrefOffsets.keys).union(compressedObjects.keys)).sorted()
    }

    public func objectOffset(for number: Int) -> Int? {
        xrefOffsets[number]
    }
}
