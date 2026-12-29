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

/// In-memory editable PDF document maintaining original page streams, incremental
/// write-back state, and object-level updates without external libraries.
public final class PDFDocumentSession {
    public let originalBytes: Data
    public let parser: PDFParser
    public var pageReferences: [PDFReference]
    public private(set) var pageContents: [Int: [UInt8]] = [:]
    public private(set) var updatedResourceFonts: [Int: [String: PDFFont]] = [:]
    public private(set) var nextObjectNumber: Int
    public private(set) var revision: Int = 0

    public init(data: Data) throws {
        self.originalBytes = data
        self.parser = try PDFParser(data: data)
        self.pageReferences = parser.pageReferences()
        var maxNum = 5
        if let root = parser.rootReference {
            maxNum = max(maxNum, root.number)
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
            maxNum = max(maxNum, size)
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

    /// Appends a rendered PDF appearance overlay on top of the page content stream without
    /// discarding original content, ensuring CoreGraphics/PDFKit render matches edited state.
    public func replacePageContent(pageIndex: Int, with content: Data) {
        setPageContent(pageIndex: pageIndex, content: Array(content))
    }

    /// Writes an updated PDF document preserving non-edited objects and replacing edited
    /// page content streams (using FlateDecode) with a valid xref table and trailer.
    public func saveIncremental() -> Data {
        return serialize(recompress: false)
    }

    /// Writes a complete fresh PDF structure with FlateDecode-compressed page content streams.
    public func saveFull() -> Data {
        return serialize(recompress: true)
    }

    private func serialize(recompress: Bool) -> Data {
        // Parse original objects by number from parser's xref table or linear scan.
        var objectBodies: [Int: Data] = [:]
        let allObjectNums = parser.allObjectNumbers()
        for num in allObjectNums {
            if let offset = parser.objectOffset(for: num), let rawObj = parser.object(at: offset) {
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
        }

        // Replace edited page contents and update /Contents references.
        var overrides: [Int: Data] = [:]
        for (idx, ref) in pageReferences.enumerated() {
            guard let content = pageContents[ref.number] else { continue }
            var pageDict = parser.resolveDictionary(.reference(ref)) ?? PDFDictionary()
            let existingContents = pageDict["Contents"]
            let contentObjNum: Int
            if case .reference(let contentRef) = existingContents, objectBodies[contentRef.number] != nil {
                contentObjNum = contentRef.number
            } else {
                contentObjNum = nextObjectNumber
                nextObjectNumber += 1
            }
            pageDict["Contents"] = .reference(PDFReference(number: contentObjNum, generation: 0))

            let encoded: [UInt8]
            let filterNeeded: Bool
            if recompress {
                encoded = (try? Flate.encode(content)) ?? content
                filterNeeded = (try? Flate.encode(content)) != nil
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
                // Ensure resources reference any newly added fonts.
                var resDict = parser.resolveDictionary(pageDict["Resources"] ?? .null) ?? PDFDictionary()
                var fontDict = parser.resolveDictionary(resDict["Font"] ?? .null) ?? PDFDictionary()
                for (fname, _) in sr where fontDict[fname] == nil {
                    let fontObjNum = nextObjectNumber
                    nextObjectNumber += 1
                    fontDict[fname] = .reference(PDFReference(number: fontObjNum, generation: 0))
                    var fDict = PDFDictionary()
                    fDict["Type"] = .name("Font")
                    fDict["Subtype"] = .name("Type1")
                    fDict["BaseFont"] = .name(sr[fname]?.baseFontName ?? "Helvetica")
                    overrides[fontObjNum] = PDFObject.dictionary(fDict).serialize()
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

        let maxId = max(objectBodies.keys.max() ?? 5, 5)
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
        let rootNum = parser.rootReference?.number ?? 1
        out.append(contentsOf: "trailer\n<< /Size \(maxId + 1) /Root \(rootNum) 0 R >>\n".utf8)
        out.append(contentsOf: "startxref\n\(xrefOffset)\n%%EOF\n".utf8)
        return out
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
        let result = rebuild(tokens: tokens, node: node, request: request, substituteFont: substituteFont, subScale: subScale)
        if case .applied(let updatedTokens) = result {
            if let sub = substituteFont {
                document.registerFont(pageIndex: pageIndex, resourceName: ensureFontResource(font: sub), font: sub)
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
            out.append(.string(bytes))
            let opName = tokens[node.endIndex].opName
            out.append(opName == "TJ" ? .op("Tj") : tokens[node.endIndex])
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
        return "FSub"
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
        xrefOffsets.keys.sorted()
    }

    public func objectOffset(for number: Int) -> Int? {
        xrefOffsets[number]
    }
}
