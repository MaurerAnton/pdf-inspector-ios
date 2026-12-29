// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import XCTest
@testable import PDFInspectorCore

final class AffineTests: XCTestCase {

    // Ported from AffineTest.wrapperMatrixMovesInPageSpace
    func testWrapperMatrixMovesInPageSpace() {
        let m = Affine.translate(tx: 100, ty: 200)
        let t = Affine.translate(tx: 10, ty: 0)
        let c = m.then(t).then(m.inverse()!)
        let ctm = c.then(m)
        XCTAssertEqual(ctm.mapX(0, 0), 110, accuracy: 1e-3)
        XCTAssertEqual(ctm.mapY(0, 0), 200, accuracy: 1e-3)
    }

    // Ported from AffineTest.inverseRoundTrips
    func testInverseRoundTrips() {
        let m = Affine(2, 0, 0, 3, 10, 20)
        let id = m.then(m.inverse()!)
        XCTAssertEqual(id.a, 1, accuracy: 1e-4)
        XCTAssertEqual(id.b, 0, accuracy: 1e-4)
        XCTAssertEqual(id.c, 0, accuracy: 1e-4)
        XCTAssertEqual(id.d, 1, accuracy: 1e-4)
        XCTAssertEqual(id.e, 0, accuracy: 1e-3)
        XCTAssertEqual(id.f, 0, accuracy: 1e-3)
    }

    // Ported from AffineTest.scaleAboutKeepsAnchorFixed
    func testScaleAboutKeepsAnchorFixed() {
        let t = Affine.scaleAbout(sx: 2, sy: 2, ax: 50, ay: 60)
        XCTAssertEqual(t.mapX(50, 60), 50, accuracy: 1e-3)
        XCTAssertEqual(t.mapY(50, 60), 60, accuracy: 1e-3)
        XCTAssertEqual(t.mapX(60, 60), 70, accuracy: 1e-3)
    }

    // Ported from AffineTest.degenerateInverseIsNull
    func testDegenerateInverseIsNull() {
        XCTAssertNil(Affine(0, 0, 0, 0, 5, 5).inverse())
    }

    func testTranslateAndScaleComposition() {
        let m = Affine.translate(tx: 10, ty: 20).then(Affine.scale(sx: 2, sy: 3))
        XCTAssertEqual(m.mapX(5, 4), 20, accuracy: 1e-4)
        XCTAssertEqual(m.mapY(5, 4), 72, accuracy: 1e-4)
    }

    func testBoundsIncludesPointsAndSubBounds() {
        let b = Bounds.empty()
        XCTAssertFalse(b.isValid)
        b.include(x: 10, y: 20)
        b.include(x: 50, y: 80)
        XCTAssertTrue(b.isValid)
        XCTAssertEqual(b.width, 40, accuracy: 1e-4)
        XCTAssertEqual(b.height, 60, accuracy: 1e-4)
        XCTAssertEqual(b.centerX, 30, accuracy: 1e-4)
        XCTAssertEqual(b.centerY, 50, accuracy: 1e-4)

        let other = Bounds(minX: -5, minY: 40, maxX: 20, maxY: 90)
        b.includeBounds(other)
        XCTAssertEqual(b.minX, -5, accuracy: 1e-4)
        XCTAssertEqual(b.minY, 20, accuracy: 1e-4)
        XCTAssertEqual(b.maxX, 50, accuracy: 1e-4)
        XCTAssertEqual(b.maxY, 90, accuracy: 1e-4)
    }

    func testPageTransformMapsZeroAndRotatedPages() {
        let crop = Bounds(minX: 0, minY: 0, maxX: 612, maxY: 792)
        let t0 = PageTransform(cropBox: crop, rotation: 0, scale: 2.0)
        let r = t0.toRect(Bounds(minX: 50, minY: 50, maxX: 250, maxY: 150))
        XCTAssertEqual(r.left, 100, accuracy: 0.5)
        XCTAssertEqual(r.top, (792 - 150) * 2, accuracy: 0.5)
        XCTAssertEqual(r.right, 500, accuracy: 0.5)
        XCTAssertEqual(r.bottom, (792 - 50) * 2, accuracy: 0.5)

        let t90 = PageTransform(cropBox: crop, rotation: 90, scale: 2.0)
        let size90 = t90.pixelSize
        XCTAssertEqual(size90.width, 792 * 2)
        XCTAssertEqual(size90.height, 612 * 2)
        let r90 = t90.toRect(Bounds(minX: 10, minY: 20, maxX: 30, maxY: 40))
        XCTAssertTrue(r90.width > 0 && r90.height > 0)
    }
}
