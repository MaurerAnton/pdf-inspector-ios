// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import PDFInspectorCore

struct DebugOverlayView: View {
    let imageWidth: Int
    let imageHeight: Int
    let scale: Float
    let mem: MemStats
    let tilePx: (Int, Int)?
    let extraRows: [(String, String)]
    let onDismiss: () -> Void

    private var bitmapMb: Double {
        Double(imageWidth) * Double(imageHeight) * 4.0 / (1024.0 * 1024.0)
    }

    private var tileLabel: String {
        guard let tilePx else { return "off" }
        let mb = Double(tilePx.0) * Double(tilePx.1) * 4.0 / (1024.0 * 1024.0)
        return "\(tilePx.0) x \(tilePx.1)  \(String(format: "%.1f", mb)) MB"
    }

    private func pad(_ label: String) -> String {
        let width = 7
        if label.count >= width { return label }
        return label + String(repeating: " ", count: width - label.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row("RAM", "\(mem.pssMb) MB")
            row("Heap", "\(mem.heapUsedMb) / \(mem.heapMaxMb) MB")
            row("Res", "\(imageWidth) x \(imageHeight) px")
            row("Bitmap", "\(String(format: "%.1f", bitmapMb)) MB")
            row("Tile", tileLabel)
            row("Zoom", "\(String(format: "%.2fx", scale))")
            if !extraRows.isEmpty {
                Spacer().frame(height: 4)
                ForEach(Array(extraRows.enumerated()), id: \.offset) { _, item in
                    row(item.0, item.1, color: Color(hex: 0xFF8AD0FF))
                }
            }
            Spacer().frame(height: 4)
            Text("tap to dismiss · four-finger tap")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(Color(hex: 0xFFAAAAAA))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.68))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(12)
        .onTapGesture(perform: onDismiss)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("debugOverlay.container")
    }

    private func row(_ label: String, _ value: String, color: Color = Color(hex: 0xFFEEEEEE)) -> some View {
        Text(pad(label) + value)
            .font(.system(size: 12, design: .monospaced))
            .foregroundColor(color)
    }
}
