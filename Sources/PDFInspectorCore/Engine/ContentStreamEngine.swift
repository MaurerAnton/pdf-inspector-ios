// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation

/// Page resource directory extracted from a PDF page's `/Resources` dictionary.
public struct PageResources: Equatable, Sendable {
    public enum XObjectInfo: Equatable, Sendable {
        case image(name: String, width: Int, height: Int)
        case form(name: String, bbox: Bounds?)
    }

    public var fonts: [String: PDFFont]
    public var colorSpaces: [String: any PDFColorSpaceProtocol]
    public var colorSpaceLabels: [String: String]
    public var xObjects: [String: XObjectInfo]

    public init(
        fonts: [String: PDFFont] = [:],
        colorSpaces: [String: any PDFColorSpaceProtocol] = [:],
        colorSpaceLabels: [String: String] = [:],
        xObjects: [String: XObjectInfo] = [:]
    ) {
        self.fonts = fonts
        self.colorSpaces = colorSpaces
        self.colorSpaceLabels = colorSpaceLabels
        self.xObjects = xObjects
    }

    public static func == (lhs: PageResources, rhs: PageResources) -> Bool {
        lhs.fonts == rhs.fonts &&
        lhs.colorSpaceLabels == rhs.colorSpaceLabels &&
        lhs.xObjects == rhs.xObjects &&
        lhs.colorSpaces.count == rhs.colorSpaces.count
    }

    public static func from(page: PDFPageModel, parser: PDFParser?) -> PageResources {
        var resources = PageResources()
        guard let parser else { return resources }
        let resDict = page.resources

        // Fonts
        if let fontDict = parser.resolveDictionary(resDict["Font"] ?? .null) {
            for (name, obj) in fontDict.entries {
                let fDict = parser.resolveDictionary(obj) ?? PDFDictionary()
                let baseFont = parser.resolve(fDict["BaseFont"] ?? .null).nameValue
                    ?? parser.resolve(fDict["Name"] ?? .null).nameValue
                    ?? name
                let isType0 = parser.resolve(fDict["Subtype"] ?? .null).nameValue == "Type0"
                var descDict = parser.resolveDictionary(fDict["FontDescriptor"] ?? .null)
                var descendantDict: PDFDictionary?
                if let arr = parser.resolve(fDict["DescendantFonts"] ?? .null).arrayValue, let first = arr.first {
                    descendantDict = parser.resolveDictionary(first)
                    if descDict == nil {
                        descDict = parser.resolveDictionary(descendantDict?["FontDescriptor"] ?? .null)
                    }
                }
                let descriptor = buildDescriptor(
                    baseFont: baseFont,
                    dict: descDict,
                    parser: parser
                )
                var widths: [UInt16: Float] = [:]
                var defaultWidth: Float = 500
                if isType0 {
                    defaultWidth = parser.resolve(descendantDict?["DW"] ?? .null).floatValue ?? 1000
                    if let wArr = parser.resolve(descendantDict?["W"] ?? .null).arrayValue {
                        parseCIDWidths(wArr, parser: parser, into: &widths)
                    }
                }
                if let firstChar = parser.resolve(fDict["FirstChar"] ?? .null).intValue,
                   let widthArr = parser.resolve(fDict["Widths"] ?? .null).arrayValue {
                    for (idx, w) in widthArr.enumerated() {
                        if let fv = parser.resolve(w).floatValue {
                            let code = firstChar + idx
                            if code >= 0 && code <= 0xFFFF {
                                widths[UInt16(code)] = fv
                            }
                        }
                    }
                }
                var unicodeMap: [UInt16: String] = [:]
                if let tuObj = fDict["ToUnicode"] {
                    let resolvedTU = parser.resolve(tuObj)
                    if case .stream(let tuDict, let raw) = resolvedTU {
                        let cmapBytes = parser.decodeStreamData(tuDict, rawData: raw)
                        unicodeMap = CMapCodec.parse(cmapBytes)
                    }
                }
                resources.fonts[name] = PDFFont(
                    baseFontName: baseFont,
                    isTwoByte: isType0,
                    fontDescriptor: descriptor,
                    widths: widths,
                    defaultWidth: defaultWidth,
                    resourceName: name,
                    unicodeMap: unicodeMap
                )
            }
        }

        // ColorSpaces
        if let csDict = parser.resolveDictionary(resDict["ColorSpace"] ?? .null) {
            for (name, obj) in csDict.entries {
                let (resolvedCS, csName, label) = resolveColorSpaceObject(obj, parser: parser)
                resources.colorSpaces[name] = resolvedCS
                resources.colorSpaceLabels[name] = label ?? csName ?? name
            }
        }

        // XObjects
        if let xoDict = parser.resolveDictionary(resDict["XObject"] ?? .null) {
            for (name, obj) in xoDict.entries {
                let resolved = parser.resolve(obj)
                guard case .stream(let dict, _) = resolved else { continue }
                let subtype = parser.resolve(dict["Subtype"] ?? .null).nameValue
                if subtype == "Image" {
                    let w = parser.resolve(dict["Width"] ?? .null).intValue ?? 0
                    let h = parser.resolve(dict["Height"] ?? .null).intValue ?? 0
                    resources.xObjects[name] = .image(name: name, width: w, height: h)
                } else if subtype == "Form" {
                    var bbox: Bounds?
                    if let arr = parser.resolve(dict["BBox"] ?? .null).arrayValue, arr.count >= 4,
                       let x0 = arr[0].floatValue, let y0 = arr[1].floatValue,
                       let x1 = arr[2].floatValue, let y1 = arr[3].floatValue {
                        bbox = Bounds(minX: min(x0, x1), minY: min(y0, y1), maxX: max(x0, x1), maxY: max(y0, y1))
                    }
                    resources.xObjects[name] = .form(name: name, bbox: bbox)
                }
            }
        }
        return resources
    }

    /// Parses a CIDFont `/W` width array in both forms:
    /// `c [w1 w2 ...]` and `cFirst cLast w`.
    private static func parseCIDWidths(_ arr: [PDFObject], parser: PDFParser, into widths: inout [UInt16: Float]) {
        var i = 0
        while i < arr.count {
            guard let first = parser.resolve(arr[i]).intValue else {
                i += 1
                continue
            }
            if i + 1 < arr.count {
                let nextObj = parser.resolve(arr[i + 1])
                if case .array(let list) = nextObj {
                    for (offset, item) in list.enumerated() {
                        if let w = parser.resolve(item).floatValue {
                            let code = first + offset
                            if code >= 0 && code <= 0xFFFF {
                                widths[UInt16(code)] = w
                            }
                        }
                    }
                    i += 2
                    continue
                } else if let last = nextObj.intValue, i + 2 < arr.count,
                          let w = parser.resolve(arr[i + 2]).floatValue, last >= first {
                    let end = min(last, first + 65535)
                    for code in first...end {
                        if code >= 0 && code <= 0xFFFF {
                            widths[UInt16(code)] = w
                        }
                    }
                    i += 3
                    continue
                }
            }
            i += 1
        }
    }

    private static func buildDescriptor(baseFont: String, dict: PDFDictionary?, parser: PDFParser) -> PDFFontDescriptor {
        guard let dict else { return PDFFont.standardDescriptor(for: baseFont) }
        let fontName = parser.resolve(dict["FontName"] ?? .null).nameValue ?? baseFont
        let flags = parser.resolve(dict["Flags"] ?? .null).intValue ?? 0
        let isFixedPitch = (flags & (1 << 0)) != 0
        let isSerif = (flags & (1 << 1)) != 0
        let isForceBold = (flags & (1 << 18)) != 0
        let isItalic = (flags & (1 << 6)) != 0
        let italicAngle = parser.resolve(dict["ItalicAngle"] ?? .null).floatValue ?? 0
        let fontWeight = parser.resolve(dict["FontWeight"] ?? .null).floatValue ?? (isForceBold ? 700 : 400)
        var panose: PDFPanoseClassification?
        if let panoseObj = parser.resolve(dict["Panose"] ?? .null).stringBytes, panoseObj.count >= 10 {
            let fk: Int = Int(panoseObj[0])
            let ss: Int = Int(panoseObj[1])
            let wt: Int = Int(panoseObj[2])
            let pr: Int = Int(panoseObj[3])
            let ct: Int = Int(panoseObj[4])
            let sv: Int = Int(panoseObj[5])
            let asv: Int = Int(panoseObj[6])
            let lf: Int = Int(panoseObj[7])
            let ml: Int = Int(panoseObj[8])
            let xh: Int = Int(panoseObj[9])
            panose = PDFPanoseClassification(
                familyKind: fk,
                serifStyle: ss,
                weight: wt,
                proportion: pr,
                contrast: ct,
                strokeVariation: sv,
                armStyle: asv,
                letterForm: lf,
                midline: ml,
                xHeight: xh
            )
        }
        return PDFFontDescriptor(
            fontName: fontName,
            isForceBold: isForceBold,
            fontWeight: fontWeight,
            isItalic: isItalic || italicAngle != 0,
            italicAngle: italicAngle,
            isFixedPitch: isFixedPitch,
            isSerif: isSerif,
            panose: panose
        )
    }

    private static func resolveColorSpaceObject(
        _ obj: PDFObject,
        parser: PDFParser?
    ) -> (any PDFColorSpaceProtocol, String?, String?) {
        if case .name(let n) = obj {
            return (colorSpaceByName(n), n, describeName(n))
        }
        let resolved = parser?.resolve(obj) ?? obj
        if case .name(let n) = resolved {
            return (colorSpaceByName(n), n, describeName(n))
        }
        if case .array(let arr) = resolved, let family = arr.first?.nameValue {
            switch family {
            case "Separation":
                let colorant = arr.count > 1 ? (arr[1].nameValue ?? "Spot") : "Spot"
                let alt: any PDFColorSpaceProtocol = arr.count > 2
                    ? resolveColorSpaceObject(arr[2], parser: parser).0
                    : DeviceRGBColorSpace()
                return (SeparationColorSpace(colorantName: colorant, alternate: alt), nil, "Separation (\(colorant))")
            case "ICCBased":
                var nComps = 3
                let profileName: String? = nil
                var alt: (any PDFColorSpaceProtocol)?
                if arr.count > 1, let stream = parser?.resolve(arr[1]), case .stream(let d, _) = stream {
                    nComps = parser?.resolve(d["N"] ?? .null).intValue ?? 3
                    if case .name(let profile) = parser?.resolve(d["Alternate"] ?? .null) ?? .null {
                        alt = colorSpaceByName(profile)
                    }
                }
                return (ICCBasedColorSpace(numberOfComponents: nComps, alternate: alt, profileName: profileName), nil, "ICCBased")
            case "Indexed":
                var base: any PDFColorSpaceProtocol = DeviceRGBColorSpace()
                var hival = 255
                var lookup: [UInt8] = []
                if arr.count > 1 { base = resolveColorSpaceObject(arr[1], parser: parser).0 }
                if arr.count > 2, let h = arr[2].intValue { hival = h }
                if arr.count > 3 {
                    let lookupObj = parser?.resolve(arr[3]) ?? arr[3]
                    if case .string(let bytes) = lookupObj {
                        lookup = bytes
                    } else if case .stream(let d, let raw) = lookupObj {
                        lookup = parser?.decodeStreamData(d, rawData: raw) ?? raw
                    }
                }
                return (IndexedColorSpace(base: base, hival: hival, lookup: lookup), nil, "Indexed")
            case "CalRGB":
                return (CalRGBColorSpace(), nil, "CalRGB")
            case "CalGray":
                return (CalGrayColorSpace(), nil, "CalGray")
            default:
                return (colorSpaceByName(family), nil, family)
            }
        }
        return (DeviceRGBColorSpace(), nil, nil)
    }

    private static func colorSpaceByName(_ name: String) -> any PDFColorSpaceProtocol {
        switch name {
        case "DeviceGray", "G": return DeviceGrayColorSpace()
        case "DeviceCMYK", "CMYK": return DeviceCMYKColorSpace()
        case "DeviceRGB", "RGB": return DeviceRGBColorSpace()
        case "Pattern": return PatternColorSpace()
        default: return DeviceRGBColorSpace()
        }
    }

    private static func describeName(_ name: String) -> String {
        switch name {
        case "DeviceRGB": return "RGB"
        case "DeviceGray": return "Gray"
        case "DeviceCMYK": return "CMYK"
        case "Pattern": return "Pattern"
        default: return name
        }
    }
}

public enum ContentStreamEngine {

    /// Tokenizes a PDF content stream byte buffer into PDF operands and operators.
    public static func tokenize(_ bytes: [UInt8]) -> [PDFObject] {
        var tokens: [PDFObject] = []
        let scanner = PDFScanner(bytes: bytes)
        while !scanner.isAtEnd {
            guard let obj = scanner.readObject(allowStream: false, parser: nil, contentStreamMode: true) else {
                break
            }
            tokens.append(obj)
        }
        return tokens
    }

    public static func tokenize(_ content: String) -> [PDFObject] {
        tokenize(Array(content.utf8))
    }

    public static func parse(page: PDFPageModel, parser: PDFParser? = nil) -> ParsedPage {
        let tokens = tokenize(page.contentBytes)
        let resources = PageResources.from(page: page, parser: parser)
        return parse(tokens: tokens, resources: resources)
    }

    public static func parse(content: String, resources: PageResources = PageResources()) -> ParsedPage {
        let tokens = tokenize(content)
        return parse(tokens: tokens, resources: resources)
    }

    public static func parse(contentBytes: [UInt8], resources: PageResources = PageResources()) -> ParsedPage {
        let tokens = tokenize(contentBytes)
        return parse(tokens: tokens, resources: resources)
    }

    public static func parse(tokens: [PDFObject], resources: PageResources = PageResources()) -> ParsedPage {
        return Builder(tokens: tokens, resources: resources).build()
    }

    private final class Builder {
        let tokens: [PDFObject]
        let resources: PageResources

        private var nextId = 1
        private var rootChildren: [DrawNode] = []
        private var leaves: [DrawNode] = []

        private struct GroupFrame {
            let openIndex: Int
            var children: [DrawNode]
        }

        private var groupStack: [GroupFrame] = []
        private var ctmStack: [Affine] = [.identity]

        private var operands: [PDFObject] = []
        private var runStart = -1

        private var pathBounds: Bounds?
        private var pathStart = -1

        private var inText = false
        private var textStart = -1
        private var textBounds = Bounds.empty()
        private var textMatrix: Affine = .identity
        private var textLineMatrix: Affine = .identity
        private var fontSize: Float = 0
        private var fontName = ""
        private var currentFont: PDFFont?
        private var leading: Float = 0
        private var textPreview = ""
        private var textFull = ""
        private var textRuns: [DrawNode] = []
        private var runBounds = Bounds.empty()
        private var runText = ""

        private var fillColor: UInt32?
        private var strokeColor: UInt32?
        private var fillModel: String?
        private var strokeModel: String?
        private var fillCs: (any PDFColorSpaceProtocol)?
        private var strokeCs: (any PDFColorSpaceProtocol)?
        private var fillCsLabel: String?
        private var strokeCsLabel: String?

        init(tokens: [PDFObject], resources: PageResources) {
            self.tokens = tokens
            self.resources = resources
        }

        func build() -> ParsedPage {
            for i in 0..<tokens.count {
                let tok = tokens[i]
                if let op = tok.opName {
                    let start = operands.isEmpty ? i : runStart
                    handle(op: op, opIndex: i, opStart: start)
                    operands.removeAll(keepingCapacity: true)
                    runStart = -1
                } else {
                    if operands.isEmpty { runStart = i }
                    operands.append(tok)
                }
            }
            let lastIdx = max(0, tokens.count - 1)
            while !groupStack.isEmpty {
                closeGroup(closeIndex: lastIdx)
            }

            let rootBounds = Bounds.empty()
            for c in rootChildren {
                if let b = c.bounds { rootBounds.includeBounds(b) }
            }
            let root = DrawNode(
                id: 0,
                kind: .group,
                label: "Page",
                detail: "\(rootChildren.count) top-level items",
                startIndex: 0,
                endIndex: lastIdx,
                bounds: rootBounds.isValid ? rootBounds : nil,
                colorArgb: nil,
                raw: "",
                children: rootChildren
            )
            return ParsedPage(tokens: tokens, root: root, leaves: leaves)
        }

        private func currentCTM() -> Affine {
            ctmStack.last ?? .identity
        }

        private func appendRoot(_ node: DrawNode) {
            rootChildren.append(node)
        }

        private func appendChild(_ node: DrawNode) {
            if groupStack.isEmpty {
                rootChildren.append(node)
            } else {
                groupStack[groupStack.count - 1].children.append(node)
            }
        }

        private func handle(op: String, opIndex: Int, opStart: Int) {
            switch op {
            case "q":
                groupStack.append(GroupFrame(openIndex: opIndex, children: []))
                ctmStack.append(currentCTM())
            case "Q":
                closeGroup(closeIndex: opIndex)
            case "cm":
                if operands.count >= 6 {
                    let old = ctmStack.removeLast()
                    ctmStack.append(affine(0).then(old))
                }
            case "BT":
                inText = true
                textStart = opIndex
                textMatrix = .identity
                textLineMatrix = .identity
                textBounds = Bounds.empty()
                textPreview = ""
                textFull = ""
                textRuns = []
            case "ET":
                if inText { emitText(endIndex: opIndex) }
                inText = false
            case "Tf":
                if operands.count >= 2 {
                    if case .name(let n) = operands[0] {
                        fontName = n
                        currentFont = resources.fonts[n] ?? PDFFontCatalog.makePDFFont(baseName: n, resourceName: n)
                    } else {
                        currentFont = nil
                    }
                    fontSize = num(1)
                }
            case "TL":
                if !operands.isEmpty { leading = num(0) }
            case "Td":
                if operands.count >= 2 { moveTextLine(tx: num(0), ty: num(1)) }
            case "TD":
                if operands.count >= 2 {
                    leading = -num(1)
                    moveTextLine(tx: num(0), ty: num(1))
                }
            case "Tm":
                if operands.count >= 6 {
                    textLineMatrix = affine(0)
                    textMatrix = textLineMatrix
                }
            case "T*":
                moveTextLine(tx: 0, ty: -leading)
            case "Tj":
                beginRun()
                if case .string(let bytes)? = operands.last {
                    showText(bytes: bytes)
                }
                emitRun(op: op, opStart: opStart, opIndex: opIndex)
            case "TJ":
                beginRun()
                if case .array(let items)? = operands.last {
                    showArray(items)
                }
                emitRun(op: op, opStart: opStart, opIndex: opIndex)
            case "'":
                moveTextLine(tx: 0, ty: -leading)
                beginRun()
                if case .string(let bytes)? = operands.last {
                    showText(bytes: bytes)
                }
                emitRun(op: op, opStart: opStart, opIndex: opIndex)
            case "\"":
                if operands.count >= 3 {
                    moveTextLine(tx: 0, ty: -leading)
                    beginRun()
                    if case .string(let bytes) = operands[2] {
                        showText(bytes: bytes)
                    }
                    emitRun(op: op, opStart: opStart, opIndex: opIndex)
                }
            case "rg":
                fillColor = ColorSpaceMath.rgb(r: num(0), g: num(1), b: num(2))
                fillModel = "RGB"
            case "RG":
                strokeColor = ColorSpaceMath.rgb(r: num(0), g: num(1), b: num(2))
                strokeModel = "RGB"
            case "g":
                let gray = num(0)
                fillColor = ColorSpaceMath.rgb(r: gray, g: gray, b: gray)
                fillModel = "Gray"
            case "G":
                let gray = num(0)
                strokeColor = ColorSpaceMath.rgb(r: gray, g: gray, b: gray)
                strokeModel = "Gray"
            case "k":
                fillColor = ColorSpaceMath.cmyk(c: num(0), m: num(1), y: num(2), k: num(3))
                fillModel = "CMYK"
            case "K":
                strokeColor = ColorSpaceMath.cmyk(c: num(0), m: num(1), y: num(2), k: num(3))
                strokeModel = "CMYK"
            case "cs":
                if case .name(let n)? = operands.last {
                    fillCs = resolveColorSpace(n)
                    fillCsLabel = describeColorSpace(n)
                }
            case "CS":
                if case .name(let n)? = operands.last {
                    strokeCs = resolveColorSpace(n)
                    strokeCsLabel = describeColorSpace(n)
                }
            case "sc", "scn":
                if let c = resolveCsColor(fillCs) { fillColor = c }
                fillModel = fillCsLabel
            case "SC", "SCN":
                if let c = resolveCsColor(strokeCs) { strokeColor = c }
                strokeModel = strokeCsLabel
            case "m", "l":
                if operands.count >= 2 {
                    beginPath(start: opStart)
                    addPoint(num(0), num(1))
                }
            case "c":
                if operands.count >= 6 {
                    beginPath(start: opStart)
                    addPoint(num(0), num(1))
                    addPoint(num(2), num(3))
                    addPoint(num(4), num(5))
                }
            case "v", "y":
                if operands.count >= 4 {
                    beginPath(start: opStart)
                    addPoint(num(0), num(1))
                    addPoint(num(2), num(3))
                }
            case "re":
                if operands.count >= 4 {
                    beginPath(start: opStart)
                    let x = num(0), y = num(1), w = num(2), h = num(3)
                    addPoint(x, y)
                    addPoint(x + w, y)
                    addPoint(x + w, y + h)
                    addPoint(x, y + h)
                }
            case "f", "F", "f*", "S", "s", "B", "B*", "b", "b*":
                endPath(op: op, endIndex: opIndex)
            case "n":
                pathBounds = nil
                pathStart = -1
            case "Do":
                if case .name(let n)? = operands.last {
                    doXObject(name: n, start: opStart, endIndex: opIndex)
                }
            default:
                break
            }
        }

        private func closeGroup(closeIndex: Int) {
            guard let frame = groupStack.popLast() else { return }
            if ctmStack.count > 1 { ctmStack.removeLast() }
            let bounds = Bounds.empty()
            for c in frame.children {
                if let b = c.bounds { bounds.includeBounds(b) }
            }
            let node = DrawNode(
                id: nextId,
                kind: .group,
                label: "Group",
                detail: "\(frame.children.count) items",
                startIndex: frame.openIndex,
                endIndex: closeIndex,
                bounds: bounds.isValid ? bounds : nil,
                colorArgb: nil,
                raw: rawSlice(start: frame.openIndex, end: min(frame.openIndex + 1, closeIndex)),
                children: frame.children
            )
            nextId += 1
            appendChild(node)
        }

        private func moveTextLine(tx: Float, ty: Float) {
            textLineMatrix = Affine.translate(tx: tx, ty: ty).then(textLineMatrix)
            textMatrix = textLineMatrix
        }

        private func resolveColorSpace(_ name: String) -> (any PDFColorSpaceProtocol)? {
            if let existing = resources.colorSpaces[name] { return existing }
            switch name {
            case "DeviceRGB", "RGB": return DeviceRGBColorSpace()
            case "DeviceGray", "Gray", "G": return DeviceGrayColorSpace()
            case "DeviceCMYK", "CMYK": return DeviceCMYKColorSpace()
            case "Pattern": return PatternColorSpace()
            default: return nil
            }
        }

        private func describeColorSpace(_ name: String) -> String? {
            if let label = resources.colorSpaceLabels[name] { return label }
            switch name {
            case "DeviceRGB": return "RGB"
            case "DeviceGray": return "Gray"
            case "DeviceCMYK": return "CMYK"
            case "Pattern": return "Pattern"
            default: return name
            }
        }

        private func resolveCsColor(_ cs: (any PDFColorSpaceProtocol)?) -> UInt32? {
            guard let cs else { return nil }
            let comps = operands.compactMap(\.floatValue)
            guard !comps.isEmpty, comps.count == cs.numberOfComponents else { return nil }
            return ColorSpaceMath.fromColorSpace(cs, components: comps)
        }

        private func showText(bytes: [UInt8]) {
            let advance: Float
            if let font = currentFont {
                let decoded = font.decodeBytes(bytes, fontSize: fontSize)
                appendText(decoded.text)
                advance = decoded.width > 0 ? decoded.width : Float(bytes.count) * fontSize * 0.5
            } else {
                appendText(asciiFallback(bytes))
                advance = Float(bytes.count) * fontSize * 0.5
            }
            let ascent = fontSize * 0.75
            let descent = -fontSize * 0.25
            let m = textMatrix.then(currentCTM())
            includeQuad(textBounds, m: m, w: advance, ascent: ascent, descent: descent)
            includeQuad(runBounds, m: m, w: advance, ascent: ascent, descent: descent)
            textMatrix = Affine.translate(tx: advance, ty: 0).then(textMatrix)
        }

        private func includeQuad(_ bounds: Bounds, m: Affine, w: Float, ascent: Float, descent: Float) {
            bounds.include(x: m.mapX(0, descent), y: m.mapY(0, descent))
            bounds.include(x: m.mapX(w, descent), y: m.mapY(w, descent))
            bounds.include(x: m.mapX(w, ascent), y: m.mapY(w, ascent))
            bounds.include(x: m.mapX(0, ascent), y: m.mapY(0, ascent))
        }

        private func showArray(_ items: [PDFObject]) {
            for el in items {
                switch el {
                case .string(let bytes):
                    showText(bytes: bytes)
                case .integer(let v):
                    handleTJAdjustment(-Float(v))
                case .real(let v):
                    handleTJAdjustment(-v)
                default:
                    break
                }
            }
        }

        private func handleTJAdjustment(_ raw: Float) {
            let tx = raw / 1000.0 * fontSize
            if tx > 0.2 * fontSize { appendText(" ") }
            textMatrix = Affine.translate(tx: tx, ty: 0).then(textMatrix)
        }

        private func beginRun() {
            runBounds = Bounds.empty()
            runText = ""
        }

        private func emitRun(op: String, opStart: Int, opIndex: Int) {
            guard runBounds.isValid else { return }
            let preview = String(runText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            let label = preview.isEmpty ? "Text" : "Text “\(preview)”"
            let size = fontSize > 0 ? "  \(Int(fontSize))pt" : ""
            let rawDetail = "\(op)  \(fontName + size)".trimmingCharacters(in: .whitespaces)
            let node = DrawNode(
                id: nextId,
                kind: .text,
                label: label,
                detail: rawDetail,
                startIndex: opStart,
                endIndex: opIndex,
                bounds: runBounds.copy(),
                colorArgb: fillColor,
                raw: rawSlice(start: opStart, end: opIndex),
                children: [],
                text: runText,
                font: currentFont,
                fontResourceName: fontName,
                fontSize: fontSize,
                colorSpace: fillModel
            )
            nextId += 1
            textRuns.append(node)
        }

        private func emitText(endIndex: Int) {
            guard textBounds.isValid else { return }
            let preview = textPreview.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = preview.isEmpty ? "Text" : "Text “\(preview)”"
            let size = fontSize > 0 ? "  \(Int(fontSize))pt" : ""
            let node = DrawNode(
                id: nextId,
                kind: .text,
                label: label,
                detail: (fontName + size).trimmingCharacters(in: .whitespaces),
                startIndex: textStart,
                endIndex: endIndex,
                bounds: textBounds.copy(),
                colorArgb: fillColor,
                raw: rawSlice(start: textStart, end: endIndex),
                children: textRuns,
                text: textFull,
                ctm: currentCTM(),
                colorSpace: fillModel
            )
            nextId += 1
            addLeaf(node)
        }

        private func beginPath(start: Int) {
            if pathBounds == nil {
                pathBounds = Bounds.empty()
                pathStart = start
            }
        }

        private func addPoint(_ x: Float, _ y: Float) {
            let m = currentCTM()
            pathBounds?.include(x: m.mapX(x, y), y: m.mapY(x, y))
        }

        private func endPath(op: String, endIndex: Int) {
            if let b = pathBounds, b.isValid {
                let stroked = op == "S" || op == "s"
                let label: String
                if op == "S" || op == "s" {
                    label = "Path stroke"
                } else if op.hasPrefix("B") || op.hasPrefix("b") {
                    label = "Path fill+stroke"
                } else {
                    label = "Path fill"
                }
                let node = DrawNode(
                    id: nextId,
                    kind: .path,
                    label: label,
                    detail: "\(Int(b.width))×\(Int(b.height))",
                    startIndex: pathStart,
                    endIndex: endIndex,
                    bounds: b.copy(),
                    colorArgb: stroked ? strokeColor : fillColor,
                    raw: rawSlice(start: pathStart, end: endIndex),
                    children: [],
                    ctm: currentCTM(),
                    colorSpace: stroked ? strokeModel : fillModel
                )
                nextId += 1
                addLeaf(node)
            }
            pathBounds = nil
            pathStart = -1
        }

        private func doXObject(name: String, start: Int, endIndex: Int) {
            let kind = NodeKind.image
            var label = "Image"
            var detail = name
            var bounds = unitSquare()
            if let info = resources.xObjects[name] {
                switch info {
                case .image(_, let width, let height):
                    detail = "\(name)  \(width)×\(height)"
                case .form(_, let bbox):
                    label = "Form"
                    if let bbox, let fb = formBounds(bbox) {
                        bounds = fb
                    }
                }
            }
            let node = DrawNode(
                id: nextId,
                kind: kind,
                label: label,
                detail: detail,
                startIndex: start,
                endIndex: endIndex,
                bounds: bounds,
                colorArgb: nil,
                raw: rawSlice(start: start, end: endIndex),
                children: [],
                ctm: currentCTM()
            )
            nextId += 1
            addLeaf(node)
        }

        private func unitSquare() -> Bounds {
            let b = Bounds.empty()
            let m = currentCTM()
            b.include(x: m.mapX(0, 0), y: m.mapY(0, 0))
            b.include(x: m.mapX(1, 0), y: m.mapY(1, 0))
            b.include(x: m.mapX(1, 1), y: m.mapY(1, 1))
            b.include(x: m.mapX(0, 1), y: m.mapY(0, 1))
            return b
        }

        private func formBounds(_ r: Bounds) -> Bounds? {
            let m = currentCTM()
            let b = Bounds.empty()
            for x in [r.minX, r.maxX] {
                for y in [r.minY, r.maxY] {
                    b.include(x: m.mapX(x, y), y: m.mapY(x, y))
                }
            }
            return b.isValid ? b : nil
        }

        private func addLeaf(_ node: DrawNode) {
            appendChild(node)
            leaves.append(node)
        }

        private func appendText(_ text: String) {
            if text.isEmpty { return }
            runText.append(text)
            textFull.append(text)
            if textPreview.count < 40 {
                let room = 40 - textPreview.count
                if text.count > room {
                    textPreview.append(String(text.prefix(room)))
                } else {
                    textPreview.append(text)
                }
            }
        }

        private func asciiFallback(_ bytes: [UInt8]) -> String {
            var out = ""
            for b in bytes where b >= 32 && b <= 126 {
                out.append(Character(UnicodeScalar(b)))
            }
            return out
        }

        private func num(_ i: Int) -> Float {
            guard i >= 0 && i < operands.count else { return 0 }
            return operands[i].floatValue ?? 0
        }

        private func affine(_ start: Int) -> Affine {
            Affine(num(start), num(start + 1), num(start + 2), num(start + 3), num(start + 4), num(start + 5))
        }

        private func rawSlice(start: Int, end: Int) -> String {
            var out = ""
            var i = start
            while i <= end && i < tokens.count {
                if !out.isEmpty { out.append(" ") }
                out.append(tokens[i].cosString(compactASCII: true))
                if out.count > 220 {
                    out.append(" …")
                    break
                }
                i += 1
            }
            return out
        }
    }
}
