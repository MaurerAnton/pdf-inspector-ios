// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import PDFInspectorCore

private struct TreeRow: Identifiable {
    let node: DrawNode
    let depth: Int
    let hasChildren: Bool
    let expanded: Bool
    var id: Int { node.id }
}

struct InspectorPaneView: View {
    let page: ParsedPage
    let expanded: Set<Int>
    let selectedId: Int?
    let swatchColors: [Int: UInt32]
    let revealTick: Int
    let showRaw: Bool
    let canDelete: Bool
    let dock: Dock
    let transparent: Bool
    let palette: InspectorPalette
    let onSelect: (Int) -> Void
    let onToggleExpand: (Int) -> Void
    let onToggleRaw: () -> Void
    let onToggleDock: () -> Void
    let onToggleTransparent: () -> Void
    let onDelete: () -> Void
    let onEdit: (Int) -> Void

    private var rows: [TreeRow] {
        var out: [TreeRow] = []
        func walk(_ node: DrawNode, depth: Int) {
            for child in node.children {
                let hasChildren = !child.children.isEmpty
                let isOpen = expanded.contains(child.id)
                out.append(TreeRow(node: child, depth: depth, hasChildren: hasChildren, expanded: isOpen))
                if hasChildren && isOpen {
                    walk(child, depth: depth + 1)
                }
            }
        }
        walk(page.root, depth: 0)
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Inspector")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.onSurface)
                        .lineLimit(1)
                        .accessibilityIdentifier("inspector.title")
                    Text("\(page.leaves.count) elements")
                        .font(.system(size: 11))
                        .foregroundColor(palette.onSurfaceVariant)
                        .lineLimit(1)
                        .accessibilityIdentifier("inspector.elementCount")
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onToggleRaw) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 30, height: 30)
                        .foregroundColor(showRaw ? palette.primary : palette.onSurfaceVariant)
                        .background(showRaw ? palette.primaryContainer.opacity(0.6) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .accessibilityLabel("Toggle raw operators")
                .accessibilityIdentifier("inspector.rawButton")

                Button(action: onToggleDock) {
                    Image(systemName: dock == .bottom ? "sidebar.right" : "rectangle.bottomthird.inset.filled")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 30, height: 30)
                        .foregroundColor(palette.onSurfaceVariant)
                }
                .accessibilityLabel("Dock side or bottom")
                .accessibilityIdentifier("inspector.dockButton")

                Button(action: onToggleTransparent) {
                    Image(systemName: "drop")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 30, height: 30)
                        .foregroundColor(transparent ? palette.primary : palette.onSurfaceVariant)
                        .background(transparent ? palette.primaryContainer.opacity(0.6) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .accessibilityLabel("Toggle transparency")
                .accessibilityIdentifier("inspector.transparentButton")

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 30, height: 30)
                        .foregroundColor(canDelete ? palette.onErrorContainer : palette.onSurfaceVariant.opacity(0.35))
                        .background(canDelete ? palette.errorContainer : palette.surfaceContainerHigh)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .disabled(!canDelete)
                .accessibilityLabel("Delete element")
                .accessibilityIdentifier("inspector.deleteButton")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Rectangle()
                .fill(palette.outlineVariant.opacity(0.6))
                .frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            TreeRowItemView(
                                row: row,
                                selected: row.id == selectedId,
                                showRaw: showRaw,
                                swatchColor: swatchColors[row.id] ?? row.node.colorArgb,
                                palette: palette,
                                onSelect: onSelect,
                                onToggleExpand: onToggleExpand,
                                onEdit: onEdit
                            )
                            .id("row-\(row.id)")
                        }
                    }
                }
                .onChange(of: revealTick) { _ in
                    if let sid = selectedId {
                        withAnimation {
                            proxy.scrollTo("row-\(sid)", anchor: .center)
                        }
                    }
                }
            }
        }
    }
}

private struct TreeRowItemView: View {
    let row: TreeRow
    let selected: Bool
    let showRaw: Bool
    let swatchColor: UInt32?
    let palette: InspectorPalette
    let onSelect: (Int) -> Void
    let onToggleExpand: (Int) -> Void
    let onEdit: (Int) -> Void

    private var badge: (label: String, color: Color) {
        switch row.node.kind {
        case .group: return ("{ }", palette.outline)
        case .text: return ("T", palette.primary)
        case .path: return ("◑", palette.tertiary)
        case .image: return ("▣", palette.secondary)
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Color.clear
                .frame(width: CGFloat(row.depth) * 14)

            if row.hasChildren {
                Button {
                    onToggleExpand(row.node.id)
                } label: {
                    Text(row.expanded ? "▾" : "▸")
                        .font(.system(size: 13))
                        .foregroundColor(palette.onSurfaceVariant)
                        .frame(width: 18, height: 24)
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 18)
            }

            Text(badge.label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(badge.color)
                .frame(width: 24, height: 24)
                .background(badge.color.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(row.node.label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.onSurface)
                    .lineLimit(1)
                let secondary = showRaw ? row.node.raw : row.node.detail
                if !secondary.isEmpty {
                    Text(secondary)
                        .font(showRaw ? .system(size: 11, design: .monospaced) : .system(size: 11))
                        .foregroundColor(palette.onSurfaceVariant)
                        .lineLimit(showRaw ? 3 : 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let argb = swatchColor {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(argb: argb))
                    .frame(width: 16, height: 16)
            }

            if selected && row.node.kind != .group {
                Button {
                    onEdit(row.node.id)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 28)
                        .foregroundColor(palette.primary)
                }
                .accessibilityLabel("Edit element")
                .accessibilityIdentifier("inspector.editButton.\(row.node.id)")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .padding(.vertical, 5)
        .background(selected ? palette.primaryContainer : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect(row.node.id)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inspector.row.\(row.node.id)")
    }
}
