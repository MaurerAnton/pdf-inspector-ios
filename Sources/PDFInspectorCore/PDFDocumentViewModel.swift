// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation
import SwiftUI
import UIKit
import PDFKit
import CoreText
import Combine

public struct EditTarget: Equatable {
    public let node: DrawNode
    public let caps: EditCaps
    public let x: Float
    public let y: Float
    public let w: Float
    public let h: Float
    public let fillArgb: UInt32?
    public let strokeArgb: UInt32?
    public let text: String?
    public let colorSpace: String?
    public let fontOptions: [FontOption]
    public let originalFont: PDFFont?
    public let originalFontExplain: FontMatchExplain?

    public init(
        node: DrawNode,
        caps: EditCaps,
        x: Float,
        y: Float,
        w: Float,
        h: Float,
        fillArgb: UInt32?,
        strokeArgb: UInt32?,
        text: String?,
        colorSpace: String?,
        fontOptions: [FontOption] = [],
        originalFont: PDFFont? = nil,
        originalFontExplain: FontMatchExplain? = nil
    ) {
        self.node = node
        self.caps = caps
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.fillArgb = fillArgb
        self.strokeArgb = strokeArgb
        self.text = text
        self.colorSpace = colorSpace
        self.fontOptions = fontOptions
        self.originalFont = originalFont
        self.originalFontExplain = originalFontExplain
    }

    public static func == (lhs: EditTarget, rhs: EditTarget) -> Bool {
        lhs.node == rhs.node && lhs.caps == rhs.caps && lhs.x == rhs.x && lhs.y == rhs.y &&
        lhs.w == rhs.w && lhs.h == rhs.h && lhs.fillArgb == rhs.fillArgb &&
        lhs.strokeArgb == rhs.strokeArgb && lhs.text == rhs.text && lhs.colorSpace == rhs.colorSpace
    }
}

public struct PDFUiState: Equatable {
    public var loading: Bool = false
    public var busy: String? = nil
    public var hasDocument: Bool = false
    public var pageImage: UIImage? = nil
    public var pageIndex: Int = 0
    public var pageCount: Int = 0
    public var elementCount: Int = 0
    public var fileName: String = ""
    public var page: ParsedPage? = nil
    public var pageTransform: PageTransform? = nil
    public var selectedId: Int? = nil
    public var editingId: Int? = nil
    public var swatchColors: [Int: UInt32] = [:]
    public var revealTick: Int = 0
    public var expanded: Set<Int> = []
    public var showRaw: Bool = false
    public var dirty: Bool = false
    public var canUndo: Bool = false
    public var canRedo: Bool = false
    public var documentToken: Int = 0
    public var fontCatalogTick: Int = 0
    public var error: String? = nil
    public var statusMessage: String? = nil

    public init() {}

    public static func == (lhs: PDFUiState, rhs: PDFUiState) -> Bool {
        lhs.loading == rhs.loading &&
        lhs.busy == rhs.busy &&
        lhs.hasDocument == rhs.hasDocument &&
        lhs.pageIndex == rhs.pageIndex &&
        lhs.pageCount == rhs.pageCount &&
        lhs.elementCount == rhs.elementCount &&
        lhs.fileName == rhs.fileName &&
        lhs.selectedId == rhs.selectedId &&
        lhs.editingId == rhs.editingId &&
        lhs.revealTick == rhs.revealTick &&
        lhs.expanded == rhs.expanded &&
        lhs.showRaw == rhs.showRaw &&
        lhs.dirty == rhs.dirty &&
        lhs.canUndo == rhs.canUndo &&
        lhs.canRedo == rhs.canRedo &&
        lhs.documentToken == rhs.documentToken &&
        lhs.fontCatalogTick == rhs.fontCatalogTick &&
        lhs.error == rhs.error &&
        lhs.statusMessage == rhs.statusMessage
    }
}

private struct EditSnapshot {
    let pageIndex: Int
    let content: [UInt8]
}

/// Main ViewModel managing PDF document state, content-stream parsing, element
/// selection, editing, deletion, undo/redo history, and saving copies.
@MainActor
public final class PDFDocumentViewModel: ObservableObject {
    public static let renderDPI: Float = 144.0
    private static let maxHistory = 50
    private static let maxHistoryBytes = 16 * 1024 * 1024

    @Published public var state = PDFUiState()

    public private(set) var documentSession: PDFDocumentSession?
    public private(set) var parsed: ParsedPage?
    public var fontCatalog: FontCatalog
    public var copyToClipboard: (String) -> Void = { UIPasteboard.general.string = $0 }

    private var undoStack: [EditSnapshot] = []
    private var redoStack: [EditSnapshot] = []
    private var historyBytes = 0
    private var currentFileName = "document.pdf"
    private var embeddedFonts = false
    private var originalData: Data?

    public init(fontCatalog: FontCatalog? = nil) {
        self.fontCatalog = fontCatalog ?? FontCatalog()
    }

    // MARK: - Opening & Page Navigation

    public func openData(_ data: Data, fileName: String = "document.pdf") async {
        state = PDFUiState()
        state.loading = true
        state.error = nil
        state.fileName = fileName
        currentFileName = fileName
        self.originalData = data

        do {
            try await Task.sleep(nanoseconds: 1_000)
            let session = try PDFDocumentSession(data: data)
            guard session.pageReferences.count > 0 else {
                throw NSError(domain: "PDFInspector", code: 1, userInfo: [NSLocalizedDescriptionKey: "PDF has no pages"])
            }
            self.documentSession = session
            self.embeddedFonts = false
            clearHistory()

            await renderPage(index: 0)
            state.loading = false
            state.hasDocument = true
            state.pageCount = session.pageReferences.count
            state.pageIndex = 0
            state.fileName = fileName
            state.documentToken += 1
            state.canUndo = false
            state.canRedo = false
        } catch {
            state.loading = false
            state.error = error.localizedDescription
        }
    }

    /// Loads a valid PDF from a file URL picked via document picker.
    public func openURL(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            await openData(data, fileName: url.lastPathComponent)
        } catch {
            state.loading = false
            state.error = error.localizedDescription
        }
    }

    /// Loads the built-in rich multi-page sample document for inspection and editing.
    public func openSampleDocument() async {
        let data = PDFBuilder.buildRichSamplePDF()
        await openData(data, fileName: "sample-inspected.pdf")
    }

    public func showPage(_ index: Int) async {
        guard let session = documentSession else { return }
        guard index >= 0 && index < session.pageReferences.count && index != state.pageIndex else { return }
        state.busy = "Loading page"
        await renderPage(index: index)
        state.busy = nil
        state.pageIndex = index
    }

    public func select(id: Int?, reveal: Bool = false) {
        state.selectedId = id
        if reveal {
            state.revealTick += 1
        }
    }

    public func selectedText() -> String? {
        guard let page = parsed, let node = findNode(page.root, id: state.selectedId) else { return nil }
        guard node.kind == .text else { return nil }
        return node.text
    }

    public func copySelectedText() {
        guard let text = selectedText(), !text.isEmpty else { return }
        copyToClipboard(text)
        state.statusMessage = "Copied text"
    }

    public func toggleExpand(id: Int) {
        if state.expanded.contains(id) {
            state.expanded.remove(id)
        } else {
            state.expanded.insert(id)
        }
    }

    public func toggleRaw() {
        state.showRaw.toggle()
    }

    // MARK: - Element Editing & Deletion

    public func beginEdit(id: Int) {
        state.selectedId = id
        state.editingId = id
    }

    public func cancelEdit() {
        state.editingId = nil
    }

    public func editTarget() -> EditTarget? {
        guard let page = parsed, let editingId = state.editingId,
              let node = findNode(page.root, id: editingId) else { return nil }
        let caps = ElementEditor.capabilities(tokens: page.tokens, node: node)
        let b = node.bounds
        return EditTarget(
            node: node,
            caps: caps,
            x: b?.minX ?? 0,
            y: b?.minY ?? 0,
            w: b?.width ?? 0,
            h: b?.height ?? 0,
            fillArgb: caps.canFill ? (state.swatchColors[node.id] ?? node.colorArgb) : nil,
            strokeArgb: caps.canStroke ? node.colorArgb : nil,
            text: caps.canText ? node.text : nil,
            colorSpace: node.colorSpace,
            fontOptions: caps.canText ? fontCatalog.options() : [],
            originalFont: caps.canText ? node.font : nil,
            originalFontExplain: caps.canText ? fontCatalog.explainMatch(original: node.font) : nil
        )
    }

    public func deleteSelected() async {
        guard let session = documentSession,
              let page = parsed,
              let node = findNode(page.root, id: state.selectedId) else { return }
        let pageIndex = state.pageIndex
        state.busy = "Deleting"
        recordUndo(session: session, pageIndex: pageIndex)
        ElementEditor.deleteRange(
            document: session,
            pageIndex: pageIndex,
            tokens: page.tokens,
            start: node.startIndex,
            end: node.endIndex
        )
        await renderPage(index: pageIndex)
        state.busy = nil
        state.dirty = true
        state.canUndo = !undoStack.isEmpty
        state.canRedo = false
        state.selectedId = nil
    }

    public func applyEdit(_ request: EditRequest) async {
        guard let page = parsed, let editingId = state.editingId,
              let node = findNode(page.root, id: editingId) else { return }
        await applyEditInternal(node: node, request: request)
    }

    public func applyInlineText(id: Int, newText: String) async {
        guard let page = parsed, let node = findNode(page.root, id: id) else { return }
        guard node.kind == .text else { return }
        if newText == (node.text ?? "") { return }
        await applyEditInternal(
            node: node,
            request: EditRequest(newText: newText, fontEntryId: AUTO_FONT_ID)
        )
    }

    public func inlineFontFace(id: Int) -> FaceSource? {
        guard let page = parsed, let node = findNode(page.root, id: id) else { return nil }
        return fontCatalog.autoMatchFace(original: node.font)
    }

    public func inlineCoreTextFont(id: Int, size: CGFloat) -> CTFont? {
        guard let face = inlineFontFace(id: id) else { return nil }
        return fontCatalog.loadCoreTextFont(face: face, size: size)
    }

    public func fontDecisionFor(id: Int) -> FontMatchExplain? {
        guard let page = parsed, let node = findNode(page.root, id: id) else { return nil }
        guard node.kind == .text else { return nil }
        return fontCatalog.explainMatch(original: node.font)
    }

    public func inlineFontScale(id: Int) -> Float {
        guard let page = parsed, let node = findNode(page.root, id: id) else { return 1.0 }
        guard let matchId = fontCatalog.autoMatchId(original: node.font) else { return 1.0 }
        return fontCatalog.widthScale(original: node.font, id: matchId)
    }

    private func applyEditInternal(node: DrawNode, request: EditRequest) async {
        guard let session = documentSession, let page = parsed else { return }
        let pageIndex = state.pageIndex
        let before = session.snapshot(pageIndex: pageIndex) ?? []
        let sub = resolveSubstitute(node: node, request: request)
        let result = ElementEditor.editElement(
            document: session,
            pageIndex: pageIndex,
            tokens: page.tokens,
            node: node,
            request: request,
            substituteFont: sub?.font,
            subScale: sub?.scale ?? 1.0
        )

        switch result {
        case .applied:
            pushUndo(pageIndex: pageIndex, content: before)
            if sub != nil { embeddedFonts = true }
            state.editingId = nil
            state.busy = "Applying edits"
            await renderPage(index: pageIndex)
            state.busy = nil
            state.dirty = true
            state.canUndo = !undoStack.isEmpty
            state.canRedo = false
        case .textEncodeFailed(let chars):
            if let chars, !chars.isEmpty {
                state.statusMessage = "This font lacks: \(chars)"
            } else {
                state.statusMessage = "This font cannot encode that text"
            }
        case .degenerate:
            state.statusMessage = "Cannot transform this element"
        case .noChange:
            state.editingId = nil
        }
    }

    private struct Substitute {
        let font: PDFFont
        let scale: Float
    }

    private func resolveSubstitute(node: DrawNode, request: EditRequest) -> Substitute? {
        let id: String?
        if request.fontEntryId == AUTO_FONT_ID {
            id = fontCatalog.autoMatchId(original: node.font)
        } else if let explicit = request.fontEntryId {
            id = explicit
        } else if request.newText != nil {
            id = fontCatalog.confidentMatchId(original: node.font)
        } else {
            id = nil
        }
        guard let realId = id, let font = fontCatalog.resolve(realId) else { return nil }
        return Substitute(font: font, scale: fontCatalog.widthScale(original: node.font, id: realId))
    }

    public func importFont(from url: URL) {
        if fontCatalog.importFont(from: url) {
            state.fontCatalogTick += 1
            state.statusMessage = "Font added"
        } else {
            state.statusMessage = "Could not import that font"
        }
    }

    // MARK: - Undo / Redo

    public func undo() async {
        guard let session = documentSession, !undoStack.isEmpty else { return }
        state.busy = "Working"
        let entry = undoStack.removeLast()
        historyBytes -= entry.content.count
        let current = session.snapshot(pageIndex: entry.pageIndex) ?? []
        redoStack.append(EditSnapshot(pageIndex: entry.pageIndex, content: current))
        historyBytes += current.count
        ElementEditor.restore(document: session, pageIndex: entry.pageIndex, content: entry.content)
        await renderPage(index: entry.pageIndex)
        state.busy = nil
        state.pageIndex = entry.pageIndex
        state.dirty = true
        state.canUndo = !undoStack.isEmpty
        state.canRedo = !redoStack.isEmpty
    }

    public func redo() async {
        guard let session = documentSession, !redoStack.isEmpty else { return }
        state.busy = "Working"
        let entry = redoStack.removeLast()
        historyBytes -= entry.content.count
        let current = session.snapshot(pageIndex: entry.pageIndex) ?? []
        undoStack.append(EditSnapshot(pageIndex: entry.pageIndex, content: current))
        historyBytes += current.count
        ElementEditor.restore(document: session, pageIndex: entry.pageIndex, content: entry.content)
        await renderPage(index: entry.pageIndex)
        state.busy = nil
        state.pageIndex = entry.pageIndex
        state.dirty = true
        state.canUndo = !undoStack.isEmpty
        state.canRedo = !redoStack.isEmpty
    }

    private func recordUndo(session: PDFDocumentSession, pageIndex: Int) {
        let snapshot = session.snapshot(pageIndex: pageIndex) ?? []
        pushUndo(pageIndex: pageIndex, content: snapshot)
    }

    private func pushUndo(pageIndex: Int, content: [UInt8]) {
        undoStack.append(EditSnapshot(pageIndex: pageIndex, content: content))
        historyBytes += content.count
        for r in redoStack { historyBytes -= r.content.count }
        redoStack.removeAll()
        while undoStack.count > PDFDocumentViewModel.maxHistory || historyBytes > PDFDocumentViewModel.maxHistoryBytes {
            if undoStack.count <= 1 { break }
            let removed = undoStack.removeFirst()
            historyBytes -= removed.content.count
        }
    }

    private func clearHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
        historyBytes = 0
    }

    // MARK: - Saving & Closing

    public func serializedPDFData() -> Data? {
        guard let session = documentSession else { return nil }
        return embeddedFonts ? session.saveFull() : session.saveIncremental()
    }

    public func saveCopyData() -> Data? {
        guard let data = serializedPDFData() else { return nil }
        state.dirty = false
        state.statusMessage = "Saved a copy"
        return data
    }

    public func saveCopy(to url: URL) throws {
        guard let data = serializedPDFData() else {
            throw NSError(domain: "PDFInspector", code: 2, userInfo: [NSLocalizedDescriptionKey: "No document open"])
        }
        try data.write(to: url, options: .atomic)
        state.dirty = false
        state.statusMessage = "Saved a copy"
    }

    public func closeDocument() {
        documentSession = nil
        parsed = nil
        clearHistory()
        originalData = nil
        embeddedFonts = false
        state = PDFUiState()
    }

    // MARK: - Rendering & Color Sampling

    private func renderPage(index: Int) async {
        guard let session = documentSession, let pageModel = session.pageModel(at: index) else { return }
        let bytes: Data
        if embeddedFonts {
            bytes = session.saveFull()
        } else {
            bytes = session.saveIncremental()
        }

        let transform = PageTransform(
            cropBox: pageModel.cropBox,
            rotation: pageModel.rotation,
            scale: PDFDocumentViewModel.renderDPI / 72.0
        )
        let parsedPage = ContentStreamEngine.parse(page: pageModel, parser: session.parser)

        var cgImage = PDFRenderingEngine.renderPage(pdfData: bytes, pageIndex: index, dpi: PDFDocumentViewModel.renderDPI)
        if cgImage == nil {
            // Re-compute raw content stream text left in bytes if cross-ref needed fallback
            cgImage = renderFallbackParsedPage(parsedPage: parsedPage, transform: transform)
        }

        let uiImage = cgImage.map { UIImage(cgImage: $0) }
        let colors = cgImage.map { PDFRenderingEngine.sampleLeafColors(image: $0, leaves: parsedPage.leaves, transform: transform) } ?? [:]

        self.parsed = parsedPage
        state.pageImage = uiImage
        state.elementCount = parsedPage.leaves.count
        state.page = parsedPage
        state.pageTransform = transform
        state.swatchColors = colors
        state.selectedId = nil
        state.expanded = collectAllGroupIds(parsedPage.root)
    }

    private func renderFallbackParsedPage(parsedPage: ParsedPage, transform: PageTransform) -> CGImage? {
        let size = transform.pixelSize
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: size.width,
            height: size.height,
            bitsPerComponent: 8,
            bytesPerRow: size.width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
        for leaf in parsedPage.leaves {
            guard let b = leaf.bounds else { continue }
            let r = transform.toRect(b)
            if let argb = leaf.colorArgb {
                let a = Double((argb >> 24) & 0xFF) / 255.0
                let red = Double((argb >> 16) & 0xFF) / 255.0
                let green = Double((argb >> 8) & 0xFF) / 255.0
                let blue = Double(argb & 0xFF) / 255.0
                ctx.setFillColor(red: red, green: green, blue: blue, alpha: a)
                let rect = CGRect(x: CGFloat(r.left), y: CGFloat(size.height) - CGFloat(r.bottom), width: CGFloat(r.width), height: CGFloat(r.height))
                ctx.fill(rect)
            }
        }
        return ctx.makeImage()
    }

    /// Crisp re-render of the visible window at high zoom (rotation 0 only).
    public nonisolated static func renderRegionFromData(
        _ data: Data,
        pageIndex: Int,
        left: Float,
        top: Float,
        right: Float,
        bottom: Float,
        outWidth: Int,
        outHeight: Int
    ) -> UIImage? {
        guard let cg = PDFRenderingEngine.renderRegion(
            pdfData: data,
            pageIndex: pageIndex,
            left: left,
            top: top,
            right: right,
            bottom: bottom,
            outWidth: outWidth,
            outHeight: outHeight
        ) else { return nil }
        return UIImage(cgImage: cg)
    }

    public func renderRegionImage(
        pageIndex: Int,
        left: Float,
        top: Float,
        right: Float,
        bottom: Float,
        outWidth: Int,
        outHeight: Int
    ) -> UIImage? {
        guard let session = documentSession else { return nil }
        let data = embeddedFonts ? session.saveFull() : session.saveIncremental()
        return PDFDocumentViewModel.renderRegionFromData(
            data,
            pageIndex: pageIndex,
            left: left,
            top: top,
            right: right,
            bottom: bottom,
            outWidth: outWidth,
            outHeight: outHeight
        )
    }
}
