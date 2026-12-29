// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import PDFInspectorCore

struct InspectorDockView<Content: View>: View {
    let dock: Dock
    let transparent: Bool
    let size: CGFloat
    let palette: InspectorPalette
    let onResize: (CGFloat) -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        let containerColor = transparent
            ? palette.surfaceContainer.opacity(0.80)
            : palette.surfaceContainer

        if dock == .bottom {
            VStack(spacing: 0) {
                BottomResizeHandle(color: palette.outline, onDrag: { dy in
                    onResize(-dy)
                })
                    .accessibilityIdentifier("inspector.resizeBottom")
                content()
                    .frame(maxWidth: .infinity)
                    .frame(height: size)
                    .background(containerColor)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18))
                    .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: -2)
            }
        } else {
            HStack(spacing: 0) {
                SideResizeHandle(color: palette.outline, onDrag: { dx in
                    onResize(dx)
                })
                    .accessibilityIdentifier("inspector.resizeSide")
                content()
                    .frame(width: size)
                    .frame(maxHeight: .infinity)
                    .background(containerColor)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18))
                    .shadow(color: Color.black.opacity(0.18), radius: 8, x: -2, y: 0)
            }
        }
    }
}

private struct BottomResizeHandle: View {
    let color: Color
    let onDrag: (CGFloat) -> Void

    var body: some View {
        ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 40, height: 5)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 20)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    onDrag(value.translation.height)
                }
        )
    }
}

private struct SideResizeHandle: View {
    let color: Color
    let onDrag: (CGFloat) -> Void

    var body: some View {
        ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 5, height: 40)
        }
        .frame(width: 20)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    onDrag(value.translation.width)
                }
        )
    }
}
