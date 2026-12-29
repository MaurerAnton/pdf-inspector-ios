// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation

/// Pure-Swift PDF file parser, object graph loader, content stream tokenizer,
/// PDF 1.5+ cross-reference stream & `/ObjStm` compressed object resolver,
/// incremental updater, and full writer (zero external dependencies).
public final class PDFParser {
    private let bytes: [UInt8]
    public private(set) var xrefOffsets: [Int: Int] = [:]
    public private(set) var compressedObjects: [Int: (container: Int, index: Int)] = [:]
    private var objStmCache: [Int: [PDFObject]] = [:]
    private var objStmHeaderOrder: [Int: [Int]] = [:]
    private let trailer: PDFDictionary

    public init(data: Data) throws {
        self.bytes = Array(data)
        guard let tail = PDFParser.findStartXRef(in: bytes) else {
            throw PDFParseError.missingCrossRef
        }
        let (offsets, compressed, trailerDict) = PDFParser.loadCrossRefAndTrailer(in: bytes, startXRef: tail)
        self.xrefOffsets = offsets
        self.compressedObjects = compressed
        self.trailer = trailerDict
        if self.xrefOffsets.isEmpty && self.compressedObjects.isEmpty {
            self.xrefOffsets = PDFParser.scanLinearObjectOffsets(in: bytes)
        }
    }

    public var trailerDictionary: PDFDictionary { trailer }

    public var rootReference: PDFReference? {
        if case .reference(let ref) = trailer["Root"] { return ref }
        return nil
    }

    public func object(at offset: Int) -> PDFObject? {
        guard offset >= 0 && offset < bytes.count else { return nil }
        let cursor = PDFScanner(bytes: bytes, index: offset)
        _ = cursor.readInteger()
        _ = cursor.readInteger()
        guard cursor.readKeyword() == "obj" else { return nil }
        return cursor.readObject(allowStream: true, parser: self)
    }

    /// Resolves an object by object number, supporting both uncompressed xref offsets
    /// and PDF 1.5+ compressed objects stored inside `/ObjStm` streams.
    public func resolveObject(number: Int) -> PDFObject? {
        if let offset = xrefOffsets[number] {
            return object(at: offset)
        }
        if let comp = compressedObjects[number] {
            return resolveCompressedObject(container: comp.container, index: comp.index, expectedNum: number)
        }
        return nil
    }

    private func resolveCompressedObject(container: Int, index: Int, expectedNum: Int) -> PDFObject? {
        if let cached = objStmCache[container] {
            if let direct = cached[expectedNum] { return direct }
            if let order = objStmHeaderOrder[container], index >= 0, index < order.count {
                return cached[order[index]]
            }
            return nil
        }

        guard let containerOffset = xrefOffsets[container],
              let containerObj = object(at: containerOffset),
              case .stream(let dict, let raw) = containerObj else {
            return nil
        }
        let decoded = decodeStreamData(dict, rawData: raw)
        guard let count = dict["N"]?.intValue,
              let first = dict["First"]?.intValue,
              count > 0, first >= 0, first <= decoded.count else {
            return nil
        }

        let headerScanner = PDFScanner(bytes: decoded, index: 0)
        var pairs: [(num: Int, relOffset: Int)] = []
        pairs.reserveCapacity(count)
        for _ in 0..<count {
            guard let num = headerScanner.readInteger(),
                  let rel = headerScanner.readInteger() else { break }
            pairs.append((num, rel))
        }

        var parsedMap: [Int: PDFObject] = [:]
        var order: [Int] = []
        order.reserveCapacity(pairs.count)
        for pair in pairs {
            let pos = first + pair.relOffset
            guard pos >= 0 && pos < decoded.count else { continue }
            let objScanner = PDFScanner(bytes: decoded, index: pos)
            if let parsed = objScanner.readObject(allowStream: false, parser: self, contentStreamMode: false) {
                parsedMap[pair.num] = parsed
                order.append(pair.num)
            }
        }
        objStmCache[container] = parsedMap
        objStmHeaderOrder[container] = order

        if let target = parsedMap[expectedNum] {
            return target
        }
        if index >= 0 && index < order.count {
            return parsedMap[order[index]]
        }
        return nil
    }

    public func resolve(_ obj: PDFObject, depth: Int = 0) -> PDFObject {
        guard depth < 32 else { return .null }
        if case .reference(let ref) = obj {
            guard let target = resolveObject(number: ref.number) else {
                return .null
            }
            return resolve(target, depth: depth + 1)
        }
        return obj
    }

    public func resolveDictionary(_ obj: PDFObject) -> PDFDictionary? {
        switch resolve(obj) {
        case .dictionary(let d):
            return d
        case .stream(let d, _):
            return d
        default:
            return nil
        }
    }

    /// Decodes a stream's payload by applying any supported `/Filter` chain and decode parameters.
    public func decodeStreamData(_ dict: PDFDictionary, rawData: [UInt8]) -> [UInt8] {
        var current = rawData
        var filters: [String] = []
        var decodeParams: [PDFDictionary] = []

        if let filterObj = dict["Filter"] {
            let resolved = resolve(filterObj)
            if case .name(let single) = resolved {
                filters = [single]
            } else if case .array(let arr) = resolved {
                filters = arr.compactMap { resolve($0).nameValue }
            }
        }

        if let paramsObj = dict["DecodeParms"] {
            let resolved = resolve(paramsObj)
            if case .dictionary(let single) = resolved {
                decodeParams = [single]
            } else if case .array(let arr) = resolved {
                decodeParams = arr.map { resolveDictionary($0) ?? PDFDictionary() }
            }
        }

        for (idx, filter) in filters.enumerated() {
            let params = idx < decodeParams.count ? decodeParams[idx] : PDFDictionary()
            current = PDFParser.applyFilter(filter, to: current, params: params)
        }
        return current
    }

    private static func applyFilter(_ filter: String, to input: [UInt8], params: PDFDictionary) -> [UInt8] {
        var current = input
        switch filter {
        case "FlateDecode", "Fl":
            if let inflated = try? Flate.decode(current) {
                current = inflated
            }
        case "ASCIIHexDecode", "AHx":
            current = Flate.decodeASCIIHex(current)
        case "ASCII85Decode", "A85":
            current = Flate.decodeASCII85(current)
        default:
            break
        }
        let predictor = params["Predictor"]?.intValue ?? 1
        if predictor > 1 {
            let columns = params["Columns"]?.intValue ?? 1
            let colors = params["Colors"]?.intValue ?? 1
            let bpc = params["BitsPerComponent"]?.intValue ?? 8
            current = Flate.undoPredictor(
                current,
                predictor: predictor,
                columns: columns,
                colors: colors,
                bitsPerComponent: bpc
            )
        }
        return current
    }

    public func pageReferences() -> [PDFReference] {
        guard let rootRef = rootReference,
              let rootDict = resolveDictionary(.reference(rootRef)),
              let pagesRef = rootDict["Pages"] else {
            return []
        }
        var out: [PDFReference] = []
        var visited = Set<Int>()
        collectPages(from: pagesRef, into: &out, visited: &visited)
        return out
    }

    private func collectPages(from obj: PDFObject, into out: inout [PDFReference], visited: inout Set<Int>) {
        if case .reference(let ref) = obj {
            if visited.contains(ref.number) { return }
            visited.insert(ref.number)
        }
        guard let dict = resolveDictionary(obj) else { return }
        let type = resolve(dict["Type"] ?? .null).nameValue
        if type == "Page" {
            if case .reference(let ref) = obj {
                out.append(ref)
            }
            return
        }
        if let kids = resolve(dict["Kids"] ?? .null).arrayValue {
            for kid in kids {
                collectPages(from: kid, into: &out, visited: &visited)
            }
        }
    }

    private static func findStartXRef(in bytes: [UInt8]) -> Int? {
        let needle = Array("startxref".utf8)
        guard bytes.count >= needle.count else { return nil }
        var i = bytes.count - needle.count
        while i >= 0 {
            var matched = true
            for j in 0..<needle.count where bytes[i + j] != needle[j] {
                matched = false
                break
            }
            if matched {
                let cursor = PDFScanner(bytes: bytes, index: i + needle.count)
                return cursor.readInteger()
            }
            i -= 1
        }
        return nil
    }

    private static func loadCrossRefAndTrailer(
        in bytes: [UInt8],
        startXRef: Int
    ) -> ([Int: Int], [Int: (container: Int, index: Int)], PDFDictionary) {
        var offsets: [Int: Int] = [:]
        var compressed: [Int: (container: Int, index: Int)] = [:]
        var trailer = PDFDictionary()
        var visited = Set<Int>()
        var hybridVisited = Set<Int>()

        func parseXRefStream(at offset: Int, allowOverride: Bool) -> PDFDictionary? {
            guard offset >= 0 && offset < bytes.count else { return nil }
            let cursor = PDFScanner(bytes: bytes, index: offset)
            guard cursor.readInteger() != nil,
                  cursor.readInteger() != nil,
                  cursor.readKeyword() == "obj" else {
                return nil
            }
            guard let streamObj = cursor.readObject(allowStream: true, parser: nil),
                  case .stream(let dict, let rawData) = streamObj else {
                return nil
            }

            var decoded = rawData
            var filters: [String] = []
            if case .name(let f) = dict["Filter"] ?? .null {
                filters = [f]
            } else if case .array(let arr) = dict["Filter"] ?? .null {
                filters = arr.compactMap(\.nameValue)
            }
            var paramsDict = PDFDictionary()
            if case .dictionary(let d) = dict["DecodeParms"] ?? .null {
                paramsDict = d
            }
            for filter in filters {
                decoded = applyFilter(filter, to: decoded, params: paramsDict)
            }

            let wObj = dict["W"]?.arrayValue ?? []
            let w = wObj.map { $0.intValue ?? 0 }
            let size = dict["Size"]?.intValue ?? 0
            let indexArr: [Int]
            if let idx = dict["Index"]?.arrayValue, idx.count >= 2 {
                indexArr = idx.compactMap(\.intValue)
            } else {
                indexArr = [0, size]
            }
            let rowLen = max(1, w.reduce(0, +))
            var pos = 0
            var pairIdx = 0
            while pairIdx + 1 < indexArr.count && pos + rowLen <= decoded.count {
                let startObj = indexArr[pairIdx]
                let count = indexArr[pairIdx + 1]
                pairIdx += 2
                for i in 0..<count {
                    if pos + rowLen > decoded.count { break }
                    var fieldVals = [0, 0, 0]
                    var fieldPos = 0
                    for fieldIdx in 0..<3 {
                        let width = fieldIdx < w.count ? w[fieldIdx] : 0
                        var val = 0
                        for _ in 0..<width {
                            guard fieldPos + 0 < rowLen, pos + fieldPos < decoded.count else { break }
                            val = (val << 8) | Int(decoded[pos + fieldPos])
                            fieldPos += 1
                        }
                        fieldVals[fieldIdx] = val
                    }
                    let type = (w.count > 0 && w[0] == 0) ? 1 : fieldVals[0]
                    let objNum = startObj + i
                    let alreadyPresent = offsets[objNum] != nil || compressed[objNum] != nil
                    if allowOverride || !alreadyPresent {
                        if type == 1 {
                            offsets[objNum] = fieldVals[1]
                            compressed.removeValue(forKey: objNum)
                        } else if type == 2 {
                            compressed[objNum] = (container: fieldVals[1], index: fieldVals[2])
                            offsets.removeValue(forKey: objNum)
                        }
                    }
                    pos += rowLen
                }
            }
            return dict
        }

        var currentStart = startXRef
        while currentStart >= 0 && currentStart < bytes.count && visited.insert(currentStart).inserted {
            let cursor = PDFScanner(bytes: bytes, index: currentStart)
            let keyword = cursor.readKeyword()
            if keyword == "xref" {
                while let first = cursor.peekToken() {
                    if first == "trailer" { break }
                    guard let startObj = cursor.readInteger(),
                          let count = cursor.readInteger() else { break }
                    for i in 0..<count {
                        let entryOffset = cursor.readInteger() ?? 0
                        _ = cursor.readInteger()
                        let flag = cursor.readKeyword()
                        let objNum = startObj + i
                        if flag == "n" && entryOffset > 0 && offsets[objNum] == nil && compressed[objNum] == nil {
                            offsets[objNum] = entryOffset
                        }
                    }
                }
                var localTrailer = PDFDictionary()
                if cursor.readKeyword() == "trailer" {
                    if case .dictionary(let d) = cursor.readObject(allowStream: false, parser: nil) {
                        localTrailer = d
                    }
                }
                for (k, v) in localTrailer.entries where trailer[k] == nil {
                    trailer[k] = v
                }
                // Hybrid-reference files point to an xref stream via /XRefStm.
                if let xrefStm = localTrailer["XRefStm"]?.intValue, hybridVisited.insert(xrefStm).inserted {
                    _ = parseXRefStream(at: xrefStm, allowOverride: false)
                }
                if let prev = localTrailer["Prev"]?.intValue {
                    currentStart = prev
                } else {
                    break
                }
            } else {
                if let xrefTrailer = parseXRefStream(at: currentStart, allowOverride: true) {
                    for (k, v) in xrefTrailer.entries where trailer[k] == nil {
                        trailer[k] = v
                    }
                    if let prev = xrefTrailer["Prev"]?.intValue {
                        currentStart = prev
                    } else {
                        break
                    }
                } else {
                    break
                }
            }
        }

        if offsets.isEmpty && compressed.isEmpty {
            offsets = scanLinearObjectOffsets(in: bytes)
        }
        return (offsets, compressed, trailer)
    }

    private static func scanLinearObjectOffsets(in bytes: [UInt8]) -> [Int: Int] {
        var map: [Int: Int] = [:]
        let pattern = Array(" obj".utf8)
        var i = 0
        while i < bytes.count {
            if bytes[i] >= 0x30 && bytes[i] <= 0x39 {
                let lineStart = i
                let numStart = i
                while i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 { i += 1 }
                let numStr = String(bytes: bytes[numStart..<i], encoding: .ascii) ?? ""
                while i < bytes.count && bytes[i] == 0x20 { i += 1 }
                let genStart = i
                while i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 { i += 1 }
                _ = genStart
                if i + pattern.count <= bytes.count {
                    var match = true
                    for j in 0..<pattern.count where bytes[i + j] != pattern[j] {
                        match = false
                        break
                    }
                    if match, let objNum = Int(numStr) {
                        map[objNum] = lineStart
                    }
                }
            } else {
                i += 1
            }
        }
        return map
    }
}

public enum PDFParseError: Error {
    case missingCrossRef
    case malformedObject
}

/// Tokenizer and object reader used by both body object parsing and content-stream scanning.
public final class PDFScanner {
    public let bytes: [UInt8]
    public var index: Int

    public init(bytes: [UInt8], index: Int = 0) {
        self.bytes = bytes
        self.index = index
    }

    public var isAtEnd: Bool { index >= bytes.count }

    public func skipWhitespaceAndComments() {
        while index < bytes.count {
            let b = bytes[index]
            if b == 0x25 {
                while index < bytes.count && bytes[index] != 0x0A && bytes[index] != 0x0D {
                    index += 1
                }
            } else if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C || b == 0x00 {
                index += 1
            } else {
                break
            }
        }
    }

    public func peekToken() -> String? {
        let saved = index
        skipWhitespaceAndComments()
        let tok = readRawToken()
        index = saved
        return tok
    }

    public func readKeyword() -> String? {
        skipWhitespaceAndComments()
        let start = index
        var out = ""
        while index < bytes.count {
            let b = bytes[index]
            if isDelimiter(b) || isWhitespace(b) { break }
            out.append(Character(UnicodeScalar(b)))
            index += 1
        }
        return index > start ? out : nil
    }

    public func readInteger() -> Int? {
        skipWhitespaceAndComments()
        let saved = index
        var sign = 1
        if index < bytes.count && bytes[index] == 0x2D {
            sign = -1
            index += 1
        } else if index < bytes.count && bytes[index] == 0x2B {
            index += 1
        }
        let digitStart = index
        while index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
            index += 1
        }
        if index == digitStart {
            index = saved
            return nil
        }
        if index < bytes.count && bytes[index] == 0x2E {
            index = saved
            return nil
        }
        let str = String(bytes: bytes[digitStart..<index], encoding: .ascii) ?? "0"
        return (Int(str) ?? 0) * sign
    }

    /// Reads one PDF body object or content-stream token.
    public func readObject(allowStream: Bool = false, parser: PDFParser? = nil, contentStreamMode: Bool = false) -> PDFObject? {
        skipWhitespaceAndComments()
        guard index < bytes.count else { return nil }
        let b = bytes[index]

        if b == 0x3C && index + 1 < bytes.count && bytes[index + 1] == 0x3C {
            if allowStream {
                return readObjectOrStream(parser: parser)
            }
            let dict = readDictionary(parser: parser)
            return .dictionary(dict)
        }
        if b == 0x5B {
            return readArray(parser: parser, contentStreamMode: contentStreamMode)
        }
        if b == 0x2F {
            return .name(readName())
        }
        if b == 0x28 {
            return .string(readLiteralString())
        }
        if b == 0x3C {
            return .string(readHexString())
        }

        let saved = index
        let tok = readRawToken()
        guard let word = tok else { return nil }
        if word == "true" { return .boolean(true) }
        if word == "false" { return .boolean(false) }
        if word == "null" { return .null }
        if let num = parseNumber(word) {
            if !contentStreamMode, case .integer(let objNum) = num, objNum >= 0 {
                let afterNum = index
                if let gen = readInteger() {
                    skipWhitespaceAndComments()
                    if index < bytes.count && bytes[index] == 0x52 {
                        let nextIdx = index + 1
                        if nextIdx >= bytes.count || isWhitespace(bytes[nextIdx]) || isDelimiter(bytes[nextIdx]) {
                            index = nextIdx
                            return .reference(PDFReference(number: objNum, generation: gen))
                        }
                    }
                }
                index = afterNum
            }
            return num
        }
        if contentStreamMode {
            return .op(word)
        }
        index = saved
        _ = readRawToken()
        return .op(word)
    }

    private func readDictionary(parser: PDFParser?) -> PDFDictionary {
        index += 2
        var entries: [(String, PDFObject)] = []
        while index < bytes.count {
            skipWhitespaceAndComments()
            if index + 1 < bytes.count && bytes[index] == 0x3E && bytes[index + 1] == 0x3E {
                index += 2
                break
            }
            guard index < bytes.count && bytes[index] == 0x2F else {
                _ = readObject(allowStream: false, parser: parser, contentStreamMode: false)
                continue
            }
            let key = readName()
            guard let value = readObject(allowStream: false, parser: parser, contentStreamMode: false) else { break }
            entries.append((key, value))
        }
        return PDFDictionary(entries)
    }

    private func readArray(parser: PDFParser?, contentStreamMode: Bool) -> PDFObject {
        index += 1
        var items: [PDFObject] = []
        while index < bytes.count {
            skipWhitespaceAndComments()
            if index < bytes.count && bytes[index] == 0x5D {
                index += 1
                break
            }
            guard let item = readObject(allowStream: false, parser: parser, contentStreamMode: contentStreamMode) else {
                break
            }
            items.append(item)
        }
        return .array(items)
    }

    private func readName() -> String {
        index += 1
        var raw: [UInt8] = []
        while index < bytes.count {
            let b = bytes[index]
            if isWhitespace(b) || isDelimiter(b) { break }
            raw.append(b)
            index += 1
        }
        var out: [UInt8] = []
        var i = 0
        while i < raw.count {
            if raw[i] == 0x23 && i + 2 < raw.count,
               let hi = hexVal(raw[i + 1]), let lo = hexVal(raw[i + 2]) {
                out.append((hi << 4) | lo)
                i += 3
            } else {
                out.append(raw[i])
                i += 1
            }
        }
        return String(bytes: out, encoding: .isoLatin1) ?? String(bytes: out, encoding: .utf8) ?? ""
    }

    private func readLiteralString() -> [UInt8] {
        index += 1
        var depth = 1
        var out: [UInt8] = []
        while index < bytes.count && depth > 0 {
            let b = bytes[index]
            index += 1
            if b == 0x5C {
                guard index < bytes.count else { break }
                let esc = bytes[index]
                index += 1
                switch esc {
                case 0x6E: out.append(0x0A)
                case 0x72: out.append(0x0D)
                case 0x74: out.append(0x09)
                case 0x62: out.append(0x08)
                case 0x66: out.append(0x0C)
                case 0x28: out.append(0x28)
                case 0x29: out.append(0x29)
                case 0x5C: out.append(0x5C)
                case 0x0D:
                    if index < bytes.count && bytes[index] == 0x0A { index += 1 }
                case 0x0A:
                    break
                case 0x30...0x37:
                    var octal = Int(esc - 0x30)
                    for _ in 0..<2 where index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x37 {
                        octal = octal * 8 + Int(bytes[index] - 0x30)
                        index += 1
                    }
                    out.append(UInt8(octal & 0xFF))
                default:
                    out.append(esc)
                }
            } else if b == 0x28 {
                depth += 1
                out.append(b)
            } else if b == 0x29 {
                depth -= 1
                if depth > 0 { out.append(b) }
            } else {
                out.append(b)
            }
        }
        return out
    }

    private func readHexString() -> [UInt8] {
        index += 1
        var hexDigits: [UInt8] = []
        while index < bytes.count {
            let b = bytes[index]
            index += 1
            if b == 0x3E { break }
            if hexVal(b) != nil { hexDigits.append(b) }
        }
        if hexDigits.count % 2 == 1 { hexDigits.append(0x30) }
        var out: [UInt8] = []
        var i = 0
        while i + 1 < hexDigits.count {
            let hi = hexVal(hexDigits[i]) ?? 0
            let lo = hexVal(hexDigits[i + 1]) ?? 0
            out.append((hi << 4) | lo)
            i += 2
        }
        return out
    }

    /// Reads the dictionary and optional `stream ... endstream` payload at the current cursor.
    public func readObjectOrStream(parser: PDFParser? = nil) -> PDFObject? {
        skipWhitespaceAndComments()
        let dict = readDictionary(parser: parser)
        let saved = index
        skipWhitespaceAndComments()
        if index + 6 <= bytes.count, String(bytes: bytes[index..<(index + 6)], encoding: .ascii) == "stream" {
            index += 6
            if index < bytes.count && bytes[index] == 0x0D { index += 1 }
            if index < bytes.count && bytes[index] == 0x0A { index += 1 }
            let dataStart = index
            let resolvedLength: Int?
            if let lenObj = dict["Length"] {
                resolvedLength = (parser?.resolve(lenObj) ?? lenObj).intValue
            } else {
                resolvedLength = nil
            }
            let length = resolvedLength ?? -1
            var dataEnd = -1
            if length >= 0 && dataStart + length <= bytes.count {
                dataEnd = dataStart + length
            }
            if dataEnd < 0 || !looksLikeEndStream(at: dataEnd) {
                let marker = Array("endstream".utf8)
                var pos = dataStart
                dataEnd = bytes.count
                while pos + marker.count <= bytes.count {
                    var ok = true
                    for j in 0..<marker.count where bytes[pos + j] != marker[j] {
                        ok = false
                        break
                    }
                    if ok {
                        dataEnd = pos
                        while dataEnd > dataStart && (bytes[dataEnd - 1] == 0x0A || bytes[dataEnd - 1] == 0x0D) {
                            dataEnd -= 1
                        }
                        break
                    }
                    pos += 1
                }
            }
            let payload = Array(bytes[dataStart..<min(dataEnd, bytes.count)])
            index = min(dataEnd, bytes.count)
            _ = readKeyword()
            return .stream(dictionary: dict, data: payload)
        }
        index = saved
        return .dictionary(dict)
    }

    private func looksLikeEndStream(at pos: Int) -> Bool {
        var p = pos
        while p < bytes.count && (bytes[p] == 0x0A || bytes[p] == 0x0D || bytes[p] == 0x20) { p += 1 }
        let marker = Array("endstream".utf8)
        guard p + marker.count <= bytes.count else { return false }
        for j in 0..<marker.count where bytes[p + j] != marker[j] { return false }
        return true
    }

    public func readRawToken() -> String? {
        skipWhitespaceAndComments()
        guard index < bytes.count else { return nil }
        let b = bytes[index]
        if isDelimiter(b) {
            if b == 0x3C && index + 1 < bytes.count && bytes[index + 1] == 0x3C {
                index += 2
                return "<<"
            }
            if b == 0x3E && index + 1 < bytes.count && bytes[index + 1] == 0x3E {
                index += 2
                return ">>"
            }
            index += 1
            return String(UnicodeScalar(b))
        }
        let start = index
        while index < bytes.count && !isWhitespace(bytes[index]) && !isDelimiter(bytes[index]) {
            index += 1
        }
        return String(bytes: bytes[start..<index], encoding: .isoLatin1) ?? String(bytes: bytes[start..<index], encoding: .utf8)
    }

    private func parseNumber(_ word: String) -> PDFObject? {
        guard !word.isEmpty else { return nil }
        if !word.contains(".") {
            if let i = Int(word) { return .integer(i) }
            return nil
        }
        if let f = Float(word) { return .real(f) }
        return nil
    }

    private func hexVal(_ b: UInt8) -> UInt8? {
        if b >= 0x30 && b <= 0x39 { return b - 0x30 }
        if b >= 0x41 && b <= 0x46 { return b - 0x41 + 10 }
        if b >= 0x61 && b <= 0x66 { return b - 0x61 + 10 }
        return nil
    }

    private func isWhitespace(_ b: UInt8) -> Bool {
        b == 0x00 || b == 0x09 || b == 0x0A || b == 0x0C || b == 0x0D || b == 0x20
    }

    private func isDelimiter(_ b: UInt8) -> Bool {
        switch b {
        case 0x28, 0x29, 0x3C, 0x3E, 0x5B, 0x5D, 0x7B, 0x7D, 0x2F, 0x25:
            return true
        default:
            return false
        }
    }
}

extension PDFParser {
    public func loadPage(_ index: Int) -> PDFPageModel? {
        let refs = pageReferences()
        guard index >= 0 && index < refs.count else { return nil }
        return loadPage(reference: refs[index], index: index)
    }

    public func loadPage(reference: PDFReference, index: Int) -> PDFPageModel {
        guard let pageDict = resolveDictionary(.reference(reference)) else {
            let fallback = Bounds(minX: 0, minY: 0, maxX: 612, maxY: 792)
            return PDFPageModel(
                index: index,
                reference: reference,
                dictionary: PDFDictionary(),
                resources: PDFDictionary(),
                mediaBox: fallback,
                cropBox: fallback,
                rotation: 0,
                contentBytes: [],
                contentObjectNumbers: []
            )
        }
        let media = parseRect(resolve(pageDict["MediaBox"] ?? .null)) ?? Bounds(minX: 0, minY: 0, maxX: 612, maxY: 792)
        let crop = parseRect(resolve(pageDict["CropBox"] ?? .null)) ?? media
        let rotation = resolve(pageDict["Rotate"] ?? .null).intValue ?? 0
        let resources = resolveDictionary(pageDict["Resources"] ?? .null) ?? PDFDictionary()

        var contentBytes: [UInt8] = []
        var contentObjNums: [Int] = []
        if let contentsObj = pageDict["Contents"] {
            let resolved = resolve(contentsObj)
            if case .stream(let dict, let raw) = resolved {
                contentBytes = decodeStreamData(dict, rawData: raw)
            } else if case .array(let arr) = resolved {
                for item in arr {
                    let r = resolve(item)
                    if case .stream(let dict, let raw) = r {
                        let decoded = decodeStreamData(dict, rawData: raw)
                        contentBytes.append(contentsOf: decoded)
                        contentBytes.append(0x0A)
                    }
                    if case .reference(let ref) = item {
                        contentObjNums.append(ref.number)
                    }
                }
            }
            if case .reference(let ref) = contentsObj {
                contentObjNums = [ref.number]
            }
        }

        return PDFPageModel(
            index: index,
            reference: reference,
            dictionary: pageDict,
            resources: resources,
            mediaBox: media,
            cropBox: crop,
            rotation: rotation,
            contentBytes: contentBytes,
            contentObjectNumbers: contentObjNums
        )
    }

    private func parseRect(_ obj: PDFObject?) -> Bounds? {
        guard let arr = obj?.arrayValue, arr.count >= 4,
              let x0 = arr[0].floatValue, let y0 = arr[1].floatValue,
              let x1 = arr[2].floatValue, let y1 = arr[3].floatValue else { return nil }
        return Bounds(minX: min(x0, x1), minY: min(y0, y1), maxX: max(x0, x1), maxY: max(y0, y1))
    }
}
