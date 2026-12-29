// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation
import CoreGraphics
import CoreText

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

/// Supplies replacement fonts for text edits from all 53 bundled Liberation/Carlito/Caladea/
/// Gelasio/LatinModern/URW TTF files, device system fonts, and user-imported fonts stored
/// in Documents/fonts, with real TrueType Unicode cmap, hmtx metrics, and CoreText bridging.
public final class FontCatalog: @unchecked Sendable {
    public let customDir: URL
    private let resourceBundle: Bundle?
    private let bundled: [Entry]
    private let system: [Entry]
    private let systemFileMap: [String: URL]

    private struct Entry {
        let id: String
        let displayName: String
        let source: FontSource
        let embedSubset: Bool
        let load: (String?, String?) -> PDFFont?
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

    private static let systemDefs: [(String, String, String, Bool, Bool, Bool)] = [
        ("system:Helvetica", "Helvetica", "Helvetica", false, false, false),
        ("system:Helvetica-Bold", "Helvetica Bold", "Helvetica-Bold", true, false, false),
        ("system:Helvetica-Oblique", "Helvetica Italic", "Helvetica-Oblique", false, true, false),
        ("system:Helvetica-BoldOblique", "Helvetica Bold Italic", "Helvetica-BoldOblique", true, true, false),
        ("system:TimesNewRoman", "Times New Roman", "TimesNewRomanPSMT", false, false, true),
        ("system:TimesNewRoman-Bold", "Times New Roman Bold", "TimesNewRomanPS-BoldMT", true, false, true),
        ("system:TimesNewRoman-Italic", "Times New Roman Italic", "TimesNewRomanPS-ItalicMT", false, true, true),
        ("system:TimesNewRoman-BoldItalic", "Times New Roman Bold Italic", "TimesNewRomanPS-BoldItalicMT", true, true, true),
        ("system:Courier", "Courier", "Courier", false, false, true),
        ("system:Courier-Bold", "Courier Bold", "Courier-Bold", true, false, true),
        ("system:Courier-Oblique", "Courier Italic", "Courier-Oblique", false, true, true),
        ("system:Courier-BoldOblique", "Courier Bold Italic", "Courier-BoldOblique", true, true, true),
        ("system:Georgia", "Georgia", "Georgia", false, false, true),
        ("system:Arial", "Arial", "ArialMT", false, false, false),
    ]

    public init(customDirectory: URL? = nil, bundle: Bundle? = nil) {
        if let dir = customDirectory {
            self.customDir = dir
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.customDir = docs.appendingPathComponent("fonts", isDirectory: true)
        }
        self.resourceBundle = bundle
        try? FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)

        let sysFileMap = FontCatalog.buildSystemFontFileMap()
        self.systemFileMap = sysFileMap

        self.bundled = FontCatalog.bundledDefs.map { file, label in
            Entry(id: "bundled:\(file)", displayName: label, source: .bundled, embedSubset: false) { resName, _ in
                let tt = FontCatalog.loadBundledTrueType(named: file, bundle: bundle)
                return PDFFontCatalog.makePDFFont(
                    baseName: file,
                    resourceName: resName,
                    trueType: tt
                )
            }
        }

        self.system = FontCatalog.systemDefs.map { sid, label, psName, bold, italic, fixed in
            Entry(id: sid, displayName: label, source: .system, embedSubset: false) { resName, _ in
                let fileURL = sysFileMap[sid]
                var tt: TrueTypeFont?
                if let url = fileURL, let data = try? Data(contentsOf: url) {
                    tt = TrueTypeFont(data: data)
                }
                if let tt {
                    return PDFFontCatalog.makePDFFont(
                        baseName: psName,
                        resourceName: resName,
                        trueType: tt
                    )
                }
                let descriptor = PDFFontDescriptor(
                    fontName: psName,
                    isForceBold: bold,
                    fontWeight: bold ? 700 : 400,
                    isItalic: italic,
                    italicAngle: italic ? -12 : 0,
                    isFixedPitch: fixed,
                    isSerif: psName.lowercased().contains("times") || psName.lowercased().contains("georgia")
                )
                return PDFFont(baseFontName: psName, fontDescriptor: descriptor, resourceName: resName)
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
        resolve(id: id, resourceName: nil)
    }

    public func resolve(id: String, resourceName: String?) -> PDFFont? {
        guard let entry = findEntry(id) else { return nil }
        if let font = entry.load(resourceName, customDir.path) {
            return font
        }
        return nil
    }

    public func loadTrueType(id: String) -> TrueTypeFont? {
        if id.hasPrefix("bundled:") {
            let file = String(id.dropFirst("bundled:".count))
            return FontCatalog.loadBundledTrueType(named: file, bundle: resourceBundle)
        }
        if id.hasPrefix("system:"), let url = systemFileMap[id],
           let data = try? Data(contentsOf: url) {
            return TrueTypeFont(data: data)
        }
        if id.hasPrefix("custom:") {
            let name = String(id.dropFirst("custom:".count))
            let url = customDir.appendingPathComponent(name)
            if let data = try? Data(contentsOf: url) {
                return TrueTypeFont(data: data)
            }
        }
        return nil
    }

    public func loadEmbeddedData(id: String) -> Data? {
        if id.hasPrefix("bundled:") {
            let file = String(id.dropFirst("bundled:".count))
            return FontCatalog.loadBundledData(named: file, bundle: resourceBundle)
        }
        if id.hasPrefix("system:"), let url = systemFileMap[id] {
            return try? Data(contentsOf: url)
        }
        if id.hasPrefix("custom:") {
            let name = String(id.dropFirst("custom:".count))
            let url = customDir.appendingPathComponent(name)
            return try? Data(contentsOf: url)
        }
        return nil
    }

    public func loadCoreTextFont(face: FaceSource, size: CGFloat) -> CTFont? {
        switch face {
        case .asset(let path):
            let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            if let tt = FontCatalog.loadBundledTrueType(named: stem, bundle: resourceBundle),
               let ct = tt.makeCTFont(size: size) {
                return ct
            }
            return nil
        case .fileFace(let path):
            let url = URL(fileURLWithPath: path)
            if let data = try? Data(contentsOf: url) {
                if let tt = TrueTypeFont(data: data), let ct = tt.makeCTFont(size: size) {
                    return ct
                }
                if let provider = CGDataProvider(data: data as CFData),
                   let cgFont = CGFont(provider) {
                    return CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
                }
            }
            let stem = (url.lastPathComponent as NSString).deletingPathExtension
            return CTFontCreateWithName(stem as CFString, size, nil)
        }
    }

    public func loadCoreTextFont(id: String, size: CGFloat) -> CTFont? {
        if let tt = loadTrueType(id: id), let ct = tt.makeCTFont(size: size) {
            return ct
        }
        if id.hasPrefix("system:") {
            let ps = String(id.dropFirst("system:".count))
            return CTFontCreateWithName(ps as CFString, size, nil)
        }
        if let data = loadEmbeddedData(id: id),
           let provider = CGDataProvider(data: data as CFData),
           let cgFont = CGFont(provider) {
            return CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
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

    /// Picks the catalog face whose real TrueType advance widths match the original's most closely.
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

    /// Real width profile from the bundled TrueType binary, falling back to static table when unavailable.
    private func realWidthProfile(for family: String) -> [Float]? {
        let fileName = "\(family)-Regular"
        if let tt = FontCatalog.loadBundledTrueType(named: fileName, bundle: resourceBundle) {
            let refScalars = FontCatalog.widthRef.unicodeScalars.map(\.value)
            var widths: [Float] = []
            widths.reserveCapacity(refScalars.count)
            for cp in refScalars {
                widths.append(tt.advanceWidth1000(forScalar: cp) ?? 0)
            }
            if widths.contains(where: { $0 > 0 }) {
                return widths
            }
        }
        return FontCatalog.widthTable[family]
    }

    private func widthMatch(
        original: PDFFont,
        desc: PDFFontDescriptor,
        lower: String,
        panose: PDFPanoseClassification?
    ) -> (String, String)? {
        let refScalars = FontCatalog.widthRef.unicodeScalars.map(\.value)
        var ow = [Float](repeating: 0, count: refScalars.count)
        var has = [Bool](repeating: false, count: refScalars.count)
        var n = 0
        for i in 0..<refScalars.count {
            let w: Float
            if let tt = original.trueType {
                w = tt.advanceWidth1000(forScalar: refScalars[i]) ?? 0
            } else if let scalar = Unicode.Scalar(refScalars[i]) {
                let wVal = original.stringWidth(String(Character(scalar)))
                w = wVal
            } else {
                w = 0
            }
            if w > 0 {
                ow[i] = w
                has[i] = true
                n += 1
            }
        }
        if n < FontCatalog.widthMinShared { return nil }
        var oMean: Float = 0
        for i in 0..<refScalars.count where has[i] { oMean += ow[i] }
        oMean /= Float(n)
        if oMean <= 0 { return nil }

        var best = Float.greatestFiniteMagnitude
        var second = Float.greatestFiniteMagnitude
        var bestFam: String?
        let families = FontCatalog.widthTable.keys.sorted()
        for fam in families {
            guard let cw = realWidthProfile(for: fam) else { continue }
            var cMean: Float = 0
            for i in 0..<min(refScalars.count, cw.count) where has[i] { cMean += cw[i] }
            cMean /= Float(n)
            if cMean <= 0 { continue }
            var d: Float = 0
            for i in 0..<min(refScalars.count, cw.count) where has[i] {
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

    /// Scale for the substitute's point size so its real TrueType advance widths match the original's.
    public func widthScale(original: PDFFont?, id: String) -> Float {
        guard let original, id.hasPrefix("bundled:") else { return 1.0 }
        let file = String(id.dropFirst("bundled:".count))
        let family = file.components(separatedBy: "-").first ?? file
        let refScalars = FontCatalog.widthRef.unicodeScalars.map(\.value)
        let cand: [Float]
        let tt = FontCatalog.loadBundledTrueType(named: file, bundle: resourceBundle)
        if let tt, !refScalars.isEmpty {
            var computed = refScalars.map { tt.advanceWidth1000(forScalar: $0) ?? 0 }
            if !computed.contains(where: { $0 > 0 }), let table = FontCatalog.widthTable[family] {
                computed = table
            }
            cand = computed
        } else if let table = FontCatalog.widthTable[family] {
            cand = table
        } else {
            return 1.0
        }
        var oSum: Float = 0
        var cSum: Float = 0
        var n = 0
        for i in 0..<min(refScalars.count, cand.count) {
            let w: Float
            if let origTT = original.trueType {
                w = origTT.advanceWidth1000(forScalar: refScalars[i]) ?? 0
            } else if let scalar = Unicode.Scalar(refScalars[i]) {
                w = original.stringWidth(String(Character(scalar)))
            } else {
                w = 0
            }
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
            return .asset("Fonts/\(name).ttf")
        }
        if id.hasPrefix("system:") {
            if let url = systemFileMap[id] {
                if url.pathExtension.lowercased() == "ttc" {
                    return .fileFace(url.path)
                }
                return .fileFace(url.path)
            }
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
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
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
            return Entry(id: "custom:\(name)", displayName: prettyName(name), source: .custom, embedSubset: ttc) { resName, _ in
                let data = try? Data(contentsOf: url)
                let tt = data.flatMap { TrueTypeFont(data: $0) }
                return PDFFontCatalog.makePDFFont(
                    baseName: tt?.postScriptName ?? base,
                    resourceName: resName,
                    trueType: tt
                )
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

    /// Scans iOS system font folders to provide real file paths for system fonts.
    private static func buildSystemFontFileMap() -> [String: URL] {
        let dirs = [
            "/System/Library/Fonts",
            "/System/Library/Fonts/Supplemental",
            "/System/Library/Fonts/Core",
            "/System/Library/Fonts/CoreSupplemental",
        ]
        var index: [String: URL] = [:]
        let fm = FileManager.default
        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for file in files.sorted() {
                let lower = file.lowercased()
                guard lower.hasSuffix(".ttf") || lower.hasSuffix(".otf") || lower.hasSuffix(".ttc") else { continue }
                let stem = (file as NSString).deletingPathExtension.lowercased()
                let compact = stem.replacingOccurrences(of: " ", with: "")
                if index[compact] == nil {
                    index[compact] = URL(fileURLWithPath: dir).appendingPathComponent(file)
                }
            }
        }

        let preferredNames: [String: [String]] = [
            "system:Helvetica": ["helvetica", "helvetica.ttf", "helvetica.ttc"],
            "system:Helvetica-Bold": ["helvetica bold", "helvetica-bold", "helvetica"],
            "system:Helvetica-Oblique": ["helvetica oblique", "helvetica-oblique", "helvetica"],
            "system:Helvetica-BoldOblique": ["helvetica bold oblique", "helvetica-boldoblique", "helvetica"],
            "system:TimesNewRoman": ["times new roman", "timesnewroman"],
            "system:TimesNewRoman-Bold": ["times new roman bold", "timesnewromanbold"],
            "system:TimesNewRoman-Italic": ["times new roman italic", "timesnewromanitalic"],
            "system:TimesNewRoman-BoldItalic": ["times new roman bold italic", "timesnewromanbolditalic"],
            "system:Courier": ["courier", "couriernew"],
            "system:Courier-Bold": ["courier bold", "couriernewbold"],
            "system:Courier-Oblique": ["courier oblique", "couriernewitalic"],
            "system:Courier-BoldOblique": ["courier bold oblique", "couriernewbolditalic"],
            "system:Georgia": ["georgia"],
            "system:Arial": ["arial", "arialmt"],
        ]

        var map: [String: URL] = [:]
        for (sid, keys) in preferredNames {
            for key in keys {
                let compactKey = key.replacingOccurrences(of: " ", with: "")
                if let url = index[compactKey] {
                    map[sid] = url
                    break
                }
            }
        }
        return map
    }

    public static func loadBundledData(named name: String, bundle: Bundle? = nil) -> Data? {
        let clean = name.hasSuffix(".ttf") ? String(name.dropLast(4)) : name
        let file = clean + ".ttf"
        if let bundle {
            for sub in ["Fonts", "Resources/Fonts", nil] as [String?] {
                if let url = bundle.url(forResource: clean, withExtension: "ttf", subdirectory: sub),
                   let data = try? Data(contentsOf: url) {
                    return data
                }
            }
            if let resURL = bundle.resourceURL {
                for rel in ["Fonts/\(file)", "Resources/Fonts/\(file)", file] {
                    let candidate = resURL.appendingPathComponent(rel)
                    if let data = try? Data(contentsOf: candidate) {
                        return data
                    }
                }
            }
        }
        if let url = FontResourceLocator.locateBundledURL(named: clean),
           let data = try? Data(contentsOf: url) {
            return data
        }
        return nil
    }

    public static func loadBundledTrueType(named name: String, bundle: Bundle? = nil) -> TrueTypeFont? {
        let clean = name.hasSuffix(".ttf") ? String(name.dropLast(4)) : name
        if let data = loadBundledData(named: clean, bundle: bundle) {
            return TrueTypeFont(data: data)
        }
        return FontResourceLocator.loadBundledTrueType(named: clean)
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
    /// Builds a `PDFFont`, loading real TrueType metrics/embeddable bytes from the bundled fonts
    /// when `baseName` matches a bundled `.ttf` and `trueType` is not explicitly provided.
    public static func makePDFFont(
        baseName: String,
        resourceName: String?,
        trueType: TrueTypeFont? = nil
    ) -> PDFFont {
        let resolvedTT = trueType ?? FontCatalog.loadBundledTrueType(named: baseName)
        return PDFFont(
            baseFontName: baseName,
            isTwoByte: false,
            resourceName: resourceName,
            trueType: resolvedTT
        )
    }

    /// Loads a bundled `.ttf` font by logical path (e.g. `"Fonts/LiberationSans-Regular.ttf"`,
    /// `"fonts/LiberationSans-Regular.ttf"`, or `"LiberationSans-Regular"`).
    public static func loadBundledTrueType(named nameOrPath: String) -> TrueTypeFont? {
        let stem = ((nameOrPath as NSString).lastPathComponent as NSString).deletingPathExtension
        if stem.isEmpty { return nil }
        return FontCatalog.loadBundledTrueType(named: stem)
    }

    /// Returns a copy of `font` bound to a specific PDF resource name while preserving
    /// all TrueType data, metrics, descriptor, and CMap mappings.
    public static func rebind(font: PDFFont, resourceName: String) -> PDFFont? {
        if font.resourceName == resourceName { return font }
        return PDFFont(
            baseFontName: font.baseFontName,
            isTwoByte: font.isTwoByte,
            fontDescriptor: font.fontDescriptor,
            widths: font.widths,
            defaultWidth: font.defaultWidth,
            resourceName: resourceName,
            trueType: font.trueType,
            embeddedFontData: font.embeddedFontData,
            postScriptName: font.postScriptName,
            unicodeMap: font.unicodeMap
        )
    }
}
