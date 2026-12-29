// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CoreText
import PDFInspectorCore

struct InspectorScreen: View {
    @ObservedObject var themeState: ThemeState
    @ObservedObject var viewModel: PDFDocumentViewModel
    let palette: InspectorPalette

    @State private var showSettings = false
    @State private var showFilePicker = false
    @State private var showShareSheet = false
    @State private var exportFileURL: URL?
    @State private var fullscreen = false
    @State private var dock: Dock = .bottom
    @State private var lastLandscape: Bool? = nil
    @State private var transparent = false
    @State private var bottomHeight: CGFloat = 290
    @State private var sideWidth: CGFloat = 330
    @State private var fitMode: FitMode = .width
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var showDebug = false
    @State private var editingRunId: Int? = nil
    @State private var inlineDraftText = ""
    @State private var fontDebug: FontMatchExplain? = nil

    private let featureURL = URL(string: "https://github.com/shardulvs/pdfinspector-android/issues/new?labels=enhancement")!
    private let bugURL = URL(string: "https://github.com/shardulvs/pdfinspector-android/issues/new?labels=bug")!
    private let sponsorURL = URL(string: "https://github.com/sponsors/shardulvs")!

    private var state: PDFUiState { viewModel.state }

    private var leafRects: [LeafRect] {
        guard let page = state.page, let transform = state.pageTransform else { return [] }
        return page.leaves.compactMap { node in
            guard let b = node.bounds else { return nil }
            return LeafRect(id: node.id, rect: transform.toRect(b))
        }
    }

    private var runBoxes: [LeafRect] {
        guard let page = state.page, let transform = state.pageTransform else { return [] }
        var out: [LeafRect] = []
        for leaf in page.leaves where leaf.kind == .text {
            for child in leaf.children where child.kind == .text {
                if let b = child.bounds, let t = child.text, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    out.append(LeafRect(id: child.id, rect: transform.toRect(b)))
                }
            }
        }
        return out
    }

    private var selectedRect: RectF? {
        guard let page = state.page, let transform = state.pageTransform,
              let node = findNode(page.root, id: state.selectedId),
              let bounds = node.bounds else { return nil }
        return transform.toRect(bounds)
    }

    private var fontDebugRows: [(String, String)] {
        guard let e = fontDebug else { return [] }
        var rows: [(String, String)] = [
            ("Font", e.original),
            ("Step", e.step + (e.confident ? "" : " (soft)")),
            ("Pick", e.match ?? "-"),
        ]
        if let d = e.detail {
            rows.append(("Width", d))
        }
        return rows
    }

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            ZStack {
                palette.background.ignoresSafeArea()

                if state.hasDocument {
                    documentWorkspace
                } else {
                    emptyOrLoadingView
                }

                if let busy = state.busy {
                    busyOverlay(message: busy)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear {
                applyLandscapeDock(isLandscape)
            }
            .onChange(of: isLandscape) { land in
                applyLandscapeDock(land)
            }
        }
        .sheet(isPresented: $showSettings) {
            ThemeSettingsSheet(
                theme: themeState,
                palette: palette,
                onDismiss: { showSettings = false }
            )
        }
        .sheet(isPresented: Binding(
            get: { state.editingId != nil },
            set: { if !$0 { viewModel.cancelEdit() } }
        )) {
            if let target = viewModel.editTarget() {
                ElementEditSheet(
                    target: target,
                    fontCatalogTick: state.fontCatalogTick,
                    palette: palette,
                    onApply: { req in
                        Task { await viewModel.applyEdit(req) }
                    },
                    onImportFont: { url in
                        viewModel.importFont(from: url)
                    },
                    onDismiss: { viewModel.cancelEdit() }
                )
            }
        }
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task { await viewModel.openURL(url) }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = exportFileURL {
                ActivityShareSheet(items: [url])
                    .accessibilityIdentifier("shareSheet.container")
            }
        }
        .onChange(of: state.documentToken) { _ in
            fitMode = .width
            editingRunId = nil
        }
        .onChange(of: state.statusMessage) { msg in
            if let msg, !msg.isEmpty {
                // Auto-clear status message cleanly.
                Task {
                    try? await Task.sleep(nanoseconds: 2_200_000_000)
                    if viewModel.state.statusMessage == msg {
                        viewModel.state.statusMessage = nil
                    }
                }
            }
        }
    }

    private func applyLandscapeDock(_ isLandscape: Bool) {
        guard lastLandscape != isLandscape else { return }
        lastLandscape = isLandscape
        dock = isLandscape ? .side : .bottom
    }

    // MARK: - Empty / Loading State

    private var emptyOrLoadingView: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 14) {
                if state.loading {
                    ProgressView()
                        .scaleEffect(1.2)
                } else {
                    if let error = state.error {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 40))
                            .foregroundColor(palette.error)
                        Text("Error: \(error)")
                            .font(.system(size: 14))
                            .foregroundColor(palette.error)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    } else {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 64))
                            .foregroundColor(palette.primary)
                            .padding(.bottom, 4)
                        Text("Inspect any PDF")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(palette.onBackground)
                        Text("Open a document to explore its elements, select them on the page or in the tree, then move, resize, recolor, edit text or delete them.")
                            .font(.system(size: 14))
                            .foregroundColor(palette.onSurfaceVariant)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 340)
                    }

                    VStack(spacing: 10) {
                        Button {
                            showFilePicker = true
                        } label: {
                            Label("Open a PDF", systemImage: "folder")
                                .font(.system(size: 15, weight: .semibold))
                                .padding(.horizontal, 20)
                                .padding(.vertical, 11)
                                .background(palette.primaryContainer)
                                .foregroundColor(palette.onPrimaryContainer)
                                .clipShape(Capsule())
                        }
                        .accessibilityIdentifier("empty.openButton")

                        Button {
                            Task { await viewModel.openSampleDocument() }
                        } label: {
                            Label("Open Sample PDF", systemImage: "doc.richtext")
                                .font(.system(size: 15, weight: .semibold))
                                .padding(.horizontal, 20)
                                .padding(.vertical, 11)
                                .background(palette.primary)
                                .foregroundColor(palette.onPrimary)
                                .clipShape(Capsule())
                        }
                        .accessibilityIdentifier("empty.sampleButton")
                    }
                    .padding(.top, 6)

                    Spacer().frame(height: 24)

                    Text("Help make PDF Inspector better")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.onSurfaceVariant)
                    HStack(spacing: 10) {
                        Link(destination: featureURL) {
                            Label("Feature", systemImage: "lightbulb")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(palette.surfaceContainerHigh)
                                .clipShape(Capsule())
                        }
                        Link(destination: bugURL) {
                            Label("Bug", systemImage: "ant")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(palette.surfaceContainerHigh)
                                .clipShape(Capsule())
                        }
                        Link(destination: sponsorURL) {
                            Label("Sponsor", systemImage: "heart")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(palette.surfaceContainerHigh)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 40, height: 40)
                    .foregroundColor(palette.onSurface)
            }
            .padding(.trailing, 10)
            .padding(.top, 10)
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("empty.settingsButton")
        }
    }

    // MARK: - Full Document Workspace

    private var documentWorkspace: some View {
        VStack(spacing: 0) {
            if !fullscreen {
                InspectorToolbar(
                    fileName: state.fileName,
                    fullscreen: fullscreen,
                    pageIndex: state.pageIndex,
                    pageCount: state.pageCount,
                    dirty: state.dirty,
                    canUndo: state.canUndo,
                    canRedo: state.canRedo,
                    copyText: viewModel.selectedText(),
                    showDebug: showDebug,
                    palette: palette,
                    onCopyText: { viewModel.copySelectedText() },
                    onFitWidth: { fitMode = .width },
                    onFitHeight: { fitMode = .height },
                    onToggleFullscreen: { fullscreen.toggle() },
                    onToggleDebug: { showDebug.toggle() },
                    onPrev: { Task { await viewModel.showPage(state.pageIndex - 1) } },
                    onNext: { Task { await viewModel.showPage(state.pageIndex + 1) } },
                    onUndo: { Task { await viewModel.undo() } },
                    onRedo: { Task { await viewModel.redo() } },
                    onOpen: { showFilePicker = true },
                    onClose: {
                        fullscreen = false
                        editingRunId = nil
                        viewModel.closeDocument()
                    },
                    onSave: { exportPDFCopy() },
                    onSettings: { showSettings = true }
                )
            }

            if let page = state.page, let transform = state.pageTransform, let img = state.pageImage {
                workspaceBody(page: page, transform: transform, image: img)
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .overlay(alignment: .top) {
            if let status = state.statusMessage {
                Text(status)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.inverseOnSurface)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(palette.inverseSurface.opacity(0.92))
                    .clipShape(Capsule())
                    .padding(.top, 60)
                    .accessibilityIdentifier("status.banner")
            }
        }
        .overlay(alignment: .bottom) {
            if fullscreen {
                HStack {
                    Button {
                        fullscreen = false
                    } label: {
                        Label("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(palette.surfaceContainer.opacity(0.92))
                            .foregroundColor(palette.onSurface)
                            .clipShape(Capsule())
                    }
                    .accessibilityIdentifier("fullscreen.exitButton")
                }
                .padding(.bottom, 16)
            }
        }
    }

    private func inlineFont(runId: Int, pixelSize: CGFloat) -> Font {
        _ = state.fontCatalogTick
        if let ctFont = viewModel.inlineCoreTextFont(id: runId, size: pixelSize) {
            return Font(ctFont)
        }
        return .system(size: pixelSize)
    }

    private func workspaceBody(page: ParsedPage, transform: PageTransform, image: UIImage) -> some View {
        let canvasView = ZStack {
            PdfCanvasView(
                image: image,
                pageIndex: state.pageIndex,
                scale: $scale,
                offset: $offset,
                leaves: leafRects,
                selectedRect: selectedRect,
                highlightColor: palette.primary,
                backdropColor: palette.surfaceVariant,
                runBoxes: runBoxes,
                editingRunId: editingRunId,
                textBoxColor: palette.outline,
                debugRows: fontDebugRows,
                showDebug: $showDebug,
                fitMode: fitMode,
                onUserTransform: { fitMode = .none },
                onEditRun: { id in
                    editingRunId = id
                    fontDebug = viewModel.fontDecisionFor(id: id)
                    if let node = findNode(page.root, id: id) {
                        inlineDraftText = node.text ?? ""
                    }
                },
                onSelect: { id in viewModel.select(id: id, reveal: true) },
                renderTile: { idx, src, outW, outH in
                    viewModel.renderRegionImage(
                        pageIndex: idx,
                        left: src.left,
                        top: src.top,
                        right: src.right,
                        bottom: src.bottom,
                        outWidth: outW,
                        outHeight: outH
                    )
                }
            )

            if let er = editingRunId,
               let run = findNode(page.root, id: er),
               let runBounds = run.bounds {
                let rect = transform.toRect(runBounds)
                let left = CGFloat(rect.left) * scale + offset.width
                let top = CGFloat(rect.top) * scale + offset.height
                let width = max(120, CGFloat(rect.width) * scale)
                let height = max(32, CGFloat(rect.height) * scale)
                let fontScale = viewModel.inlineFontScale(id: er)
                let scaledFontPx = max(14.0, min(48.0, height * 0.72 * CGFloat(fontScale)))

                Color.black.opacity(0.01)
                    .ignoresSafeArea()
                    .onTapGesture {
                        commitInlineEdit(runId: er)
                    }

                HStack {
                    TextField("Text", text: $inlineDraftText)
                        .font(inlineFont(runId: er, pixelSize: scaledFontPx))
                        .foregroundColor(run.colorArgb.map(Color.init(argb:)) ?? .black)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            commitInlineEdit(runId: er)
                        }
                        .accessibilityIdentifier("canvas.inlineTextField")
                    Button("Done") {
                        commitInlineEdit(runId: er)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityIdentifier("canvas.inlineDoneButton")
                }
                .frame(width: width, height: height)
                .background(Color.white)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.primary, lineWidth: 1.5))
                .position(x: left + width * 0.5, y: top + height * 0.5)
            }
        }

        let paneView = InspectorPaneView(
            page: page,
            expanded: state.expanded,
            selectedId: state.selectedId,
            swatchColors: state.swatchColors,
            revealTick: state.revealTick,
            showRaw: state.showRaw,
            canDelete: state.selectedId != nil,
            dock: dock,
            transparent: transparent,
            palette: palette,
            onSelect: { id in viewModel.select(id: id) },
            onToggleExpand: { id in viewModel.toggleExpand(id: id) },
            onToggleRaw: { viewModel.toggleRaw() },
            onToggleDock: { dock = (dock == .bottom) ? .side : .bottom },
            onToggleTransparent: {
                transparent.toggle()
                fitMode = .none
            },
            onDelete: { Task { await viewModel.deleteSelected() } },
            onEdit: { id in viewModel.beginEdit(id: id) }
        )

        let activeSize = (dock == .bottom) ? bottomHeight : sideWidth
        let onResize: (CGFloat) -> Void = { delta in
            if dock == .bottom {
                bottomHeight = min(600, max(140, bottomHeight + delta))
            } else {
                sideWidth = min(600, max(240, sideWidth + delta))
            }
        }

        return Group {
            if transparent {
                ZStack(alignment: dock == .side ? .trailing : .bottom) {
                    canvasView
                    InspectorDockView(
                        dock: dock,
                        transparent: true,
                        size: activeSize,
                        palette: palette,
                        onResize: onResize
                    ) { paneView }
                }
            } else if dock == .side {
                HStack(spacing: 0) {
                    canvasView
                    InspectorDockView(
                        dock: .side,
                        transparent: false,
                        size: activeSize,
                        palette: palette,
                        onResize: onResize
                    ) { paneView }
                }
            } else {
                VStack(spacing: 0) {
                    canvasView
                    InspectorDockView(
                        dock: .bottom,
                        transparent: false,
                        size: activeSize,
                        palette: palette,
                        onResize: onResize
                    ) { paneView }
                }
            }
        }
    }

    private func commitInlineEdit(runId: Int) {
        let newText = inlineDraftText
        editingRunId = nil
        Task {
            await viewModel.applyInlineText(id: runId, newText: newText)
        }
    }

    private func exportPDFCopy() {
        guard let data = viewModel.saveCopyData() else { return }
        let bytes = viewModel.serializedPDFData() ?? data
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("inspected.pdf")
        do {
            try bytes.write(to: tmp, options: .atomic)
            exportFileURL = tmp
            showShareSheet = true
        } catch {
            viewModel.state.statusMessage = "Failed to save"
        }
    }

    private func busyOverlay(message: String) -> some View {
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea()
            HStack(spacing: 12) {
                ProgressView()
                Text(message)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.onSurface)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(palette.surfaceContainerHigh)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
