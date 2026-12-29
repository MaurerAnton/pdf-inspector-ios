// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import UIKit
import CoreText
import UniformTypeIdentifiers
import PDFInspectorCore

struct ElementEditSheet: View {
    let target: EditTarget
    let fontCatalogTick: Int
    let palette: InspectorPalette
    let onApply: (EditRequest) -> Void
    let onImportFont: (URL) -> Void
    let onDismiss: () -> Void

    @State private var x: String
    @State private var y: String
    @State private var w: String
    @State private var h: String
    @State private var fill: String
    @State private var stroke: String
    @State private var text: String
    @State private var useFallback: Bool = true
    @State private var fontId: String = AUTO_FONT_ID
    @State private var showFontImporter = false

    init(
        target: EditTarget,
        fontCatalogTick: Int = 0,
        palette: InspectorPalette,
        onApply: @escaping (EditRequest) -> Void,
        onImportFont: @escaping (URL) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.target = target
        self.fontCatalogTick = fontCatalogTick
        self.palette = palette
        self.onApply = onApply
        self.onImportFont = onImportFont
        self.onDismiss = onDismiss
        let enc = Self.format(target.x)
        let yenc = Self.format(target.y)
        let wenc = Self.format(target.w)
        let henc = Self.format(target.h)
        _x = State(initialValue: enc)
        _y = State(initialValue: yenc)
        _w = State(initialValue: wenc)
        _h = State(initialValue: henc)
        _fill = State(initialValue: target.fillArgb.map(ColorSpaceMath.argbToHex) ?? "")
        _stroke = State(initialValue: target.strokeArgb.map(ColorSpaceMath.argbToHex) ?? "")
        _text = State(initialValue: target.text ?? "")
    }

    private var liveFontOptions: [FontOption] {
        _ = fontCatalogTick
        return target.fontOptions
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(target.node.label)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(palette.onSurface)
                        .lineLimit(1)
                        .accessibilityIdentifier("editSheet.title")

                    if target.caps.canGeom {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Position")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.onSurface)
                            HStack(spacing: 12) {
                                NumberField(label: "X", text: $x, id: "editSheet.xField")
                                NumberField(label: "Y", text: $y, id: "editSheet.yField")
                            }
                            Text("PDF points, origin bottom-left")
                                .font(.system(size: 11))
                                .foregroundColor(palette.onSurfaceVariant)
                            Text("Size")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.onSurface)
                            HStack(spacing: 12) {
                                NumberField(label: "W", text: $w, id: "editSheet.wField")
                                NumberField(label: "H", text: $h, id: "editSheet.hField")
                            }
                        }
                    }

                    if target.caps.canFill {
                        LabeledInputField(
                            label: "Fill color  #RRGGBB",
                            text: $fill,
                            id: "editSheet.fillField"
                        )
                    }

                    if target.caps.canStroke {
                        LabeledInputField(
                            label: "Stroke color  #RRGGBB",
                            text: $stroke,
                            id: "editSheet.strokeField"
                        )
                    }

                    if (target.caps.canFill || target.caps.canStroke),
                       let cs = target.colorSpace, cs != "RGB" {
                        Text("Color space: \(cs). Editing saves it as RGB.")
                            .font(.system(size: 11))
                            .foregroundColor(palette.onSurfaceVariant)
                    }

                    if target.caps.canText {
                        LabeledInputField(
                            label: "Text",
                            text: $text,
                            id: "editSheet.textField"
                        )

                        if !text.isEmpty, !useFallback {
                            FontRenderedPreview(
                                text: text,
                                ctFont: target.originalFont?.makeCoreTextFont(size: 20),
                                palette: palette
                            )
                        }

                        Toggle(isOn: $useFallback) {
                            Text("Use fallback font")
                                .font(.system(size: 14))
                                .foregroundColor(palette.onSurface)
                        }
                        .tint(palette.primary)
                        .accessibilityIdentifier("editSheet.fallbackToggle")

                        if useFallback {
                            fontPicker
                        }

                        Text(
                            useFallback
                                ? "Auto picks the closest match to the original font. Pick another or add your own from the list."
                                : "Re-encoded with the element's own font, swapping to an exact match only when one is recognised."
                        )
                        .font(.system(size: 11))
                        .foregroundColor(palette.onSurfaceVariant)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(palette.surface)
            .navigationTitle("Edit Element")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDismiss)
                        .accessibilityIdentifier("editSheet.cancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        let request = buildRequest()
                        onApply(request)
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("editSheet.applyButton")
                }
            }
            .fileImporter(
                isPresented: $showFontImporter,
                allowedContentTypes: [.font, .data],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    onImportFont(url)
                }
            }
        }
        .accessibilityIdentifier("editSheet.container")
    }

    private var fontPicker: some View {
        let options = liveFontOptions
        let label: String
        if fontId == AUTO_FONT_ID {
            if let pick = target.originalFontExplain?.match {
                label = "Auto - matches \(pick)"
            } else {
                label = "Auto (match original)"
            }
        } else if let opt = options.first(where: { $0.id == fontId }) {
            label = Self.fontLabel(opt)
        } else {
            label = "Auto (match original)"
        }

        return VStack(alignment: .leading, spacing: 6) {
            Text("Fallback font")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.onSurfaceVariant)
            Menu {
                Button("Auto (match original)") {
                    fontId = AUTO_FONT_ID
                }
                ForEach(options) { opt in
                    Button(Self.fontLabel(opt)) {
                        fontId = opt.id
                    }
                }
                Divider()
                Button("Add custom font") {
                    showFontImporter = true
                }
            } label: {
                HStack {
                    Text(label)
                        .font(.system(size: 14))
                        .foregroundColor(palette.onSurface)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12))
                        .foregroundColor(palette.onSurfaceVariant)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.surfaceContainerLow)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(palette.outlineVariant, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityIdentifier("editSheet.fontPicker")
        }
    }

    private func buildRequest() -> EditRequest {
        let caps = target.caps
        let nx = Float(x) ?? target.x
        let ny = Float(y) ?? target.y
        let nw = Float(w) ?? target.w
        let nh = Float(h) ?? target.h
        let parsedFill = caps.canFill ? ColorSpaceMath.parseHex(fill) : nil
        let parsedStroke = caps.canStroke ? ColorSpaceMath.parseHex(stroke) : nil
        let textChanged = caps.canText && text != (target.text ?? "")
        let chosenFont: String? = (caps.canText && useFallback) ? fontId : nil
        let fontChosen = caps.canText && chosenFont != nil && (textChanged || chosenFont != AUTO_FONT_ID)

        return EditRequest(
            dx: caps.canGeom ? nx - target.x : 0,
            dy: caps.canGeom ? ny - target.y : 0,
            scaleX: (caps.canGeom && target.w != 0 && nw > 0) ? nw / target.w : 1,
            scaleY: (caps.canGeom && target.h != 0 && nh > 0) ? nh / target.h : 1,
            fillArgb: (parsedFill != nil && parsedFill != target.fillArgb) ? parsedFill : nil,
            strokeArgb: (parsedStroke != nil && parsedStroke != target.strokeArgb) ? parsedStroke : nil,
            newText: (textChanged || (fontChosen && chosenFont != AUTO_FONT_ID)) ? text : nil,
            fontEntryId: (textChanged || fontChosen) ? chosenFont : nil
        )
    }

    private static func fontLabel(_ o: FontOption) -> String {
        switch o.source {
        case .system: return "\(o.displayName) (system)"
        case .custom: return "\(o.displayName) (custom)"
        case .bundled: return o.displayName
        }
    }

    private static func format(_ v: Float) -> String {
        if abs(v - v.rounded()) < 0.0001 { return String(Int(v.rounded())) }
        return String(format: "%.2f", v)
    }
}

/// Renders live text using the original font's CoreText `CTFont` via `NSAttributedString`
/// so font swaps and Unicode glyph coverage are previewed accurately.
private struct FontRenderedPreview: UIViewRepresentable {
    let text: String
    let ctFont: CTFont?
    let palette: InspectorPalette

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        label.backgroundColor = .clear
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        let font: UIFont
        if let ctFont {
            font = UIFont(descriptor: CTFontCopyFontDescriptor(ctFont), size: 20)
        } else {
            font = .systemFont(ofSize: 20)
        }
        label.attributedText = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: UIColor.label,
            ]
        )
    }
}

private struct NumberField: View {
    let label: String
    @Binding var text: String
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
            TextField(label, text: $text)
                .keyboardType(.numbersAndPunctuation)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier(id)
        }
    }
}

private struct LabeledInputField: View {
    let label: String
    @Binding var text: String
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
            TextField(label, text: $text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier(id)
        }
    }
}
