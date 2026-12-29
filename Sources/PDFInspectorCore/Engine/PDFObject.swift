// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation

/// Reference token for a PDF object stored in a document.
public struct PDFReference: Equatable, Hashable, Sendable {
    public let number: Int
    public let generation: Int

    public init(number: Int, generation: Int = 0) {
        self.number = number
        self.generation = generation
    }
}

/// PDF dictionary retaining insertion order and keyed by UTF-8 PDF name strings.
public struct PDFDictionary: Equatable, Sendable {
    public private(set) var entries: [(key: String, value: PDFObject)]

    public init(_ entries: [(String, PDFObject)] = []) {
        self.entries = entries
    }

    public subscript(key: String) -> PDFObject? {
        get { entries.last(where: { $0.key == key })?.value }
        set {
            if let idx = entries.lastIndex(where: { $0.key == key }) {
                if let newValue {
                    entries[idx] = (key, newValue)
                } else {
                    entries.remove(at: idx)
                }
            } else if let newValue {
                entries.append((key, newValue))
            }
        }
    }

    public var keys: [String] { entries.map(\.key) }
    public var isEmpty: Bool { entries.isEmpty }

    public static func == (lhs: PDFDictionary, rhs: PDFDictionary) -> Bool {
        lhs.entries.count == rhs.entries.count && lhs.entries.elementsEqual(rhs.entries, by: { $0.key == $1.key && $0.value == $1.value })
    }
}

/// Core PDF object value tree, plus content-stream operator and reference wrapper.
public enum PDFObject: Equatable, Sendable {
    case null
    case boolean(Bool)
    case integer(Int)
    case real(Float)
    case name(String)
    case string([UInt8])
    case array([PDFObject])
    case dictionary(PDFDictionary)
    case reference(PDFReference)
    case stream(dictionary: PDFDictionary, data: [UInt8])
    case op(String)

    public var floatValue: Float? {
        switch self {
        case .integer(let i): return Float(i)
        case .real(let f): return f
        default: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .integer(let i): return i
        case .real(let f): return Int(f)
        default: return nil
        }
    }

    public var nameValue: String? {
        if case .name(let s) = self { return s }
        return nil
    }

    public var referenceValue: PDFReference? {
        if case .reference(let r) = self { return r }
        return nil
    }

    public var stringBytes: [UInt8]? {
        if case .string(let bytes) = self { return bytes }
        return nil
    }

    public var arrayValue: [PDFObject]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var dictionaryValue: PDFDictionary? {
        if case .dictionary(let d) = self { return d }
        return nil
    }

    public var streamValue: (dictionary: PDFDictionary, data: [UInt8])? {
        if case .stream(let d, let data) = self { return (d, data) }
        return nil
    }

    public var opName: String? {
        if case .op(let name) = self { return name }
        return nil
    }

    public var isOperator: Bool {
        if case .op = self { return true }
        return false
    }

    public var isNumericOperand: Bool {
        switch self {
        case .integer, .real: return true
        default: return false
        }
    }

    /// Formats the object in canonical PDF content-stream syntax (matching `cosToString` upstream).
    public func cosString(compactASCII: Bool = false) -> String {
        switch self {
        case .null:
            return "null"
        case .boolean(let b):
            return b ? "true" : "false"
        case .integer(let i):
            return String(i)
        case .real(let f):
            return PDFObject.formatNumber(f)
        case .name(let n):
            return "/" + n
        case .string(let bytes):
            return "(" + PDFObject.renderASCIIBytes(bytes, limit: compactASCII ? 32 : Int.max) + ")"
        case .array(let items):
            return "[" + items.map { $0.cosString(compactASCII: compactASCII) }.joined(separator: " ") + "]"
        case .dictionary(let dict):
            let body = dict.entries.map { "/\($0.key) \($0.value.cosString(compactASCII: compactASCII))" }.joined(separator: " ")
            return "<< " + body + " >>"
        case .reference(let ref):
            return "\(ref.number) \(ref.generation) R"
        case .stream(let dict, let data):
            return "<< /Stream \(data.count) bytes \(dict.entries.count) entries >>"
        case .op(let name):
            return name
        }
    }

    /// Serializes the object into PDF file syntax bytes.
    public func serialize() -> Data {
        switch self {
        case .null:
            return Data("null".utf8)
        case .boolean(let b):
            return Data((b ? "true" : "false").utf8)
        case .integer(let i):
            return Data(String(i).utf8)
        case .real(let f):
            return Data(PDFObject.formatNumber(f).utf8)
        case .name(let n):
            return Data(("/" + PDFObject.escapeName(n)).utf8)
        case .string(let bytes):
            return Data(PDFObject.serializeLiteralString(bytes).utf8)
        case .array(let items):
            var out = Data(" [".utf8)
            for (idx, item) in items.enumerated() {
                if idx > 0 { out.append(0x20) }
                out.append(item.serialize())
            }
            out.append(contentsOf: " ]".utf8)
            return out
        case .dictionary(let dict):
            var out = Data("<<".utf8)
            for (key, value) in dict.entries {
                out.append(0x20)
                out.append(contentsOf: ("/" + PDFObject.escapeName(key)).utf8)
                out.append(0x20)
                out.append(value.serialize())
            }
            out.append(contentsOf: " >>".utf8)
            return out
        case .reference(let ref):
            return Data("\(ref.number) \(ref.generation) R".utf8)
        case .stream(let dict, let data):
            var copy = dict
            copy["Length"] = .integer(data.count)
            var out = PDFObject.dictionary(copy).serialize()
            out.append(contentsOf: "\nstream\n".utf8)
            out.append(contentsOf: data)
            out.append(contentsOf: "\nendstream".utf8)
            return out
        case .op(let name):
            return Data(name.utf8)
        }
    }

    public static func formatNumber(_ v: Float) -> String {
        if v.isNaN || v.isInfinite { return "0" }
        let rounded = v.rounded()
        if abs(v - rounded) < 0.0001 {
            return String(Int(rounded))
        }
        return String(format: "%.6f", v)
            .replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\.$", with: "", options: .regularExpression)
    }

    private static func escapeName(_ name: String) -> String {
        var out = ""
        for scalar in name.unicodeScalars {
            let v = scalar.value
            if v <= 0x20 || v >= 0x7F || "#()<>[]{}/%".unicodeScalars.contains(scalar) {
                out += String(format: "#%02X", v)
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    public static func serializeLiteralString(_ bytes: [UInt8]) -> String {
        var out = "("
        for b in bytes {
            switch b {
            case 0x5C: out += "\\\\"
            case 0x28: out += "\\("
            case 0x29: out += "\\)"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x08: out += "\\b"
            case 0x0C: out += "\\f"
            case 0x20...0x7E: out.append(Character(UnicodeScalar(b)))
            default: out += String(format: "\\%03o", b)
            }
        }
        out += ")"
        return out
    }

    public static func renderASCIIBytes(_ bytes: [UInt8], limit: Int = Int.max) -> String {
        var out = ""
        for b in bytes {
            if b >= 32 && b <= 126 {
                out.append(Character(UnicodeScalar(b)))
            } else {
                out.append("·")
            }
            if out.count > limit {
                out.append("…")
                break
            }
        }
        return out
    }
}

/// Serializes a content-stream token array to PDF operator bytes.
public enum ContentStreamWriter {
    public static func writeTokens(_ tokens: [PDFObject]) -> Data {
        var out = Data()
        var first = true
        var lineOps = 0
        for token in tokens {
            if !first {
                out.append(0x20)
            }
            first = false
            out.append(serializeToken(token))
            if token.isOperator {
                lineOps += 1
                if lineOps >= 8 {
                    out.append(0x0A)
                    lineOps = 0
                    first = true
                }
            }
        }
        return out
    }

    private static func serializeToken(_ token: PDFObject) -> Data {
        if case .string(let bytes) = token {
            return Data(PDFObject.serializeLiteralString(bytes).utf8)
        }
        return token.serialize()
    }
}
