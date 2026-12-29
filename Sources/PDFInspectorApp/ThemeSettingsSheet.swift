// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import PDFInspectorCore

struct ThemeSettingsSheet: View {
    @ObservedObject var theme: ThemeState
    let palette: InspectorPalette
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Appearance")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(palette.onSurface)
                        .accessibilityIdentifier("themeSheet.title")

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Theme")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(palette.onSurface)
                        Picker("Theme", selection: Binding(
                            get: { theme.mode },
                            set: { theme.updateMode($0) }
                        )) {
                            ForEach(ThemeMode.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("themeSheet.modePicker")
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Dynamic color")
                                .font(.system(size: 15))
                                .foregroundColor(palette.onSurface)
                            Text("Match colors to system appearance")
                                .font(.system(size: 12))
                                .foregroundColor(palette.onSurfaceVariant)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { theme.dynamic },
                            set: { theme.updateDynamic($0) }
                        ))
                        .labelsHidden()
                        .tint(palette.primary)
                        .accessibilityIdentifier("themeSheet.dynamicToggle")
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Accent")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(palette.onSurface)
                            .opacity(theme.dynamic ? 0.5 : 1.0)

                        HStack(spacing: 14) {
                            ForEach(Accent.allCases, id: \.self) { accent in
                                AccentSwatchView(
                                    accent: accent,
                                    color: Palettes.swatch(accent),
                                    selected: theme.accent == accent,
                                    enabled: !theme.dynamic,
                                    ringColor: palette.onSurface,
                                    onTap: { theme.updateAccent(accent) }
                                )
                            }
                        }

                        if theme.dynamic {
                            Text("Turn off dynamic color to pick an accent.")
                                .font(.system(size: 12))
                                .foregroundColor(palette.onSurfaceVariant)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .background(palette.surface)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDismiss)
                        .accessibilityIdentifier("themeSheet.doneButton")
                }
            }
        }
        .accessibilityIdentifier("themeSheet.container")
    }
}

private struct AccentSwatchView: View {
    let accent: Accent
    let color: Color
    let selected: Bool
    let enabled: Bool
    let ringColor: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 40, height: 40)
                if selected {
                    Circle()
                        .stroke(ringColor, lineWidth: 3)
                        .frame(width: 44, height: 44)
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                }
            }
            .frame(width: 46, height: 46)
            .opacity(enabled ? 1.0 : 0.4)
        }
        .disabled(!enabled)
        .accessibilityLabel(accent.label)
        .accessibilityIdentifier("themeSheet.accent.\(accent.rawValue)")
    }
}
