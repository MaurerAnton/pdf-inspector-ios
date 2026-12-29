// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation
import CoreGraphics
import UIKit
import PDFKit

/// Maps PDF user-space bounds onto the rendered page bitmap (pixels).
/// Rotation 0 is exact; 90/180/270 are best-effort and match upstream's `PageTransform`.
public struct PageTransform: Equatable, Sendable {
    public let cropX: Float
    public let cropY: Float
    public let cropW: Float
    public let cropH: Float
    public let rotation: Int
    public let scale: Float

    public init(cropX: Float, cropY: Float, cropW: Float, cropH: Float, rotation: Int, scale: Float) {
        self.cropX = cropX
        self.cropY = cropY
        self.cropW = cropW
        self.cropH = cropH
        self.rotation = rotation
        self.scale = scale
    }

    public init(cropBox: Bounds, rotation: Int, scale: Float) {
        self.cropX = cropBox.minX
        self.cropY = cropBox.minY
        self.cropW = cropBox.width
        self.cropH = cropBox.height
        self.rotation = rotation
        self.scale = scale
    }

    /// Computes the rendered pixel dimensions for a page's crop box and rotation.
    public var pixelSize: (width: Int, height: Int) {
        let rot = ((rotation % 360) + 360) % 360
        let baseW = Int((cropW * scale).rounded())
        let baseH = Int((cropH * scale).rounded())
        if rot == 90 || rot == 270 {
            return (max(1, baseH), max(1, baseW))
        }
        return (max(1, baseW), max(1, baseH))
    }

    public func toRect(_ b: Bounds) -> RectF {
        let xs: [Float] = [b.minX, b.maxX, b.maxX, b.minX]
        let ys: [Float] = [b.minY, b.minY, b.maxY, b.maxY]
        var left = Float.greatestFiniteMagnitude
        var top = Float.greatestFiniteMagnitude
        var right = -Float.greatestFiniteMagnitude
        var bottom = -Float.greatestFiniteMagnitude
        let rot = ((rotation % 360) + 360) % 360
        for i in 0..<4 {
            let u = xs[i] - cropX
            let v = ys[i] - cropY
            let dx: Float
            let dy: Float
            switch rot {
            case 90:
                dx = v
                dy = u
            case 180:
                dx = cropW - u
                dy = v
            case 270:
                dx = cropH - v
                dy = cropW - u
            default:
                dx = u
                dy = cropH - v
            }
            let bx = dx * scale
            let by = dy * scale
            if bx < left { left = bx }
            if by < top { top = by }
            if bx > right { right = bx }
            if by > bottom { bottom = by }
        }
        return RectF(left: left, top: top, right: right, bottom: bottom)
    }
}

/// CoreGraphics-backed PDF rasterizer used for crisp base rendering, zoomed tiles,
/// pixel color sampling, and edited document rendering.
public enum PDFRenderingEngine {
    public static let defaultRenderDPI: Float = 144.0
    public static let maxTilePixels: Int = 4096

    /// Renders a single PDF page into an opaque white-backed RGBA bitmap via CoreGraphics.
    public static func renderPage(
        pdfData: Data,
        pageIndex: Int,
        dpi: Float = defaultRenderDPI
    ) -> CGImage? {
        guard let provider = CGDataProvider(data: pdfData as CFData),
              let cgDoc = CGPDFDocument(provider),
              pageIndex >= 0,
              pageIndex + 1 <= cgDoc.numberOfPages,
              let page = cgDoc.page(at: pageIndex + 1) else {
            return nil
        }

        let box = page.getBoxRect(.cropBox)
        let rotation = ((page.rotationAngle % 360) + 360) % 360
        let scale = CGFloat(dpi / 72.0)
        let w = Int((box.width * scale).rounded())
        let h = Int((box.height * scale).rounded())
        let pxW = (rotation == 90 || rotation == 270) ? h : w
        let pxH = (rotation == 90 || rotation == 270) ? w : h
        return drawPage(page, width: max(1, pxW), height: max(1, pxH)) { ctx, rect in
            ctx.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
            ctx.drawPDFPage(page)
        }
    }

    /// Crisp re-render of just a visible page-point region (top-left origin, y-down) at high zoom.
    public static func renderRegion(
        pdfData: Data,
        pageIndex: Int,
        left: Float,
        top: Float,
        right: Float,
        bottom: Float,
        outWidth: Int,
        outHeight: Int
    ) -> CGImage? {
        guard let provider = CGDataProvider(data: pdfData as CFData),
              let cgDoc = CGPDFDocument(provider),
              pageIndex >= 0,
              pageIndex + 1 <= cgDoc.numberOfPages,
              let page = cgDoc.page(at: pageIndex + 1) else {
            return nil
        }
        let box = page.getBoxRect(.cropBox)
        let rotation = ((page.rotationAngle % 360) + 360) % 360
        guard rotation == 0 else { return nil }

        let bw = right - left
        let bh = bottom - top
        guard bw >= 1 && bh >= 1 else { return nil }

        let w = max(1, min(maxTilePixels, outWidth))
        let h = max(1, min(maxTilePixels, outHeight))

        return drawPage(page, width: w, height: h) { ctx, _ in
            let sx = CGFloat(w) / CGFloat(bw)
            let sy = CGFloat(h) / CGFloat(bh)
            ctx.translateBy(x: -(CGFloat(left) + box.origin.x), y: -(CGFloat(box.height) - CGFloat(bottom) + box.origin.y))
            ctx.scaleBy(x: sx, y: sy)
            ctx.drawPDFPage(page)
        }
    }

    private static func drawPage(
        _ page: CGPDFPage,
        width: Int,
        height: Int,
        draw: (CGContext, CGRect) -> Void
    ) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(rect)
        ctx.saveGState()
        draw(ctx, rect)
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// Reads the ARGB color at (x, y) from a rendered page CGImage.
    public static func samplePixelColor(from image: CGImage, x: Float, y: Float) -> UInt32? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }
        let cx = max(0, min(w - 1, Int(x)))
        let cy = max(0, min(h - 1, Int(y)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: CGFloat(-cx), y: CGFloat(-(h - 1 - cy)), width: CGFloat(w), height: CGFloat(h)))
        let a = pixel[3]
        guard a > 0 else { return nil }
        return (0xFF << 24) | (UInt32(pixel[0]) << 16) | (UInt32(pixel[1]) << 8) | UInt32(pixel[2])
    }

    /// Samples true paint colors for PATH and IMAGE leaves from the rendered page bitmap.
    /// Text leaves keep their parsed color because glyph centers are typically background.
    public static func sampleLeafColors(
        image: CGImage,
        leaves: [DrawNode],
        transform: PageTransform
    ) -> [Int: UInt32] {
        var map: [Int: UInt32] = [:]
        for leaf in leaves {
            guard leaf.kind == .path || leaf.kind == .image, let bounds = leaf.bounds else { continue }
            let r = transform.toRect(bounds)
            let cx = r.midX
            let cy = r.midY
            if let argb = samplePixelColor(from: image, x: cx, y: cy) {
                map[leaf.id] = argb
            }
        }
        return map
    }

    /// Generates a standards-compliant PDF appearance stream from the edited `ParsedPage`
    /// so CoreGraphics/PDFKit rendering reflects edits, deletions, and recolors.
    public static func renderOverlayContentStream(page: ParsedPage, originX: Float, originY: Float) -> Data? {
        var ops: [String] = []
        renderNodeList(page.root.children, into: &ops, originX: originX, originY: originY)
        return ops.joined(separator: "\n").data(using: .utf8)
    }

    private static func renderNodeList(_ nodes: [DrawNode], into ops: inout [String], originX: Float, originY: Float) {
        for node in nodes {
            switch node.kind {
            case .group:
                renderNodeList(node.children, into: &ops, originX: originX, originY: originY)
            case .text:
                if !node.children.isEmpty {
                    renderNodeList(node.children, into: &ops, originX: originX, originY: originY)
                } else if let bounds = node.bounds, let text = node.text {
                    let color = node.colorArgb ?? 0xFF000000
                    let r = Float((color >> 16) & 0xFF) / 255.0
                    let g = Float((color >> 8) & 0xFF) / 255.0
                    let b = Float(color & 0xFF) / 255.0
                    let size = max(6, node.fontSize > 0 ? node.fontSize : bounds.height * 1.2)
                    ops.append(String(format: "%.3f %.3f %.3f rg", r, g, b))
                    ops.append("BT")
                    ops.append("/F1 \(PDFObject.formatNumber(size)) Tf")
                    ops.append("\(PDFObject.formatNumber(bounds.minX - originX)) \(PDFObject.formatNumber(bounds.minY - originY)) Td")
                    ops.append("\(PDFObject.serializeLiteralString(Array(text.utf8))) Tj")
                    ops.append("ET")
                }
            case .path:
                if let b = node.bounds {
                    let x0 = b.minX - originX
                    let y0 = b.minY - originY
                    if let c = node.colorArgb {
                        let r = Float((c >> 16) & 0xFF) / 255.0
                        let g = Float((c >> 8) & 0xFF) / 255.0
                        let bl = Float(c & 0xFF) / 255.0
                        ops.append(String(format: "%.3f %.3f %.3f rg", r, g, bl))
                        ops.append(String(format: "%.3f %.3f %.3f RG", r, g, bl))
                    }
                    ops.append(String(format: "%.3f %.3f %.3f %.3f re", x0, y0, b.width, b.height))
                    if node.label.contains("stroke") {
                        ops.append("S")
                    } else if node.label.contains("fill+stroke") {
                        ops.append("B")
                    } else {
                        ops.append("f")
                    }
                }
            case .image:
                break
            }
        }
    }

    /// Parses a saved PDF using Apple's PDFKit to confirm structural readability and page count.
    public static func inspectWithPDFKit(_ data: Data) -> (pageCount: Int, firstPageText: String)? {
        guard let doc = PDFDocument(data: data), doc.pageCount > 0 else { return nil }
        let text = doc.page(at: 0)?.string ?? ""
        return (doc.pageCount, text)
    }
}
