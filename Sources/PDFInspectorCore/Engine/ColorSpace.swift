// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation

/// Pure-Swift PDF color space model supporting DeviceGray, DeviceRGB, DeviceCMYK,
/// Indexed, ICCBased, CalGray, CalRGB, Separation, and a parsed wrapper for Pattern/DeviceN.
public protocol PDFColorSpaceProtocol: Sendable {
    var numberOfComponents: Int { get }
    var label: String { get }
    func toRGB(_ components: [Float]) -> (Float, Float, Float)
}

public struct DeviceGrayColorSpace: PDFColorSpaceProtocol {
    public let numberOfComponents = 1
    public let label = "Gray"
    public init() {}
    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        let g = components.first ?? 0
        return (g, g, g)
    }
}

public struct DeviceRGBColorSpace: PDFColorSpaceProtocol {
    public let numberOfComponents = 3
    public let label = "RGB"
    public init() {}
    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        let r = components.count > 0 ? components[0] : 0
        let g = components.count > 1 ? components[1] : 0
        let b = components.count > 2 ? components[2] : 0
        return (r, g, b)
    }
}

public struct DeviceCMYKColorSpace: PDFColorSpaceProtocol {
    public let numberOfComponents = 4
    public let label = "CMYK"
    public init() {}
    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        let c = components.count > 0 ? components[0] : 0
        let m = components.count > 1 ? components[1] : 0
        let y = components.count > 2 ? components[2] : 0
        let k = components.count > 3 ? components[3] : 0
        return ((1 - c) * (1 - k), (1 - m) * (1 - k), (1 - y) * (1 - k))
    }
}

public struct IndexedColorSpace: PDFColorSpaceProtocol {
    public let base: any PDFColorSpaceProtocol
    public let hival: Int
    public let lookup: [UInt8]

    public init(base: any PDFColorSpaceProtocol, hival: Int, lookup: [UInt8]) {
        self.base = base
        self.hival = hival
        self.lookup = lookup
    }

    public var numberOfComponents: Int { 1 }
    public var label: String { "Indexed" }

    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        let raw = components.first ?? 0
        let idx = max(0, min(hival, Int(raw.rounded())))
        let n = max(1, base.numberOfComponents)
        let start = idx * n
        var vals = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let pos = start + i
            if pos < lookup.count {
                vals[i] = Float(lookup[pos]) / 255.0
            }
        }
        return base.toRGB(vals)
    }
}

public struct ICCBasedColorSpace: PDFColorSpaceProtocol {
    public let numberOfComponents: Int
    public let alternate: (any PDFColorSpaceProtocol)?
    public let profileName: String?

    public init(numberOfComponents: Int, alternate: (any PDFColorSpaceProtocol)?, profileName: String?) {
        self.numberOfComponents = numberOfComponents
        self.alternate = alternate
        self.profileName = profileName
    }

    public var label: String {
        if let name = profileName, !name.isEmpty {
            return "ICCBased (\(name))"
        }
        switch numberOfComponents {
        case 1: return "Gray"
        case 4: return "CMYK"
        default: return "RGB"
        }
    }

    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        if let alt = alternate, alt.numberOfComponents == numberOfComponents {
            return alt.toRGB(components)
        }
        switch numberOfComponents {
        case 1:
            return DeviceGrayColorSpace().toRGB(components)
        case 4:
            return DeviceCMYKColorSpace().toRGB(components)
        default:
            return DeviceRGBColorSpace().toRGB(components)
        }
    }
}

public struct CalRGBColorSpace: PDFColorSpaceProtocol {
    public let numberOfComponents = 3
    public let label = "CalRGB"
    public init() {}
    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        DeviceRGBColorSpace().toRGB(components)
    }
}

public struct CalGrayColorSpace: PDFColorSpaceProtocol {
    public let numberOfComponents = 1
    public let label = "CalGray"
    public init() {}
    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        DeviceGrayColorSpace().toRGB(components)
    }
}

public struct SeparationColorSpace: PDFColorSpaceProtocol {
    public let colorantName: String
    public let alternate: any PDFColorSpaceProtocol

    public init(colorantName: String, alternate: any PDFColorSpaceProtocol) {
        self.colorantName = colorantName
        self.alternate = alternate
    }

    public var numberOfComponents: Int { 1 }
    public var label: String { "Separation (\(colorantName))" }

    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        let t = max(0, min(1, components.first ?? 0))
        let n = max(1, alternate.numberOfComponents)
        let zero = [Float](repeating: 0, count: n)
        let one = [Float](repeating: 1, count: n)
        let full = alternate.toRGB(zero)
        let empty = alternate.toRGB(one)
        return (
            full.0 * (1 - t) + empty.0 * t,
            full.1 * (1 - t) + empty.1 * t,
            full.2 * (1 - t) + empty.2 * t
        )
    }
}

public struct PatternColorSpace: PDFColorSpaceProtocol {
    public let numberOfComponents = 1
    public let label = "Pattern"
    public init() {}
    public func toRGB(_ components: [Float]) -> (Float, Float, Float) {
        (0, 0, 0)
    }
}

/// Color conversion helpers matching Android ARGB packing (`0xAARRGGBB`).
public enum ColorSpaceMath {
    public static func rgb(r: Float, g: Float, b: Float) -> UInt32 {
        let ri = Int((r * 255.0 + 0.001).rounded(.towardZero))
        let gi = Int((g * 255.0 + 0.001).rounded(.towardZero))
        let bi = Int((b * 255.0 + 0.001).rounded(.towardZero))
        let rClamped = UInt32(max(0, min(255, ri)))
        let gClamped = UInt32(max(0, min(255, gi)))
        let bClamped = UInt32(max(0, min(255, bi)))
        return (0xFF << 24) | (rClamped << 16) | (gClamped << 8) | bClamped
    }

    public static func cmyk(c: Float, m: Float, y: Float, k: Float) -> UInt32 {
        rgb(r: (1 - c) * (1 - k), g: (1 - m) * (1 - k), b: (1 - y) * (1 - k))
    }

    public static func fromColorSpace(_ cs: (any PDFColorSpaceProtocol), components: [Float]) -> UInt32? {
        guard !components.isEmpty, components.count == cs.numberOfComponents else { return nil }
        let c = cs.toRGB(components)
        return rgb(r: c.0, g: c.1, b: c.2)
    }

    public static func argbComponents(_ argb: UInt32) -> (a: Float, r: Float, g: Float, b: Float) {
        let a = Float((argb >> 24) & 0xFF) / 255.0
        let r = Float((argb >> 16) & 0xFF) / 255.0
        let g = Float((argb >> 8) & 0xFF) / 255.0
        let b = Float(argb & 0xFF) / 255.0
        return (a, r, g, b)
    }

    public static func argbToHex(_ argb: UInt32) -> String {
        String(format: "#%06X", argb & 0x00FF_FFFF)
    }

    public static func parseHex(_ text: String) -> UInt32? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        return 0xFF00_0000 | v
    }
}
