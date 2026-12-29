// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation
import SwiftUI
import Combine
import UIKit

public enum Dock: String, Equatable, Sendable {
    case bottom = "BOTTOM"
    case side = "SIDE"
}

public enum FitMode: String, Equatable, Sendable {
    case none = "NONE"
    case width = "WIDTH"
    case height = "HEIGHT"
}

public struct MemStats: Equatable, Sendable {
    public let pssMb: Int
    public let heapUsedMb: Int
    public let heapMaxMb: Int

    public init(pssMb: Int, heapUsedMb: Int, heapMaxMb: Int) {
        self.pssMb = pssMb
        self.heapUsedMb = heapUsedMb
        self.heapMaxMb = heapMaxMb
    }

    public static func current() -> MemStats {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let usedMb: Int
        if result == KERN_SUCCESS {
            usedMb = Int(info.phys_footprint / (1024 * 1024))
        } else {
            usedMb = 0
        }
        let maxMb = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
        return MemStats(pssMb: usedMb, heapUsedMb: usedMb, heapMaxMb: maxMb)
    }
}

public enum ThemeMode: String, CaseIterable, Equatable, Sendable {
    case system = "SYSTEM"
    case light = "LIGHT"
    case dark = "DARK"

    public var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum Accent: String, CaseIterable, Equatable, Sendable {
    case teal = "TEAL"
    case blue = "BLUE"
    case violet = "VIOLET"
    case green = "GREEN"
    case amber = "AMBER"

    public var label: String {
        switch self {
        case .teal: return "Teal"
        case .blue: return "Blue"
        case .violet: return "Violet"
        case .green: return "Green"
        case .amber: return "Amber"
        }
    }
}

/// Color palette roles matching upstream `Palettes.kt` and Material 3 light/dark tones.
public struct InspectorPalette: Equatable, Sendable {
    public let background: Color
    public let onBackground: Color
    public let surface: Color
    public let onSurface: Color
    public let surfaceVariant: Color
    public let onSurfaceVariant: Color
    public let surfaceContainerLowest: Color
    public let surfaceContainerLow: Color
    public let surfaceContainer: Color
    public let surfaceContainerHigh: Color
    public let surfaceContainerHighest: Color
    public let outline: Color
    public let outlineVariant: Color
    public let inverseSurface: Color
    public let inverseOnSurface: Color
    public let error: Color
    public let onError: Color
    public let errorContainer: Color
    public let onErrorContainer: Color
    public let primary: Color
    public let onPrimary: Color
    public let primaryContainer: Color
    public let onPrimaryContainer: Color
    public let secondary: Color
    public let tertiary: Color
    public let inversePrimary: Color
}

public enum Palettes {
    public static func swatch(_ accent: Accent) -> Color {
        roles(for: accent, dark: false).primary
    }

    public static func palette(accent: Accent, dark: Bool) -> InspectorPalette {
        let roles = roles(for: accent, dark: dark)
        if dark {
            return InspectorPalette(
                background: Color(hex: 0x111318),
                onBackground: Color(hex: 0xE2E2E6),
                surface: Color(hex: 0x111318),
                onSurface: Color(hex: 0xE2E2E6),
                surfaceVariant: Color(hex: 0x44474E),
                onSurfaceVariant: Color(hex: 0xC4C6CF),
                surfaceContainerLowest: Color(hex: 0x0C0E13),
                surfaceContainerLow: Color(hex: 0x191C20),
                surfaceContainer: Color(hex: 0x1D2024),
                surfaceContainerHigh: Color(hex: 0x282A2E),
                surfaceContainerHighest: Color(hex: 0x333539),
                outline: Color(hex: 0x8E9099),
                outlineVariant: Color(hex: 0x44474E),
                inverseSurface: Color(hex: 0xE2E2E6),
                inverseOnSurface: Color(hex: 0x2F3033),
                error: Color(hex: 0xFFB4AB),
                onError: Color(hex: 0x690005),
                errorContainer: Color(hex: 0x93000A),
                onErrorContainer: Color(hex: 0xFFDAD6),
                primary: roles.primary,
                onPrimary: roles.onPrimary,
                primaryContainer: roles.primaryContainer,
                onPrimaryContainer: roles.onPrimaryContainer,
                secondary: roles.secondary,
                tertiary: roles.tertiary,
                inversePrimary: roles.inversePrimary
            )
        } else {
            return InspectorPalette(
                background: Color(hex: 0xF8F9FB),
                onBackground: Color(hex: 0x1A1C1E),
                surface: Color(hex: 0xF8F9FB),
                onSurface: Color(hex: 0x1A1C1E),
                surfaceVariant: Color(hex: 0xE1E2E8),
                onSurfaceVariant: Color(hex: 0x44474E),
                surfaceContainerLowest: Color(hex: 0xFFFFFF),
                surfaceContainerLow: Color(hex: 0xF2F3F5),
                surfaceContainer: Color(hex: 0xECEDEF),
                surfaceContainerHigh: Color(hex: 0xE6E8EA),
                surfaceContainerHighest: Color(hex: 0xE1E2E4),
                outline: Color(hex: 0x74777F),
                outlineVariant: Color(hex: 0xC4C6CF),
                inverseSurface: Color(hex: 0x2F3033),
                inverseOnSurface: Color(hex: 0xF1F0F4),
                error: Color(hex: 0xBA1A1A),
                onError: Color(hex: 0xFFFFFF),
                errorContainer: Color(hex: 0xFFDAD6),
                onErrorContainer: Color(hex: 0x410002),
                primary: roles.primary,
                onPrimary: roles.onPrimary,
                primaryContainer: roles.primaryContainer,
                onPrimaryContainer: roles.onPrimaryContainer,
                secondary: roles.secondary,
                tertiary: roles.tertiary,
                inversePrimary: roles.inversePrimary
            )
        }
    }

    private struct AccentRoles {
        let primary: Color
        let onPrimary: Color
        let primaryContainer: Color
        let onPrimaryContainer: Color
        let secondary: Color
        let tertiary: Color
        let inversePrimary: Color
    }

    private static func roles(for accent: Accent, dark: Bool) -> AccentRoles {
        switch (accent, dark) {
        case (.teal, false):
            return AccentRoles(
                primary: Color(hex: 0x006B5B), onPrimary: Color(hex: 0xFFFFFF),
                primaryContainer: Color(hex: 0x7DF8DD), onPrimaryContainer: Color(hex: 0x00201A),
                secondary: Color(hex: 0x4A635C), tertiary: Color(hex: 0x426277),
                inversePrimary: Color(hex: 0x5DDBC1)
            )
        case (.teal, true):
            return AccentRoles(
                primary: Color(hex: 0x5DDBC1), onPrimary: Color(hex: 0x00382F),
                primaryContainer: Color(hex: 0x005144), onPrimaryContainer: Color(hex: 0x7DF8DD),
                secondary: Color(hex: 0xB1CCC2), tertiary: Color(hex: 0xAACBE3),
                inversePrimary: Color(hex: 0x006B5B)
            )
        case (.blue, false):
            return AccentRoles(
                primary: Color(hex: 0x215FA6), onPrimary: Color(hex: 0xFFFFFF),
                primaryContainer: Color(hex: 0xD6E3FF), onPrimaryContainer: Color(hex: 0x001B3D),
                secondary: Color(hex: 0x565F71), tertiary: Color(hex: 0x705574),
                inversePrimary: Color(hex: 0xA9C7FF)
            )
        case (.blue, true):
            return AccentRoles(
                primary: Color(hex: 0xA9C7FF), onPrimary: Color(hex: 0x00315F),
                primaryContainer: Color(hex: 0x004787), onPrimaryContainer: Color(hex: 0xD6E3FF),
                secondary: Color(hex: 0xBEC6DC), tertiary: Color(hex: 0xDCBCE0),
                inversePrimary: Color(hex: 0x215FA6)
            )
        case (.violet, false):
            return AccentRoles(
                primary: Color(hex: 0x6750A4), onPrimary: Color(hex: 0xFFFFFF),
                primaryContainer: Color(hex: 0xEADDFF), onPrimaryContainer: Color(hex: 0x21005D),
                secondary: Color(hex: 0x625B71), tertiary: Color(hex: 0x7D5260),
                inversePrimary: Color(hex: 0xD0BCFF)
            )
        case (.violet, true):
            return AccentRoles(
                primary: Color(hex: 0xD0BCFF), onPrimary: Color(hex: 0x381E72),
                primaryContainer: Color(hex: 0x4F378B), onPrimaryContainer: Color(hex: 0xEADDFF),
                secondary: Color(hex: 0xCCC2DC), tertiary: Color(hex: 0xEFB8C8),
                inversePrimary: Color(hex: 0x6750A4)
            )
        case (.green, false):
            return AccentRoles(
                primary: Color(hex: 0x3B6939), onPrimary: Color(hex: 0xFFFFFF),
                primaryContainer: Color(hex: 0xBCF0B4), onPrimaryContainer: Color(hex: 0x002105),
                secondary: Color(hex: 0x52634F), tertiary: Color(hex: 0x38656A),
                inversePrimary: Color(hex: 0xA1D399)
            )
        case (.green, true):
            return AccentRoles(
                primary: Color(hex: 0xA1D399), onPrimary: Color(hex: 0x0A390F),
                primaryContainer: Color(hex: 0x235024), onPrimaryContainer: Color(hex: 0xBCF0B4),
                secondary: Color(hex: 0xB9CCB4), tertiary: Color(hex: 0xA0CFD4),
                inversePrimary: Color(hex: 0x3B6939)
            )
        case (.amber, false):
            return AccentRoles(
                primary: Color(hex: 0x855300), onPrimary: Color(hex: 0xFFFFFF),
                primaryContainer: Color(hex: 0xFFDDB3), onPrimaryContainer: Color(hex: 0x2A1800),
                secondary: Color(hex: 0x6F5B40), tertiary: Color(hex: 0x51643F),
                inversePrimary: Color(hex: 0xFFB95C)
            )
        case (.amber, true):
            return AccentRoles(
                primary: Color(hex: 0xFFB95C), onPrimary: Color(hex: 0x472A00),
                primaryContainer: Color(hex: 0x653E00), onPrimaryContainer: Color(hex: 0xFFDDB3),
                secondary: Color(hex: 0xDDC2A1), tertiary: Color(hex: 0xB6CCA0),
                inversePrimary: Color(hex: 0x855300)
            )
        }
    }
}

/// Persisted theme preferences matching upstream `ThemePrefs.kt` (`UserDefaults`).
@MainActor
public final class ThemeState: ObservableObject {
    @Published public private(set) var mode: ThemeMode
    @Published public private(set) var dynamic: Bool
    @Published public private(set) var accent: Accent

    private let defaults: UserDefaults
    public static let prefsKey = "theme_prefs"
    public static let keyMode = "mode"
    public static let keyDynamic = "dynamic"
    public static let keyAccent = "accent"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let modeRaw = defaults.string(forKey: ThemeState.keyMode) ?? ThemeMode.system.rawValue
        self.mode = ThemeMode(rawValue: modeRaw) ?? .system
        let accentRaw = defaults.string(forKey: ThemeState.keyAccent) ?? Accent.teal.rawValue
        self.accent = Accent(rawValue: accentRaw) ?? .teal
        if defaults.object(forKey: ThemeState.keyDynamic) == nil {
            self.dynamic = true
        } else {
            self.dynamic = defaults.bool(forKey: ThemeState.keyDynamic)
        }
    }

    public func updateMode(_ value: ThemeMode) {
        mode = value
        defaults.set(value.rawValue, forKey: ThemeState.keyMode)
    }

    public func updateDynamic(_ value: Bool) {
        dynamic = value
        defaults.set(value, forKey: ThemeState.keyDynamic)
    }

    public func updateAccent(_ value: Accent) {
        accent = value
        defaults.set(value.rawValue, forKey: ThemeState.keyAccent)
    }
}

public extension Color {
    init(hex: UInt32) {
        let a = Double((hex >> 24) & 0xFF) / 255.0
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a == 0 ? 1.0 : a)
    }

    init(argb: UInt32) {
        self.init(hex: argb)
    }
}
