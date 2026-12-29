// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation

public let AUTO_FONT_ID = "auto"

public enum FontSource: String, Equatable, Sendable {
    case bundled = "BUNDLED"
    case system = "SYSTEM"
    case custom = "CUSTOM"
}

public struct FontOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let source: FontSource

    public init(id: String, displayName: String, source: FontSource) {
        self.id = id
        self.displayName = displayName
        self.source = source
    }
}

public struct FontMatchExplain: Equatable, Sendable {
    public let original: String
    public let step: String
    public let match: String?
    public let confident: Bool
    public let detail: String?

    public init(original: String, step: String, match: String?, confident: Bool, detail: String?) {
        self.original = original
        self.step = step
        self.match = match
        self.confident = confident
        self.detail = detail
    }
}

public enum FaceSource: Equatable, Sendable {
    case asset(String)
    case fileFace(String)
}

/// Supplies replacement fonts for text edits from bundled Liberation/Latin Modern fonts,
/// device system fonts, and user-imported fonts stored in Documents/fonts.
public final class FontCatalog: @unchecked Sendable {
    private let customDir: URL
    private let bundled: [Entry]
    private let system: [Entry]

    private struct Entry {
        let id: String
        let displayName: String
        let source: FontSource
        let embedSubset: Bool
        let load: () -> PDFFont?
    }

    private static let bundledDefs: [(String, String)] = [
        ("LiberationSans-Regular", "Liberation Sans"),
        ("LiberationSans-Bold", "Liberation Sans Bold"),
        ("LiberationSans-Italic", "Liberation Sans Italic"),
        ("LiberationSans-BoldItalic", "Liberation Sans Bold Italic"),
        ("LiberationSerif-Regular", "Liberation Serif"),
        ("LiberationSerif-Bold", "Liberation Serif Bold"),
        ("LiberationSerif-Italic", "Liberation Serif Italic"),
        ("LiberationSerif-BoldItalic", "Liberation Serif Bold Italic"),
        ("LiberationMono-Regular", "Liberation Mono"),
        ("LiberationMono-Bold", "Liberation Mono Bold"),
        ("LiberationMono-Italic", "Liberation Mono Italic"),
        ("LiberationMono-BoldItalic", "Liberation Mono Bold Italic"),
        ("Carlito-Regular", "Carlito"),
        ("Carlito-Bold", "Carlito Bold"),
        ("Carlito-Italic", "Carlito Italic"),
        ("Carlito-BoldItalic", "Carlito Bold Italic"),
        ("Caladea-Regular", "Caladea"),
        ("Caladea-Bold", "Caladea Bold"),
        ("Caladea-Italic", "Caladea Italic"),
        ("Caladea-BoldItalic", "Caladea Bold Italic"),
        ("LatinModernRoman-Regular", "Latin Modern Roman"),
        ("LatinModernRoman-Bold", "Latin Modern Roman Bold"),
        ("LatinModernRoman-Italic", "Latin Modern Roman Italic"),
        ("LatinModernRoman-BoldItalic", "Latin Modern Roman Bold Italic"),
        ("LatinModernSans-Regular", "Latin Modern Sans"),
        ("LatinModernSans-Bold", "Latin Modern Sans Bold"),
        ("LatinModernSans-Italic", "Latin Modern Sans Italic"),
        ("LatinModernSans-BoldItalic", "Latin Modern Sans Bold Italic"),
        ("LatinModernMono-Regular", "Latin Modern Mono"),
        ("LatinModernMono-Italic", "Latin Modern Mono Italic"),
        ("Gelasio-Regular", "Gelasio"),
        ("Gelasio-Bold", "Gelasio Bold"),
        ("Gelasio-Italic", "Gelasio Italic"),
        ("Gelasio-BoldItalic", "Gelasio Bold Italic"),
        ("Selawik-Regular", "Selawik"),
        ("Selawik-Bold", "Selawik Bold"),
        ("P052-Regular", "URW Palladio"),
        ("P052-Bold", "URW Palladio Bold"),
        ("P052-Italic", "URW Palladio Italic"),
        ("P052-BoldItalic", "URW Palladio Bold Italic"),
        ("URWBookman-Regular", "URW Bookman"),
        ("URWBookman-Bold", "URW Bookman Bold"),
        ("URWBookman-Italic", "URW Bookman Italic"),
        ("URWBookman-BoldItalic", "URW Bookman Bold Italic"),
        ("URWGothic-Regular", "URW Gothic"),
        ("URWGothic-Bold", "URW Gothic Bold"),
        ("URWGothic-Italic", "URW Gothic Italic"),
        ("URWGothic-BoldItalic", "URW Gothic Bold Italic"),
        ("C059-Regular", "Century Schoolbook"),
        ("C059-Bold", "Century Schoolbook Bold"),
        ("C059-Italic", "Century Schoolbook Italic"),
        ("C059-BoldItalic", "Century Schoolbook Bold Italic"),
        ("Z003-Regular", "URW Chancery"),
    ]

    private static let systemDefs: [(String, String)] = [
        ("system:Helvetica", "Helvetica"),
        ("system:Helvetica-Bold", "Helvetica Bold"),
        ("system:Helvetica-Oblique", "Helvetica Italic"),
        ("system:Helvetica-BoldOblique", "Helvetica Bold Italic"),
        ("system:TimesNewRoman", "Times New Roman"),
        ("system:TimesNewRoman-Bold", "Times New Roman Bold"),
        ("system:TimesNewRoman-Italic", "Times New Roman Italic"),
        ("system:TimesNewRoman-BoldItalic", "Times New Roman Bold Italic"),
        ("system:Courier", "Courier"),
        ("system:Courier-Bold", "Courier Bold"),
        ("system:Courier-Oblique", "Courier Italic"),
        ("system:Courier-BoldOblique", "Courier Bold Italic"),
        ("system:Georgia", "Georgia"),
        ("system:Arial", "Arial"),
    ]

    public init(customDirectory: URL? = nil) {
        if let dir = customDirectory {
            self.customDir = dir
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.customDir = docs.appendingPathComponent("fonts", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)

        self.bundled = FontCatalog.bundledDefs.map { file, label in
            Entry(id: "bundled:\(file)", displayName: label, source: .bundled, embedSubset: false) {
                PDFFontCatalog.makePDFFont(baseName: file, resourceName: nil)
            }
        }
        self.system = FontCatalog.systemDefs.map { sid, label in
            Entry(id: sid, displayName: label, source: .system, embedSubset: false) {
                let base = sid.replacingOccurrences(of: "system:", with: "")
                return PDFFontCatalog.makePDFFont(baseName: base, resourceName: nil)
            }
        }
    }

    public func options() -> [FontOption] {
        var all: [Entry] = []
        all.append(contentsOf: bundled)
        all.append(contentsOf: system)
        all.append(contentsOf: scanCustom())
        return all.map { FontOption(id: $0.id, displayName: $0.displayName, source: $0.source) }
    }

    public func resolve(_ id: String) -> PDFFont? {
        if let entry = findEntry(id) {
            return entry.load()
        }
        return nil
    }

    /// Best catalog face for the original font.
    public func autoMatchId(original: PDFFont?) -> String? {
        matchInternal(original)?.id
    }

    /// Only the high-confidence matches, for the prefer-confident edit policy.
    public func confidentMatchId(original: PDFFont?) -> String? {
        guard let m = matchInternal(original), m.confident else { return nil }
        return m.id
    }

    /// Which matcher step decided, for the debug overlay.
    public func explainMatch(original: PDFFont?) -> FontMatchExplain {
        let m = matchInternal(original)
        let rawName = original?.fontDescriptor.fontName ?? "(none)"
        let stripped = rawName.components(separatedBy: "+").last ?? rawName
        let cleanedMatch = m?.id.replacingOccurrences(of: "bundled:", with: "")
        return FontMatchExplain(
            original: stripped,
            step: m?.step ?? "none",
            match: cleanedMatch,
            confident: m?.confident ?? false,
            detail: m?.detail
        )
    }

    /// Scale for the substitute's point size so its advance widths match the original's.
    public func widthScale(original: PDFFont?, id: String) -> Float {
        guard let original, id.hasPrefix("bundled:") else { return 1.0 }
        let file = String(id.dropFirst("bundled:".count))
        let family = file.components(separatedBy: "-").first ?? file
        guard let cand = FontCatalog.widthTable[family] else { return 1.0 }
        let refChars = Array(FontCatalog.widthRef)
        var oSum: Float = 0
        var cSum: Float = 0
        var n = 0
        for i in 0..<min(refChars.count, cand.count) {
            let w = original.stringWidth(String(refChars[i]))
            if w > 0 {
                oSum += w
                cSum += cand[i]
                n += 1
            }
        }
        guard n >= 4 && cSum > 0 else { return 1.0 }
        return min(2.0, max(0.5, oSum / cSum))
    }

    public func autoMatchFace(original: PDFFont?) -> FaceSource? {
        guard let id = autoMatchId(original: original) else { return nil }
        return faceFor(id: id)
    }

    public func faceFor(id: String) -> FaceSource? {
        if id.hasPrefix("bundled:") {
            let name = String(id.dropFirst("bundled:".count))
            return .asset("fonts/\(name).ttf")
        }
        if id.hasPrefix("system:") {
            let path = String(id.dropFirst("system:".count))
            if path.lowercased().hasSuffix(".ttc") { return nil }
            return .fileFace(path)
        }
        if id.hasPrefix("custom:") {
            let name = String(id.dropFirst("custom:".count))
            if name.lowercased().hasSuffix(".ttc") { return nil }
            return .fileFace(customDir.appendingPathComponent(name).path)
        }
        return nil
    }

    private struct Match {
        let id: String
        let confident: Bool
        let step: String
        let detail: String?
    }

    private func matchInternal(_ original: PDFFont?) -> Match? {
        guard let original else { return nil }
        let desc = original.fontDescriptor
        let stripped = desc.fontName.components(separatedBy: "+").last ?? desc.fontName
        let lower = stripped.lowercased()
        let family = normalizeFamily(desc.fontName)
        let panose = desc.panose
        let bold = desc.isForceBold || desc.fontWeight >= 600 || (panose?.weight ?? 0) >= 8 ||
            ["bold", "black", "heavy", "semibold"].contains(where: { lower.contains($0) })
        let italic = desc.isItalic || desc.italicAngle != 0 ||
            lower.contains("italic") || lower.contains("oblique")

        if let m = texMatch(family: family, lower: lower, bold: bold, italic: italic) {
            return Match(id: m, confident: true, step: "tex", detail: nil)
        }
        if let fam = aliasFamily(family) {
            return Match(id: "bundled:\(fam)-\(styleSuffix(fam, bold: bold, italic: italic))", confident: true, step: "alias", detail: nil)
        }
        if let sys = systemMatch(family: family, bold: bold, italic: italic) {
            return Match(id: sys, confident: true, step: "system", detail: nil)
        }
        if let (fam, detail) = widthMatch(original: original, desc: desc, lower: lower, panose: panose) {
            return Match(id: "bundled:\(fam)-\(styleSuffix(fam, bold: bold, italic: italic))", confident: true, step: "width", detail: detail)
        }
        let fam = bucketFamily(desc: desc, lower: lower, panose: panose)
        return Match(id: "bundled:\(fam)-\(styleSuffix(fam, bold: bold, italic: italic))", confident: false, step: "panose", detail: nil)
    }

    private func normalizeFamily(_ raw: String) -> String {
        let noSubset = raw.components(separatedBy: "+").last ?? raw
        let head = noSubset.components(separatedBy: ",").first ?? noSubset
        let spaced = head.replacingOccurrences(of: "(?<=[a-z0-9])(?=[A-Z])", with: " ", options: .regularExpression)
        let tokens = spaced.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !FontCatalog.familyNoise.contains($0) }
        return tokens.joined()
    }

    private func texMatch(family: String, lower: String, bold: Bool, italic: Bool) -> String? {
        func has(_ stem: String) -> Bool { family.contains(stem) || lower.hasPrefix(stem) }
        let isTex = [
            "computermodern", "latinmodern", "newcomputermodern", "newcm",
            "lmroman", "lmsans", "lmmono", "cmun",
            "cmr", "cmbx", "cmss", "cmtt", "cmti", "cmsl", "cmcsc", "cmmi",
            "cmbright", "cmbr",
        ].contains(where: has)
        if !isTex { return nil }
        let fam: String
        if ["lmmono", "cmtt", "cmsltt", "cmitt", "cmtex", "newcmmono", "cmuntt", "cmuntb"].contains(where: has) {
            fam = "LatinModernMono"
        } else if ["lmsans", "cmss", "newcmsans", "cmbright", "cmbr", "cmunss"].contains(where: has) {
            fam = "LatinModernSans"
        } else {
            fam = "LatinModernRoman"
        }
        let texBold = bold || lower.contains("bold") || ["cmbx", "cmssbx", "cmunbx"].contains(where: { lower.hasPrefix($0) })
        let texItalic = italic || ["italic", "oblique", "slant"].contains(where: { lower.contains($0) }) ||
            ["cmti", "cmsl", "cmmi", "cmunti", "cmunsl", "cmunit"].contains(where: { lower.hasPrefix($0) })
        return "bundled:\(fam)-\(styleSuffix(fam, bold: texBold, italic: texItalic))"
    }

    private func aliasFamily(_ family: String) -> String? {
        if FontCatalog.widthWords.contains(where: { family.contains($0) }) { return nil }
        if family.contains("calibri") { return "Carlito" }
        if family.contains("cambria") { return "Caladea" }
        if family.contains("arial") || family.contains("helvetica") { return "LiberationSans" }
        if family.contains("times") { return "LiberationSerif" }
        if family.contains("courier") { return "LiberationMono" }
        if family.contains("georgia") { return "Gelasio" }
        if family.contains("segoe") { return "Selawik" }
        if family.contains("palatino") || family.contains("palladio") || family.contains("antiqua") { return "P052" }
        if family.contains("bookman") { return "URWBookman" }
        if family.contains("avantgarde") || family.contains("centurygothic") { return "URWGothic" }
        if family.contains("schoolbook") { return "C059" }
        if family.contains("chancery") { return "Z003" }
        if family == "symbol" { return "LiberationSerif" }
        return nil
    }

    private func systemMatch(family: String, bold: Bool, italic: Bool) -> String? {
        if family.count < 3 { return nil }
        var fallback: String?
        for e in system {
            let stem = (e.id.components(separatedBy: "/").last ?? e.id)
                .components(separatedBy: ".").first ?? e.id
            if normalizeFamily(stem) != family { continue }
            let low = stem.lowercased()
            let eb = low.contains("bold")
            let ei = low.contains("italic") || low.contains("oblique")
            if eb == bold && ei == italic { return e.id }
            if fallback == nil { fallback = e.id }
        }
        return fallback
    }

    private func bucketFamily(desc: PDFFontDescriptor, lower: String, panose: PDFPanoseClassification?) -> String {
        if let p = panose, p.familyKind == 2 {
            if p.proportion == 9 { return "LiberationMono" }
            if p.serifStyle >= 11 && p.serifStyle <= 15 { return "LiberationSans" }
            if p.serifStyle >= 2 && p.serifStyle <= 10 { return "LiberationSerif" }
        }
        let mono = desc.isFixedPitch || ["mono", "courier", "consol"].contains(where: { lower.contains($0) })
        if mono { return "LiberationMono" }
        let serif = desc.isSerif || ["times", "serif", "roman", "georgia", "minion", "garamond"].contains(where: { lower.contains($0) })
        return serif ? "LiberationSerif" : "LiberationSans"
    }

    private func widthMatch(
        original: PDFFont,
        desc: PDFFontDescriptor,
        lower: String,
        panose: PDFPanoseClassification?
    ) -> (String, String)? {
        let refChars = Array(FontCatalog.widthRef)
        var ow = [Float](repeating: 0, count: refChars.count)
        var has = [Bool](repeating: false, count: refChars.count)
        var n = 0
        for i in 0..<refChars.count {
            let w = original.stringWidth(String(refChars[i]))
            if w > 0 {
                ow[i] = w
                has[i] = true
                n += 1
            }
        }
        if n < FontCatalog.widthMinShared { return nil }
        var oMean: Float = 0
        for i in 0..<refChars.count where has[i] { oMean += ow[i] }
        oMean /= Float(n)
        if oMean <= 0 { return nil }

        var best = Float.greatestFiniteMagnitude
        var second = Float.greatestFiniteMagnitude
        var bestFam: String?
        for (fam, cw) in FontCatalog.widthTable {
            var cMean: Float = 0
            for i in 0..<min(refChars.count, cw.count) where has[i] { cMean += cw[i] }
            cMean /= Float(n)
            if cMean <= 0 { continue }
            var d: Float = 0
            for i in 0..<min(refChars.count, cw.count) where has[i] {
                d += abs(ow[i] / oMean - cw[i] / cMean)
            }
            d /= Float(n)
            if d < best {
                second = best
                best = d
                bestFam = fam
            } else if d < second {
                second = d
            }
        }
        guard let fam = bestFam else { return nil }
        let hint = categoryHint(desc: desc, lower: lower, panose: panose)
        if best > FontCatalog.widthThresh || (hint != nil && famCategory(fam) != hint) { return nil }
        return (fam, String(format: "d=%.3f next %.3f", best, second))
    }

    private func categoryHint(desc: PDFFontDescriptor, lower: String, panose: PDFPanoseClassification?) -> String? {
        if let p = panose, p.familyKind == 2 {
            if p.proportion == 9 { return "mono" }
            if p.serifStyle >= 11 && p.serifStyle <= 15 { return "sans" }
            if p.serifStyle >= 2 && p.serifStyle <= 10 { return "serif" }
        }
        if desc.isFixedPitch || ["mono", "courier", "consol"].contains(where: { lower.contains($0) }) {
            return "mono"
        }
        if desc.isSerif || ["times", "serif", "roman", "georgia", "minion", "garamond"].contains(where: { lower.contains($0) }) {
            return "serif"
        }
        return nil
    }

    private func famCategory(_ fam: String) -> String {
        switch fam {
        case "LiberationMono", "LatinModernMono": return "mono"
        case "LiberationSans", "Carlito", "URWGothic", "LatinModernSans": return "sans"
        default: return "serif"
        }
    }

    private func styleSuffix(_ family: String, bold: Bool, italic: Bool) -> String {
        switch family {
        case "LatinModernMono": return italic ? "Italic" : "Regular"
        case "Selawik": return bold ? "Bold" : "Regular"
        case "Z003": return "Regular"
        default:
            if bold && italic { return "BoldItalic" }
            if bold { return "Bold" }
            if italic { return "Italic" }
            return "Regular"
        }
    }

    public func importFont(from url: URL) -> Bool {
        let name = url.lastPathComponent
        let target = uniqueFile(sanitize(name))
        do {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.copyItem(at: url, to: target)
            let size = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int) ?? 0
            if size > 0 { return true }
            try? FileManager.default.removeItem(at: target)
            return false
        } catch {
            return false
        }
    }

    private func findEntry(_ id: String) -> Entry? {
        if let b = bundled.first(where: { $0.id == id }) { return b }
        if let s = system.first(where: { $0.id == id }) { return s }
        return scanCustom().first(where: { $0.id == id })
    }

    private func scanCustom() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: customDir, includingPropertiesForKeys: nil)) ?? []
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            let name = url.lastPathComponent
            let lower = name.lowercased()
            let ttc = lower.hasSuffix(".ttc")
            guard lower.hasSuffix(".ttf") || lower.hasSuffix(".otf") || ttc else { return nil }
            let base = (name as NSString).deletingPathExtension
            return Entry(id: "custom:\(name)", displayName: prettyName(name), source: .custom, embedSubset: ttc) {
                PDFFontCatalog.makePDFFont(baseName: base, resourceName: nil)
            }
        }
    }

    private func prettyName(_ fileName: String) -> String {
        var stem = (fileName as NSString).deletingPathExtension
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "(?<=[a-z])(?=[A-Z])", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.isEmpty { stem = fileName }
        return stem
    }

    private func sanitize(_ name: String) -> String {
        let base = (name.components(separatedBy: "/").last ?? name)
            .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return base.contains(".") ? base : "\(base).ttf"
    }

    private func uniqueFile(_ name: String) -> URL {
        var candidate = customDir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        let ns = name as NSString
        let stem = ns.deletingPathExtension
        let ext = ns.pathExtension.isEmpty ? "ttf" : ns.pathExtension
        var i = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = customDir.appendingPathComponent("\(stem)-\(i).\(ext)")
            i += 1
        }
        return candidate
    }

    public static let widthRef = "iltfraeonscmwuHINOMWg"
    public static let widthThresh: Float = 0.06
    public static let widthMinShared = 8

    public static let widthTable: [String: [Float]] = [
        "LiberationSans": [222, 222, 278, 278, 333, 556, 556, 556, 556, 500, 500, 833, 722, 556, 722, 278, 722, 778, 833, 944, 556],
        "LiberationSerif": [278, 278, 278, 333, 333, 444, 444, 500, 500, 389, 444, 778, 722, 500, 722, 333, 722, 722, 889, 944, 500],
        "LiberationMono": [600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600, 600],
        "Carlito": [229, 229, 335, 305, 349, 479, 498, 527, 525, 391, 423, 799, 715, 525, 623, 252, 646, 662, 855, 890, 471],
        "Caladea": [277, 271, 325, 313, 396, 470, 441, 480, 558, 392, 421, 813, 720, 546, 696, 343, 693, 599, 888, 889, 459],
        "Gelasio": [293, 286, 345, 325, 410, 504, 483, 539, 591, 432, 454, 881, 737, 575, 815, 390, 767, 744, 927, 976, 509],
        "P052": [291, 291, 326, 333, 395, 500, 479, 546, 582, 424, 444, 883, 834, 603, 832, 337, 831, 786, 946, 1000, 556],
        "URWBookman": [300, 300, 380, 320, 440, 580, 520, 560, 660, 520, 520, 940, 780, 680, 800, 340, 740, 800, 920, 960, 540],
        "URWGothic": [200, 200, 339, 314, 301, 683, 650, 655, 610, 388, 647, 938, 831, 608, 683, 226, 740, 869, 919, 960, 673],
        "C059": [315, 315, 389, 333, 444, 556, 500, 500, 611, 463, 444, 889, 778, 611, 833, 407, 815, 778, 944, 981, 537],
        "LatinModernRoman": [278, 278, 389, 306, 392, 500, 444, 500, 556, 394, 444, 833, 722, 556, 750, 361, 750, 778, 917, 1028, 500],
        "LatinModernSans": [239, 239, 361, 306, 342, 481, 444, 500, 517, 383, 444, 794, 683, 517, 708, 278, 708, 736, 875, 944, 500],
        "LatinModernMono": [525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525, 525],
    ]

    public static let familyNoise: Set<String> = [
        "regular", "bold", "italic", "oblique", "light", "medium",
        "semibold", "demibold", "demi", "semi", "black", "heavy", "thin",
        "book", "roman", "mt", "ps", "psmt", "ms",
    ]

    public static let widthWords: [String] = ["narrow", "condensed", "cond", "expanded", "extended"]
}

public enum PDFFontCatalog {
    public static func makePDFFont(baseName: String, resourceName: String?) -> PDFFont {
        let font = PDFFont(baseFontName: baseName, isTwoByte: false, resourceName: resourceName)
        return font
    }
}
