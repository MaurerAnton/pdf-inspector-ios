// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import PDFInspectorCore

struct InspectorToolbar: View {
    let fileName: String
    let fullscreen: Bool
    let pageIndex: Int
    let pageCount: Int
    let dirty: Bool
    let canUndo: Bool
    let canRedo: Bool
    let copyText: String?
    let showDebug: Bool
    let palette: InspectorPalette
    let onCopyText: () -> Void
    let onFitWidth: () -> Void
    let onFitHeight: () -> Void
    let onToggleFullscreen: () -> Void
    let onToggleDebug: () -> Void
    let onPrev: () -> Void
    let onNext: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onOpen: () -> Void
    let onClose: () -> Void
    let onSave: () -> Void
    let onSettings: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(fileName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.onSurface)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 76, alignment: .leading)
                .padding(.leading, 4)
                .accessibilityIdentifier("toolbar.fileName")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    if copyText != nil {
                        ToolbarIconButton(systemName: "doc.on.doc", label: "Copy text", id: "toolbar.copyButton", action: onCopyText)
                    }

                    ToolbarIconButton(
                        systemName: "square.and.arrow.down",
                        label: "Save a copy",
                        id: "toolbar.saveButton",
                        tint: palette.primary,
                        disabled: !dirty,
                        action: onSave
                    )

                    ToolbarIconButton(systemName: "folder", label: "Open a PDF", id: "toolbar.openButton", action: onOpen)
                    ToolbarIconButton(systemName: "xmark.circle", label: "Close document", id: "toolbar.closeButton", action: onClose)

                    ToolDivider(color: palette.outlineVariant)

                    ToolbarIconButton(
                        systemName: "chevron.left",
                        label: "Previous page",
                        id: "toolbar.prevButton",
                        disabled: pageIndex <= 0,
                        action: onPrev
                    )
                    Text("\(pageIndex + 1) / \(pageCount)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.onSurface)
                        .accessibilityIdentifier("toolbar.pageIndicator")
                    ToolbarIconButton(
                        systemName: "chevron.right",
                        label: "Next page",
                        id: "toolbar.nextButton",
                        disabled: pageIndex >= pageCount - 1,
                        action: onNext
                    )

                    ToolDivider(color: palette.outlineVariant)

                    ToolbarIconButton(
                        systemName: "arrow.uturn.backward",
                        label: "Undo",
                        id: "toolbar.undoButton",
                        disabled: !canUndo,
                        action: onUndo
                    )
                    ToolbarIconButton(
                        systemName: "arrow.uturn.forward",
                        label: "Redo",
                        id: "toolbar.redoButton",
                        disabled: !canRedo,
                        action: onRedo
                    )

                    ToolDivider(color: palette.outlineVariant)

                    ToolbarIconButton(
                        systemName: "ladybug",
                        label: "Toggle debug overlay",
                        id: "toolbar.debugButton",
                        tint: showDebug ? palette.primary : palette.onSurfaceVariant,
                        action: onToggleDebug
                    )

                    Menu {
                        Button("Fit to width", action: onFitWidth)
                        Button("Fit to height", action: onFitHeight)
                    } label: {
                        Image(systemName: "aspectratio")
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 34, height: 34)
                            .foregroundColor(palette.onSurfaceVariant)
                    }
                    .accessibilityLabel("Fit page")
                    .accessibilityIdentifier("toolbar.fitMenuButton")

                    ToolbarIconButton(
                        systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        label: "Toggle full screen",
                        id: "toolbar.fullscreenButton",
                        tint: fullscreen ? palette.primary : palette.onSurfaceVariant,
                        action: onToggleFullscreen
                    )

                    ToolbarIconButton(
                        systemName: "gearshape",
                        label: "Settings",
                        id: "toolbar.settingsButton",
                        action: onSettings
                    )
                }
            }
            .accessibilityIdentifier("toolbar.scroll")
        }
        .padding(.horizontal, 8)
        .frame(height: 54)
        .background(palette.surfaceContainer)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.outlineVariant.opacity(0.5)).frame(height: 1)
        }
    }
}

private struct ToolbarIconButton: View {
    let systemName: String
    let label: String
    let id: String
    var tint: Color? = nil
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 32)
                .foregroundColor(disabled ? Color.secondary.opacity(0.4) : (tint ?? Color.primary))
        }
        .disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

private struct ToolDivider: View {
    let color: Color
    var body: some View {
        Rectangle()
            .fill(color)
            .frame(width: 1, height: 24)
            .padding(.horizontal, 4)
    }
}
