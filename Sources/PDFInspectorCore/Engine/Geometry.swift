// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation
import CoreGraphics

/// 2D affine transform matching a PDF matrix `[a b c d e f]` in row-vector convention.
public struct Affine: Equatable, Sendable {
    public var a: Float
    public var b: Float
    public var c: Float
    public var d: Float
    public var e: Float
    public var f: Float

    public init(_ a: Float, _ b: Float, _ c: Float, _ d: Float, _ e: Float, _ f: Float) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.e = e
        self.f = f
    }

    /// Result `R` such that `p * R == p * this * other` (apply `this`, then `other`).
    public func then(_ o: Affine) -> Affine {
        Affine(
            a * o.a + b * o.c,
            a * o.b + b * o.d,
            c * o.a + d * o.c,
            c * o.b + d * o.d,
            e * o.a + f * o.c + o.e,
            e * o.b + f * o.d + o.f
        )
    }

    public func mapX(_ x: Float, _ y: Float) -> Float {
        a * x + c * y + e
    }

    public func mapY(_ x: Float, _ y: Float) -> Float {
        b * x + d * y + f
    }

    public func mapPoint(_ x: Float, _ y: Float) -> (Float, Float) {
        (mapX(x, y), mapY(x, y))
    }

    /// Inverse of the affine, or `nil` when the linear part is degenerate.
    public func inverse() -> Affine? {
        let det = a * d - b * c
        if abs(det) < 1e-6 { return nil }
        let ia = d / det
        let ib = -b / det
        let ic = -c / det
        let id = a / det
        return Affine(ia, ib, ic, id, -(e * ia + f * ic), -(e * ib + f * id))
    }

    public var isIdentity: Bool {
        abs(a - 1) < 1e-6 && abs(b) < 1e-6 && abs(c) < 1e-6 &&
        abs(d - 1) < 1e-6 && abs(e) < 1e-6 && abs(f) < 1e-6
    }

    public var cgAffineTransform: CGAffineTransform {
        CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f))
    }

    public static let identity = Affine(1, 0, 0, 1, 0, 0)

    public static func translate(tx: Float, ty: Float) -> Affine {
        Affine(1, 0, 0, 1, tx, ty)
    }

    public static func scale(sx: Float, sy: Float) -> Affine {
        Affine(sx, 0, 0, sy, 0, 0)
    }

    public static func rotate(radians: Float) -> Affine {
        let c = cos(radians)
        let s = sin(radians)
        return Affine(c, s, -s, c, 0, 0)
    }

    /// Page-space transform that scales about an anchor, keeping it fixed.
    public static func scaleAbout(sx: Float, sy: Float, ax: Float, ay: Float) -> Affine {
        translate(tx: -ax, ty: -ay).then(scale(sx: sx, sy: sy)).then(translate(tx: ax, ty: ay))
    }
}

/// Axis-aligned bounds in PDF user space (`y` grows upward).
public final class Bounds: Equatable, @unchecked Sendable {
    public var minX: Float
    public var minY: Float
    public var maxX: Float
    public var maxY: Float

    public init(minX: Float, minY: Float, maxX: Float, maxY: Float) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public var width: Float { maxX - minX }
    public var height: Float { maxY - minY }
    public var isValid: Bool { maxX >= minX && maxY >= minY }
    public var centerX: Float { (minX + maxX) * 0.5 }
    public var centerY: Float { (minY + maxY) * 0.5 }

    public func include(x: Float, y: Float) {
        if x < minX { minX = x }
        if y < minY { minY = y }
        if x > maxX { maxX = x }
        if y > maxY { maxY = y }
    }

    public func includeBounds(_ o: Bounds) {
        include(x: o.minX, y: o.minY)
        include(x: o.maxX, y: o.maxY)
    }

    public func contains(x: Float, y: Float) -> Bool {
        x >= minX && x <= maxX && y >= minY && y <= maxY
    }

    public func intersects(_ other: Bounds) -> Bool {
        minX <= other.maxX && maxX >= other.minX && minY <= other.maxY && maxY >= other.minY
    }

    public func copy() -> Bounds {
        Bounds(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    public static func empty() -> Bounds {
        Bounds(minX: Float.greatestFiniteMagnitude, minY: Float.greatestFiniteMagnitude,
               maxX: -Float.greatestFiniteMagnitude, maxY: -Float.greatestFiniteMagnitude)
    }

    public static func == (lhs: Bounds, rhs: Bounds) -> Bool {
        lhs.minX == rhs.minX && lhs.minY == rhs.minY &&
        lhs.maxX == rhs.maxX && lhs.maxY == rhs.maxY
    }
}

/// Lightweight float rectangle used by `PageTransform` and canvas hit-testing.
public struct RectF: Equatable, Sendable {
    public var left: Float
    public var top: Float
    public var right: Float
    public var bottom: Float

    public init(left: Float, top: Float, right: Float, bottom: Float) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var width: Float { right - left }
    public var height: Float { bottom - top }
    public var midX: Float { (left + right) * 0.5 }
    public var midY: Float { (top + bottom) * 0.5 }

    public func contains(x: Float, y: Float) -> Bool {
        x >= left && x <= right && y >= top && y <= bottom
    }

    public func contains(point: CGPoint) -> Bool {
        contains(x: Float(point.x), y: Float(point.y))
    }

    public var cgRect: CGRect {
        CGRect(x: CGFloat(left), y: CGFloat(top), width: CGFloat(width), height: CGFloat(height))
    }

    public static let zero = RectF(left: 0, top: 0, right: 0, bottom: 0)
}
