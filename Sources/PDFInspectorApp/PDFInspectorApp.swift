// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import SwiftUI
import UniformTypeIdentifiers
import PDFInspectorCore

@main
struct PDFInspectorApp: App {
    @StateObject private var themeState = ThemeState()
    @StateObject private var viewModel = PDFDocumentViewModel()

    var body: some Scene {
        WindowGroup {
            RootInspectorView(themeState: themeState, viewModel: viewModel)
                .onOpenURL { url in
                    Task { @MainActor in
                        await viewModel.openURL(url)
                    }
                }
        }
    }
}

struct RootInspectorView: View {
    @ObservedObject var themeState: ThemeState
    @ObservedObject var viewModel: PDFDocumentViewModel
    @Environment(\.colorScheme) private var systemColorScheme

    private var isDark: Bool {
        switch themeState.mode {
        case .system: return systemColorScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    private var palette: InspectorPalette {
        Palettes.palette(accent: themeState.accent, dark: isDark)
    }

    var body: some View {
        InspectorScreen(themeState: themeState, viewModel: viewModel, palette: palette)
            .preferredColorScheme(themeState.mode == .system ? nil : (themeState.mode == .dark ? .dark : .light))
    }
}
