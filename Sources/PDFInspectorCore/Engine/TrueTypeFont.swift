// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation
import CoreGraphics
import CoreText

/// Pure-Swift TrueType (`ttf`/`otf`) table parser reading `head`, `hhea`, `maxp`,
/// `hmtx`, `cmap` (formats 4, 6, 12), `OS/2`, and `name` tables directly from font bytes.
/// Provides real Unicode glyph mapping and normalized 1000-unit-per-em advance widths
/// for bundled and user-imported fonts.
public final class TrueTypeFont: @unchecked Sendable {
    public let rawData: Data
    public let postScriptName: String
    public let unitsPerEm: Int
    public let ascender: Int
    public let descender: Int
    public let capHeight: Int
    public let fontBBox: Bounds
    public let numGlyphs: Int
    public let weightClass: Int
    public let isItalic: Bool
    public let isBold: Bool
    public let isFixedPitch: Bool
    public let isSerif: Bool
    public let panose: PDFPanoseClassification?

    private let hmtxOffset: Int
    private let hmtxLength: Int
    private let numberOfHMetrics: Int
    private let lastAdvanceWidth: Int

    private struct Format4Subtable {
        let offset: Int
        let segCount: Int
        let endCodesOff: Int
        let startCodesOff: Int
        let idDeltasOff: Int
        let idRangeOffsetsOff: Int
    }

    private struct Format12Group {
        let startCode: UInt32
        let endCode: UInt32
        let startGlyph: UInt32
    }

    private let format4: Format4Subtable?
    private let format6: (offset: Int, firstCode: UInt16, entryCount: UInt16)?
    private let format12Groups: [Format12Group]

    private let bytes: [UInt8]

    public init?(data: Data) {
        guard data.count >= 12 else { return nil }
        let inputBytes = Array(data)
        if inputBytes.count >= 16,
           UInt32(inputBytes[0]) == 0x74,
           UInt32(inputBytes[1]) == 0x74,
           UInt32(inputBytes[2]) == 0x63,
           UInt32(inputBytes[3]) == 0x66 {
            // TrueType Collection (.ttc): extract first face into standalone SFNT bytes.
            guard let extracted = TrueTypeFont.extractFirstFaceFromCollection(data) else { return nil }
            self.rawData = extracted
            self.bytes = Array(extracted)
        } else {
            self.rawData = data
            self.bytes = inputBytes
        }
        let bytes = self.bytes

        func u16(_ off: Int) -> UInt16 {
            guard off >= 0, off + 2 <= bytes.count else { return 0 }
            return (UInt16(bytes[off]) << 8) | UInt16(bytes[off + 1])
        }
        func i16(_ off: Int) -> Int16 {
            Int16(bitPattern: u16(off))
        }
        func u32(_ off: Int) -> UInt32 {
            guard off >= 0, off + 4 <= bytes.count else { return 0 }
            return (UInt32(bytes[off]) << 24) |
                (UInt32(bytes[off + 1]) << 16) |
                (UInt32(bytes[off + 2]) << 8) |
                UInt32(bytes[off + 3])
        }

        let sfntVersion = u32(0)
        guard sfntVersion == 0x00010000 || sfntVersion == 0x74727565 || sfntVersion == 0x4F54544F else {
            return nil
        }
        let numTables = Int(u16(4))
        guard numTables > 0, 12 + numTables * 16 <= bytes.count else { return nil }

        var tables: [String: (offset: Int, length: Int)] = [:]
        for i in 0..<numTables {
            let rec = 12 + i * 16
            let tagBytes = bytes[rec..<(rec + 4)]
            guard let tag = String(bytes: tagBytes, encoding: .ascii) else { continue }
            let offset = Int(u32(rec + 8))
            let length = Int(u32(rec + 12))
            if offset >= 0, length >= 0, offset <= bytes.count {
                tables[tag] = (offset, min(length, bytes.count - offset))
            }
        }

        guard let head = tables["head"], head.length >= 54,
              let hhea = tables["hhea"], hhea.length >= 36,
              let maxp = tables["maxp"], maxp.length >= 6,
              let hmtx = tables["hmtx"] else {
            return nil
        }

        let upm = Int(u16(head.offset + 18))
        guard upm > 0 else { return nil }
        self.unitsPerEm = upm
        self.numGlyphs = Int(u16(maxp.offset + 4))
        self.numberOfHMetrics = Int(u16(hhea.offset + 34))
        self.hmtxOffset = hmtx.offset
        self.hmtxLength = hmtx.length

        let xMin = Int(i16(head.offset + 36))
        let yMin = Int(i16(head.offset + 38))
        let xMax = Int(i16(head.offset + 40))
        let yMax = Int(i16(head.offset + 42))
        let scale = 1000.0 / Double(upm)
        self.fontBBox = Bounds(
            minX: Float(Double(min(xMin, xMax)) * scale),
            minY: Float(Double(min(yMin, yMax)) * scale),
            maxX: Float(Double(max(xMin, xMax)) * scale),
            maxY: Float(Double(min(yMin, yMax)) * scale)
        )

        let macStyle = u16(head.offset + 44)
        let hheaAsc = Int(i16(hhea.offset + 4))
        let hheaDesc = Int(i16(hhea.offset + 6))

        var os2Weight = 400
        var os2Italic = false
        var os2Bold = false
        var os2Fixed = false
        var os2Serif = false
        var os2Panose: PDFPanoseClassification?
        var os2Asc = hheaAsc
        var os2Desc = hheaDesc
        var os2Cap: Int?

        if let os2 = tables["OS/2"], os2.length >= 64 {
            let wClass = Int(u16(os2.offset + 4))
            os2Weight = wClass > 0 ? wClass : 400
            let pBytes = Array(bytes[(os2.offset + 32)..<(os2.offset + 42)])
            let p = PDFPanoseClassification(
                familyKind: Int(pBytes[0]),
                serifStyle: Int(pBytes[1]),
                weight: Int(pBytes[2]),
                proportion: Int(pBytes[3]),
                contrast: Int(pBytes[4]),
                strokeVariation: Int(pBytes[5]),
                armStyle: Int(pBytes[6]),
                letterForm: Int(pBytes[7]),
                midline: Int(pBytes[8]),
                xHeight: Int(pBytes[9])
            )
            os2Panose = p
            if p.familyKind == 2 {
                os2Fixed = p.proportion == 9
                os2Serif = p.serifStyle >= 2 && p.serifStyle <= 10
            }
            let fsSelection = u16(os2.offset + 62)
            os2Italic = (fsSelection & 0x01) != 0
            os2Bold = (fsSelection & 0x20) != 0
            if os2.length >= 72 {
                let typoAsc = Int(i16(os2.offset + 68))
                let typoDesc = Int(i16(os2.offset + 70))
                if typoAsc > 0 { os2Asc = typoAsc }
                if typoDesc < 0 { os2Desc = typoDesc }
            }
            if os2.length >= 90 {
                let ch = Int(i16(os2.offset + 88))
                if ch > 0 { os2Cap = ch }
            }
        }

        let psName = TrueTypeFont.readPostScriptName(bytes: bytes, tables: tables) ?? ""
        self.postScriptName = psName
        self.ascender = abs(os2Asc) > abs(hheaAsc) ? abs(os2Asc) : abs(hheaAsc)
        self.descender = -abs(os2Desc) > -abs(hheaDesc) ? -abs(os2Desc) : -abs(hheaDesc)
        self.capHeight = os2Cap ?? Int(Double(self.ascender) * 0.7)
        self.weightClass = os2Weight
        self.isItalic = os2Italic || (macStyle & 0x02) != 0
        self.isBold = os2Bold || (macStyle & 0x01) != 0 || os2Weight >= 600
        self.isFixedPitch = os2Fixed
        self.isSerif = os2Serif
        self.panose = os2Panose

        if numberOfHMetrics > 0 && hmtx.length >= 4 {
            let lastIdx = numberOfHMetrics - 1
            self.lastAdvanceWidth = Int(u16(hmtx.offset + lastIdx * 4))
        } else {
            self.lastAdvanceWidth = upm / 2
        }

        // Parse cmap subtables
        var bestFormat4: Format4Subtable?
        var bestFormat6: (Int, UInt16, UInt16)?
        var bestFormat12: [Format12Group] = []

        if let cmap = tables["cmap"], cmap.length >= 4 {
            let numSub = Int(u16(cmap.offset + 2))
            for i in 0..<numSub {
                let rec = cmap.offset + 4 + i * 8
                guard rec + 8 <= bytes.count else { break }
                let platform = u16(rec)
                let encoding = u16(rec + 2)
                let subRel = Int(u32(rec + 4))
                let sub = cmap.offset + subRel
                guard sub >= cmap.offset, sub + 2 <= cmap.offset + cmap.length else { continue }
                let fmt = u16(sub)
                let isUnicode = (platform == 3 && (encoding == 1 || encoding == 10)) ||
                    (platform == 0 && encoding != 5)
                guard isUnicode else { continue }

                if fmt == 4 && sub + 14 <= bytes.count {
                    let segCount = Int(u16(sub + 6)) / 2
                    if segCount > 0 {
                        let endOff = sub + 14
                        let startOff = endOff + segCount * 2 + 2
                        let deltaOff = startOff + segCount * 2
                        let rangeOff = deltaOff + segCount * 2
                        if rangeOff + segCount * 2 <= bytes.count {
                            let candidate = Format4Subtable(
                                offset: sub,
                                segCount: segCount,
                                endCodesOff: endOff,
                                startCodesOff: startOff,
                                idDeltasOff: deltaOff,
                                idRangeOffsetsOff: rangeOff
                            )
                            if bestFormat4 == nil || (platform == 3 && encoding == 1) {
                                bestFormat4 = candidate
                            }
                        }
                    }
                } else if fmt == 6 && sub + 10 <= bytes.count {
                    let firstCode = u16(sub + 6)
                    let entryCount = u16(sub + 8)
                    if sub + 10 + Int(entryCount) * 2 <= bytes.count {
                        bestFormat6 = (sub + 10, firstCode, entryCount)
                    }
                } else if fmt == 12 && sub + 16 <= bytes.count {
                    let numGroups = Int(u32(sub + 12))
                    if numGroups > 0 && numGroups <= 100_000 && sub + 16 + numGroups * 12 <= bytes.count {
                        var groups: [Format12Group] = []
                        groups.reserveCapacity(numGroups)
                        for g in 0..<numGroups {
                            let off = sub + 16 + g * 12
                            groups.append(Format12Group(
                                startCode: u32(off),
                                endCode: u32(off + 4),
                                startGlyph: u32(off + 8)
                            ))
                        }
                        bestFormat12 = groups
                    }
                }
            }
        }

        self.format4 = bestFormat4
        self.format6 = bestFormat6
        self.format12Groups = bestFormat12
    }

    private static func readPostScriptName(bytes: [UInt8], tables: [String: (offset: Int, length: Int)]) -> String? {
        guard let nameTable = tables["name"], nameTable.length >= 6 else { return nil }
        let base = nameTable.offset
        func u16(_ off: Int) -> UInt16 {
            guard off >= 0, off + 2 <= bytes.count else { return 0 }
            return (UInt16(bytes[off]) << 8) | UInt16(bytes[off + 1])
        }
        let count = Int(u16(base + 2))
        let stringOffset = base + Int(u16(base + 4))
        var fallback: String?
        for i in 0..<count {
            let rec = base + 6 + i * 12
            guard rec + 12 <= bytes.count else { break }
            let platform = u16(rec)
            let nameID = u16(rec + 6)
            guard nameID == 6 else { continue }
            let len = Int(u16(rec + 8))
            let off = stringOffset + Int(u16(rec + 10))
            guard off >= 0, len > 0, off + len <= bytes.count else { continue }
            let slice = bytes[off..<(off + len)]
            if platform == 3 || platform == 0 {
                if let s = String(bytes: slice, encoding: .utf16BigEndian),
                   !s.isEmpty {
                    return s.replacingOccurrences(of: "\0", with: "")
                }
            } else if fallback == nil {
                fallback = String(bytes: slice, encoding: .ascii)
            }
        }
        return fallback
    }

    /// Maps a Unicode scalar value to its glyph ID using format 12, format 4, or format 6 cmap.
    public func glyphID(forScalar scalar: UInt32) -> UInt16? {
        if !format12Groups.isEmpty {
            var lo = 0
            var hi = format12Groups.count - 1
            while lo <= hi {
                let mid = (lo + hi) >> 1
                let g = format12Groups[mid]
                if scalar < g.startCode {
                    hi = mid - 1
                } else if scalar > g.endCode {
                    lo = mid + 1
                } else {
                    let gid = g.startGlyph + (scalar - g.startCode)
                    return gid > 0 && gid <= 0xFFFF ? UInt16(gid) : nil
                }
            }
            if scalar > 0xFFFF && format4 == nil && format6 == nil {
                return nil
            }
        }
        if let f4 = format4, scalar <= 0xFFFF {
            let cp = UInt16(scalar)
            var lo = 0
            var hi = f4.segCount - 1
            while lo <= hi {
                let mid = (lo + hi) >> 1
                let endCode = readU16(f4.endCodesOff + mid * 2)
                if cp > endCode {
                    lo = mid + 1
                } else {
                    let startCode = readU16(f4.startCodesOff + mid * 2)
                    if cp < startCode {
                        hi = mid - 1
                    } else {
                        let delta = Int16(bitPattern: readU16(f4.idDeltasOff + mid * 2))
                        let rangeOffset = readU16(f4.idRangeOffsetsOff + mid * 2)
                        if rangeOffset == 0 {
                            let gid = UInt16(truncatingIfNeeded: Int32(cp) &+ Int32(delta))
                            return gid == 0 ? nil : gid
                        } else {
                            let bytePos = f4.idRangeOffsetsOff + mid * 2 + Int(rangeOffset) + (Int(cp) - Int(startCode)) * 2
                            guard bytePos >= 0, bytePos + 2 <= bytes.count else { return nil }
                            var gid = readU16(bytePos)
                            if gid != 0 {
                                gid = UInt16(truncatingIfNeeded: Int32(gid) &+ Int32(delta))
                            }
                            return gid == 0 ? nil : gid
                        }
                    }
                }
            }
            return nil
        }
        if let f6 = format6, scalar <= 0xFFFF {
            let cp = UInt16(scalar)
            guard cp >= f6.firstCode && cp < f6.firstCode + f6.entryCount else { return nil }
            let idx = f6.offset + Int(cp - f6.firstCode) * 2
            let gid = readU16(idx)
            return gid == 0 ? nil : gid
        }
        return nil
    }

    private func format4HasMapping(_ scalar: UInt32) -> Bool {
        guard let f4 = format4, scalar <= 0xFFFF else { return false }
        let cp = UInt16(scalar)
        for i in 0..<f4.segCount {
            let endCode = readU16(f4.endCodesOff + i * 2)
            if cp <= endCode {
                let startCode = readU16(f4.startCodesOff + i * 2)
                return cp >= startCode && cp < 0xFFFE
            }
        }
        return false
    }

    /// Advance width in raw font design units for a glyph ID.
    public func advanceWidth(forGlyph gid: Int) -> Int {
        guard gid >= 0, gid < numGlyphs else { return lastAdvanceWidth }
        if numberOfHMetrics > 0 && gid < numberOfHMetrics {
            let pos = hmtxOffset + gid * 4
            if pos + 2 <= bytes.count {
                return Int(readU16(pos))
            }
        }
        return lastAdvanceWidth
    }

    /// Advance width normalized to 1000 units per em as required by PDF `/Widths` and `/W`.
    public func advanceWidth1000(forGlyph gid: Int) -> Float {
        let raw = Float(advanceWidth(forGlyph: gid))
        return raw * 1000.0 / Float(unitsPerEm)
    }

    /// Real glyph advance width in 1/1000 em for a Unicode scalar.
    public func advanceWidth1000(forScalar scalar: UInt32) -> Float? {
        guard let gid = glyphID(forScalar: scalar) else { return nil }
        return advanceWidth1000(forGlyph: Int(gid))
    }

    /// Real glyph advance width in 1/1000 em for a direct GID (Identity-H code).
    public func advanceWidth1000(forCode code: UInt16) -> Float {
        advanceWidth1000(forGlyph: Int(code))
    }

    /// Builds a reverse GID -> Unicode scalar map from the font's cmap tables.
    public func glyphToUnicodeMap(limit: Int = 8192) -> [UInt16: UInt32] {
        var map: [UInt16: UInt32] = [:]
        if let f4 = format4 {
            for i in 0..<f4.segCount {
                let startCode = readU16(f4.startCodesOff + i * 2)
                let endCode = readU16(f4.endCodesOff + i * 2)
                if startCode == 0xFFFF && endCode == 0xFFFF { continue }
                let span = Int(endCode) - Int(startCode) + 1
                if span <= 0 || span > 65536 { continue }
                for cp in UInt32(startCode)...UInt32(endCode) {
                    if cp >= 0xD800 && cp <= 0xDFFF { continue }
                    if let gid = glyphID(forScalar: cp), map[gid] == nil {
                        map[gid] = cp
                        if map.count >= limit { return map }
                    }
                }
            }
        }
        if !format12Groups.isEmpty {
            for group in format12Groups {
                let span = group.endCode >= group.startCode ? Int(min(group.endCode - group.startCode + 1, 65536)) : 0
                if span <= 0 { continue }
                for off in 0..<span {
                    let cp = group.startCode + UInt32(off)
                    let gidVal = group.startGlyph + UInt32(off)
                    if gidVal > 0 && gidVal <= 0xFFFF {
                        let gid = UInt16(gidVal)
                        if map[gid] == nil {
                            map[gid] = cp
                            if map.count >= limit { return map }
                        }
                    }
                }
            }
        }
        return map
    }

    /// All glyph IDs supported by this font in a contiguous array of 1000-unit advances.
    public func allGlyphWidths1000() -> [Float] {
        let count = min(max(0, numGlyphs), 8192)
        var out = [Float](repeating: 1000, count: count)
        for gid in 0..<count {
            out[gid] = advanceWidth1000(forGlyph: gid)
        }
        return out
    }

    /// Creates a CoreText `CTFont` directly from this font's raw TrueType bytes.
    public func makeCTFont(size: CGFloat) -> CTFont? {
        guard let provider = CGDataProvider(data: rawData as CFData),
              let cgFont = CGFont(provider) else {
            return nil
        }
        return CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
    }

    private func readU16(_ off: Int) -> UInt16 {
        guard off >= 0, off + 2 <= bytes.count else { return 0 }
        return (UInt16(bytes[off]) << 8) | UInt16(bytes[off + 1])
    }

    /// Extracts the first face of a `.ttc` TrueType collection into a standalone SFNT byte buffer.
    public static func extractFirstFaceFromCollection(_ data: Data) -> Data? {
        let src = Array(data)
        guard src.count >= 16 else { return nil }
        func u16(_ off: Int) -> UInt16 {
            guard off + 2 <= src.count else { return 0 }
            return (UInt16(src[off]) << 8) | UInt16(src[off + 1])
        }
        func u32(_ off: Int) -> UInt32 {
            guard off + 4 <= src.count else { return 0 }
            return (UInt32(src[off]) << 24) |
                (UInt32(src[off + 1]) << 16) |
                (UInt32(src[off + 2]) << 8) |
                UInt32(src[off + 3])
        }
        let numFonts = Int(u32(8))
        guard numFonts > 0 else { return nil }
        let faceOffset = Int(u32(12))
        guard faceOffset >= 0, faceOffset + 12 <= src.count else { return nil }
        let sfntVersion = u32(faceOffset)
        let numTables = Int(u16(faceOffset + 4))
        guard numTables > 0, faceOffset + 12 + numTables * 16 <= src.count else { return nil }

        var records: [(tag: [UInt8], checksum: UInt32, data: [UInt8])] = []
        records.reserveCapacity(numTables)
        var searchRange = 1
        var entrySelector = 0
        while searchRange * 2 <= numTables {
            searchRange *= 2
            entrySelector += 1
        }
        searchRange *= 16
        let rangeShift = numTables * 16 - searchRange

        for i in 0..<numTables {
            let rec = faceOffset + 12 + i * 16
            let tag = Array(src[rec..<(rec + 4)])
            let checksum = u32(rec + 4)
            let tableOffset = Int(u32(rec + 8))
            let tableLength = Int(u32(rec + 12))
            guard tableOffset >= 0, tableLength >= 0, tableOffset + tableLength <= src.count else {
                return nil
            }
            records.append((tag, checksum, Array(src[tableOffset..<(tableOffset + tableLength)])))
        }

        var out = Data()
        func appendU16(_ v: UInt16) {
            out.append(UInt8((v >> 8) & 0xFF))
            out.append(UInt8(v & 0xFF))
        }
        func appendU32(_ v: UInt32) {
            out.append(UInt8((v >> 24) & 0xFF))
            out.append(UInt8((v >> 16) & 0xFF))
            out.append(UInt8((v >> 8) & 0xFF))
            out.append(UInt8(v & 0xFF))
        }

        appendU32(sfntVersion)
        appendU16(UInt16(numTables))
        appendU16(UInt16(searchRange))
        appendU16(UInt16(entrySelector))
        appendU16(UInt16(rangeShift))

        let headerSize = 12 + numTables * 16
        var currentOffset = headerSize
        var tableOffsets: [(Int, Int)] = []
        for r in records {
            tableOffsets.append((currentOffset, r.data.count))
            let padded = (r.data.count + 3) & ~3
            currentOffset += padded
        }

        for (idx, r) in records.enumerated() {
            out.append(contentsOf: r.tag)
            appendU32(r.checksum)
            appendU32(UInt32(tableOffsets[idx].0))
            appendU32(UInt32(r.data.count))
        }
        for r in records {
            out.append(contentsOf: r.data)
            let rem = (4 - (r.data.count % 4)) % 4
            if rem > 0 {
                out.append(contentsOf: [UInt8](repeating: 0, count: rem))
            }
        }
        return out
    }
}

/// Locates bundled `.ttf` font resources across app bundles, unit test bundles,
/// and Swift Package resources, with an in-memory cache keyed by font name.
public enum FontResourceLocator {
    private static let lock = NSLock()
    private static var dataCache: [String: Data] = [:]
    private static var ttCache: [String: TrueTypeFont] = [:]

    public static func loadBundledData(named name: String) -> Data? {
        let clean = name.hasSuffix(".ttf") ? String(name.dropLast(4)) : name
        lock.lock()
        if let cached = dataCache[clean] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        if let url = locateBundledURL(named: clean),
           let data = try? Data(contentsOf: url), data.count > 12 {
            lock.lock()
            dataCache[clean] = data
            lock.unlock()
            return data
        }
        return nil
    }

    public static func loadBundledTrueType(named name: String) -> TrueTypeFont? {
        let clean = name.hasSuffix(".ttf") ? String(name.dropLast(4)) : name
        lock.lock()
        if let cached = ttCache[clean] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let data = loadBundledData(named: clean),
              let tt = TrueTypeFont(data: data) else {
            return nil
        }
        lock.lock()
        ttCache[clean] = tt
        lock.unlock()
        return tt
    }

    public static func locateBundledURL(named name: String) -> URL? {
        let clean = name.hasSuffix(".ttf") ? String(name.dropLast(4)) : name
        let file = clean + ".ttf"
        var seenPaths = Set<String>()
        var bundles: [Bundle] = [Bundle.main, Bundle(for: TrueTypeFont.self)]
        bundles.append(contentsOf: Bundle.allBundles)
        bundles.append(contentsOf: Bundle.allFrameworks)
        for bundle in bundles {
            if seenPaths.insert(bundle.bundlePath).inserted == false { continue }
            if let url = bundle.url(forResource: clean, withExtension: "ttf", subdirectory: nil) {
                return url
            }
            if let url = bundle.url(forResource: clean, withExtension: "ttf", subdirectory: "Fonts") {
                return url
            }
            if let url = bundle.url(forResource: clean, withExtension: "ttf", subdirectory: "Resources/Fonts") {
                return url
            }
            if let resourceURL = bundle.resourceURL {
                for rel in ["Fonts/\(file)", "Resources/Fonts/\(file)", file] {
                    let direct = resourceURL.appendingPathComponent(rel)
                    if FileManager.default.fileExists(atPath: direct.path) {
                        return direct
                    }
                }
            }
        }
        // Fallback for direct workspace or hosted test environments where sibling .app contains bundle fonts
        let fm = FileManager.default
        var candidates: [URL] = []
        if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(exeDir.appendingPathComponent("Fonts/\(file)"))
            candidates.append(exeDir.appendingPathComponent("../Resources/Fonts/\(file)"))
            if let siblings = try? fm.contentsOfDirectory(at: exeDir.deletingLastPathComponent(), includingPropertiesForKeys: nil) {
                for sibling in siblings where sibling.pathExtension == "app" || sibling.pathExtension == "xctest" {
                    candidates.append(sibling.appendingPathComponent("Fonts/\(file)"))
                    candidates.append(sibling.appendingPathComponent("Resources/Fonts/\(file)"))
                    candidates.append(sibling.appendingPathComponent(file))
                }
            }
        }
        var dir = URL(fileURLWithPath: fm.currentDirectoryPath)
        for _ in 0..<6 {
            candidates.append(dir.appendingPathComponent("Resources/Fonts/\(file)"))
            dir = dir.deletingLastPathComponent()
        }
        for candidate in candidates {
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}
