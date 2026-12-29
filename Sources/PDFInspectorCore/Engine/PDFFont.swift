// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation

/// Panose classification matching PDFBox's `PDPanoseClassification`.
public struct PDFPanoseClassification: Equatable, Sendable {
    public var familyKind: Int
    public var serifStyle: Int
    public var weight: Int
    public var proportion: Int
    public var contrast: Int
    public var strokeVariation: Int
    public var armStyle: Int
    public var letterForm: Int
    public var midline: Int
    public var xHeight: Int

    public init(
        familyKind: Int = 2,
        serifStyle: Int = 0,
        weight: Int = 0,
        proportion: Int = 0,
        contrast: Int = 0,
        strokeVariation: Int = 0,
        armStyle: Int = 0,
        letterForm: Int = 0,
        midline: Int = 0,
        xHeight: Int = 0
    ) {
        self.familyKind = familyKind
        self.serifStyle = serifStyle
        self.weight = weight
        self.proportion = proportion
        self.contrast = contrast
        self.strokeVariation = strokeVariation
        self.armStyle = armStyle
        self.letterForm = letterForm
        self.midline = midline
        self.xHeight = xHeight
    }
}

/// Font descriptor matching PDFBox's `PDFontDescriptor`.
public struct PDFFontDescriptor: Equatable, Sendable {
    public var fontName: String
    public var isForceBold: Bool
    public var fontWeight: Float
    public var isItalic: Bool
    public var italicAngle: Float
    public var isFixedPitch: Bool
    public var isSerif: Bool
    public var panose: PDFPanoseClassification?

    public init(
        fontName: String,
        isForceBold: Bool = false,
        fontWeight: Float = 400,
        isItalic: Bool = false,
        italicAngle: Float = 0,
        isFixedPitch: Bool = false,
        isSerif: Bool = false,
        panose: PDFPanoseClassification? = nil
    ) {
        self.fontName = fontName
        self.isForceBold = isForceBold
        self.fontWeight = fontWeight
        self.isItalic = isItalic
        self.italicAngle = italicAngle
        self.isFixedPitch = isFixedPitch
        self.isSerif = isSerif
        self.panose = panose
    }
}

/// Pure-Swift PDF font object with encoding/decoding and glyph displacement widths.
public final class PDFFont: Equatable, @unchecked Sendable {
    public enum EncodingError: Error {
        case unsupportedCharacter(Character)
    }

    public let baseFontName: String
    public let isTwoByte: Bool
    public let fontDescriptor: PDFFontDescriptor
    public let widths: [UInt16: Float]
    public let defaultWidth: Float
    public let bytesPerCode: Int
    public let resourceName: String?

    public init(
        baseFontName: String,
        isTwoByte: Bool = false,
        fontDescriptor: PDFFontDescriptor? = nil,
        widths: [UInt16: Float] = [:],
        defaultWidth: Float = 500,
        resourceName: String? = nil
    ) {
        self.baseFontName = baseFontName
        self.isTwoByte = isTwoByte
        self.fontDescriptor = fontDescriptor ?? PDFFont.standardDescriptor(for: baseFontName)
        self.widths = widths
        self.defaultWidth = defaultWidth
        self.resourceName = resourceName
        self.bytesPerCode = isTwoByte ? 2 : 1
    }

    public static func == (lhs: PDFFont, rhs: PDFFont) -> Bool {
        lhs === rhs || (lhs.baseFontName == rhs.baseFontName && lhs.isTwoByte == rhs.isTwoByte && lhs.resourceName == rhs.resourceName)
    }

    /// Standard metrics for the standard 14 PDF Type 1 fonts.
    public static func standardDescriptor(for baseFont: String) -> PDFFontDescriptor {
        let lower = baseFont.lowercased()
        let isBold = lower.contains("bold")
        let isItalic = lower.contains("italic") || lower.contains("oblique")
        let isSerif = lower.contains("times") || lower.contains("roman")
        let isFixed = lower.contains("courier")
        return PDFFontDescriptor(
            fontName: baseFont,
            isForceBold: isBold,
            fontWeight: isBold ? 700 : 400,
            isItalic: isItalic,
            italicAngle: isItalic ? -12 : 0,
            isFixedPitch: isFixed,
            isSerif: isSerif,
            panose: nil
        )
    }

    public static let helvetica = PDFFont(baseFontName: "Helvetica", isTwoByte: false)
    public static let helveticaBold = PDFFont(baseFontName: "Helvetica-Bold", isTwoByte: false)
    public static let timesRoman = PDFFont(baseFontName: "Times-Roman", isTwoByte: false)
    public static let courier = PDFFont(baseFontName: "Courier", isTwoByte: false)

    /// Decodes bytes into Unicode text and computes total normalized width in text-space units.
    public func decodeBytes(_ bytes: [UInt8], fontSize: Float) -> (text: String, width: Float) {
        var result = ""
        var width: Float = 0
        var i = 0
        while i < bytes.count {
            let code: UInt16
            if bytesPerCode == 2 && i + 1 < bytes.count {
                code = (UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1])
                i += 2
            } else {
                code = UInt16(bytes[i])
                i += 1
            }
            if let scalar = Unicode.Scalar(UInt32(code)) {
                result.append(Character(scalar))
            }
            let w = glyphWidth(code)
            width += (w / 1000.0) * fontSize
        }
        return (result, width)
    }

    public func glyphWidth(_ code: UInt16) -> Float {
        if let w = widths[code] { return w }
        if defaultWidth > 0 && defaultWidth != 500 { return defaultWidth }
        let ascii = Character(UnicodeScalar(UInt8(code & 0xFF)))
        return PDFFont.standardWidth(for: ascii, fontName: baseFontName)
    }

    public func stringWidth(_ text: String) -> Float {
        var total: Float = 0
        for ch in text {
            if ch.isASCII, let ascii = ch.asciiValue {
                total += glyphWidth(UInt16(ascii))
            } else {
                total += defaultWidth
            }
        }
        return total
    }

    /// Encodes a Unicode string to PDF glyph bytes; throws when a character is unsupported.
    public func encode(_ text: String) throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(text.utf8.count)
        for ch in text {
            guard let ascii = ch.asciiValue, ascii >= 32 && ascii <= 126 else {
                throw EncodingError.unsupportedCharacter(ch)
            }
            if bytesPerCode == 2 {
                out.append(0)
                out.append(ascii)
            } else {
                out.append(ascii)
            }
        }
        return out
    }

    public func canEncode(_ text: String) -> Bool {
        return (try? encode(text)) != nil
    }

    /// Standard Helvetica-like advance widths for ASCII characters (in 1/1000 em).
    public static func standardWidth(for ch: Character, fontName: String) -> Float {
        let lower = fontName.lowercased()
        if lower.contains("courier") { return 600 }
        let ref = "iltfraeonscmwuHINOMWg"
        let table: [Float]
        if lower.contains("times") || lower.contains("serif") {
            table = [278, 278, 278, 333, 333, 444, 444, 500, 500, 389, 444, 778, 722, 500, 722, 333, 722, 722, 889, 944, 500]
        } else {
            table = [222, 222, 278, 278, 333, 556, 556, 556, 556, 500, 500, 833, 722, 556, 722, 278, 722, 778, 833, 944, 556]
        }
        if let idx = ref.firstIndex(of: ch) {
            return table[ref.distance(from: ref.startIndex, to: idx)]
        }
        if ch == " " { return lower.contains("times") ? 250 : 278 }
        if ch.isUppercase { return 667 }
        if ch.isNumber { return 556 }
        if ch == "." || ch == "," { return 278 }
        return 500
    }
}
