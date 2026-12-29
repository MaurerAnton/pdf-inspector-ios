// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import PDFInspectorCore

struct LeafRect: Equatable {
    let id: Int
    let rect: RectF
}

struct PdfCanvasView: View {
    let image: UIImage
    let pageIndex: Int
    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    let leaves: [LeafRect]
    let selectedRect: RectF?
    let highlightColor: Color
    let backdropColor: Color
    let runBoxes: [LeafRect]
    let editingRunId: Int?
    let textBoxColor: Color
    let debugRows: [(String, String)]
    @Binding var showDebug: Bool
    let fitMode: FitMode
    let onUserTransform: () -> Void
    let onEditRun: (Int) -> Void
    let onSelect: (Int?) -> Void
    let renderTile: ((Int, RectF, Int, Int) -> UIImage?)?

    @State private var sharpTile: (image: UIImage, src: RectF)?
    @State private var memStats = MemStats.current()
    @GestureState private var gestureScale: CGFloat = 1.0
    @GestureState private var gestureTranslation: CGSize = .zero
    @State private var baseScale: CGFloat = 1.0
    @State private var baseOffset: CGSize = .zero

    private static let minScale: CGFloat = 0.1
    private static let maxScale: CGFloat = 12.0
    private static let maxTilePx = 4096

    var body: some View {
        GeometryReader { geo in
            let viewportW = max(1, geo.size.width)
            let viewportH = max(1, geo.size.height)
            let liveScale = min(Self.maxScale, max(Self.minScale, scale * gestureScale))
            let liveOffset = CGSize(
                width: offset.width + gestureTranslation.width,
                height: offset.height + gestureTranslation.height
            )

            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(backdropColor))

                    context.saveGState()
                    context.translateBy(x: liveOffset.width, y: liveOffset.height)
                    context.scaleBy(x: liveScale, y: liveScale)

                    context.draw(Image(uiImage: image), in: CGRect(x: 0, y: 0, width: image.size.width, height: image.size.height))

                    if let tile = sharpTile {
                        let dst = CGRect(
                            x: CGFloat(tile.src.left),
                            y: CGFloat(tile.src.top),
                            width: CGFloat(tile.src.width),
                            height: CGFloat(tile.src.height)
                        )
                        context.draw(Image(uiImage: tile.image), in: dst)
                    }

                    let runStroke = max(0.4, 1.0 / liveScale)
                    for rb in runBoxes where rb.id != editingRunId {
                        let rect = rb.rect.cgRect
                        context.fill(Path(rect), with: .color(textBoxColor.opacity(0.06)))
                        context.stroke(Path(rect), with: .color(textBoxColor.opacity(0.5)), lineWidth: runStroke)
                    }

                    if let r = selectedRect {
                        let rect = r.cgRect
                        context.fill(Path(rect), with: .color(highlightColor.opacity(0.18)))
                        context.stroke(Path(rect), with: .color(highlightColor), lineWidth: max(1.0, 2.0 / liveScale))
                    }

                    context.restoreGState()
                }
                .contentShape(Rectangle())
                .gesture(
                    SimultaneousGesture(
                        MagnificationGesture(),
                        DragGesture(minimumDistance: 2)
                    )
                    .updating($gestureScale) { value, state, _ in
                        state = value.0
                    }
                    .updating($gestureTranslation) { value, state, _ in
                        state = value.1.translation
                    }
                    .onEnded { value in
                        let zoom = value.0
                        let pan = value.1.translation
                        guard zoom != 1.0 || pan != .zero else { return }
                        onUserTransform()
                        let oldScale = max(Self.minScale, scale)
                        let newScale = min(Self.maxScale, max(Self.minScale, oldScale * zoom))
                        let centroid = CGPoint(x: viewportW * 0.5, y: viewportH * 0.5)
                        let originX = (centroid.x - offset.width) * (newScale / oldScale)
                        let originY = (centroid.y - offset.height) * (newScale / oldScale)
                        offset = CGSize(
                            width: centroid.x - originX + pan.width,
                            height: centroid.y - originY + pan.height
                        )
                        scale = newScale
                        scheduleSharpTile(viewportW: viewportW, viewportH: viewportH)
                    }
                )
                .simultaneousGesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            let pt = CGPoint(
                                x: (value.location.x - liveOffset.width) / liveScale,
                                y: (value.location.y - liveOffset.height) / liveScale
                            )
                            if let run = runBoxes.last(where: { $0.rect.contains(point: pt) }) {
                                onEditRun(run.id)
                            } else {
                                let hit = leaves.last(where: { $0.rect.contains(point: pt) })
                                onSelect(hit?.id)
                            }
                        }
                )

                if showDebug {
                    DebugOverlayView(
                        imageWidth: Int(image.size.width),
                        imageHeight: Int(image.size.height),
                        scale: Float(liveScale),
                        mem: memStats,
                        tilePx: sharpTile.map { (Int($0.image.size.width), Int($0.image.size.height)) },
                        extraRows: debugRows,
                        onDismiss: { showDebug = false }
                    )
                    .accessibilityIdentifier("canvas.debugOverlay")
                }
            }
            .frame(width: viewportW, height: viewportH)
            .clipped()
            .onAppear {
                applyFitMode(fitMode, viewportW: viewportW, viewportH: viewportH)
            }
            .onChange(of: fitMode) { newMode in
                applyFitMode(newMode, viewportW: viewportW, viewportH: viewportH)
            }
            .onChange(of: pageIndex) { _ in
                sharpTile = nil
            }
            .onChange(of: showDebug) { visible in
                if visible {
                    memStats = MemStats.current()
                }
            }
        }
        .accessibilityIdentifier("canvas.page")
    }

    private func applyFitMode(_ mode: FitMode, viewportW: CGFloat, viewportH: CGFloat) {
        let imgW = max(1, image.size.width)
        let imgH = max(1, image.size.height)
        switch mode {
        case .width:
            let s = viewportW / imgW
            scale = s
            offset = CGSize(width: 0, height: max(0, (viewportH - imgH * s) / 2))
        case .height:
            let s = viewportH / imgH
            scale = s
            offset = CGSize(width: max(0, (viewportW - imgW * s) / 2), height: 0)
        case .none:
            break
        }
    }

    private func scheduleSharpTile(viewportW: CGFloat, viewportH: CGFloat) {
        guard let renderTile, scale > 1.0 else {
            sharpTile = nil
            return
        }
        let w = max(1, image.size.width)
        let h = max(1, image.size.height)
        let left = min(w, max(0, (0 - offset.width) / scale))
        let top = min(h, max(0, (0 - offset.height) / scale))
        let right = min(w, max(0, (viewportW - offset.width) / scale))
        let bottom = min(h, max(0, (viewportH - offset.height) / scale))
        if right - left < 1 || bottom - top < 1 { return }
        let outW = min(Self.maxTilePx, max(1, Int(((right - left) * scale).rounded())))
        let outH = min(Self.maxTilePx, max(1, Int(((bottom - top) * scale).rounded())))
        let src = RectF(left: Float(left), top: Float(top), right: Float(right), bottom: Float(bottom))
        if let tileImg = renderTile(pageIndex, src, outW, outH) {
            sharpTile = (tileImg, src)
        }
    }
}
