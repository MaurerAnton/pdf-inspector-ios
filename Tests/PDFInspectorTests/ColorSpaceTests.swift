// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import XCTest
@testable import PDFInspectorCore

final class ColorSpaceTests: XCTestCase {

    // Ported from ColorSpaceTest.deviceRgbViaScnResolvesToRed
    func testDeviceRgbViaScnResolvesToRed() throws {
        let pdf = PDFBuilder.buildSinglePage(
            content: "/DeviceRGB cs 1 0 0 scn\n50 50 200 100 re\nf\n",
            resources: "<< >>"
        )
        let parser = try PDFParser(data: pdf)
        let page = parser.loadPage(0)!
        let parsed = ContentStreamEngine.parse(page: page, parser: parser)
        let path = parsed.leaves.first(where: { $0.kind == .path })
        XCTAssertNotNil(path)
        XCTAssertEqual(path?.colorArgb, 0xFFFF0000)
        XCTAssertEqual(path?.colorSpace, "RGB")
    }

    // Ported from ColorSpaceTest.cmykFillReportsCmykModel
    func testCmykFillReportsCmykModel() throws {
        let pdf = PDFBuilder.buildSinglePage(
            content: "0 1 1 0 k\n50 50 200 100 re\nf\n",
            resources: "<< >>"
        )
        let parser = try PDFParser(data: pdf)
        let page = parser.loadPage(0)!
        let parsed = ContentStreamEngine.parse(page: page, parser: parser)
        let path = parsed.leaves.first(where: { $0.kind == .path })
        XCTAssertEqual(path?.colorSpace, "CMYK")
        XCTAssertEqual(path?.colorArgb, 0xFFFF0000)
    }

    func testDeviceGrayAndRgbConversions() {
        let gray = DeviceGrayColorSpace()
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(gray, components: [0.5]), 0xFF7F7F7F)
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(gray, components: [0.0]), 0xFF000000)
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(gray, components: [1.0]), 0xFFFFFFFF)
        XCTAssertNil(ColorSpaceMath.fromColorSpace(gray, components: [0.1, 0.2]))

        let rgb = DeviceRGBColorSpace()
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(rgb, components: [0, 0, 1]), 0xFF0000FF)
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(rgb, components: [0, 1, 0]), 0xFF00FF00)
    }

    func testCmykMath() {
        XCTAssertEqual(ColorSpaceMath.cmyk(c: 0, m: 0, y: 0, k: 0), 0xFFFFFFFF)
        XCTAssertEqual(ColorSpaceMath.cmyk(c: 0, m: 0, y: 0, k: 1), 0xFF000000)
        let cyan = ColorSpaceMath.cmyk(c: 1, m: 0, y: 0, k: 0)
        XCTAssertEqual((cyan >> 16) & 0xFF, 0)
        XCTAssertEqual((cyan >> 8) & 0xFF, 255)
        XCTAssertEqual(cyan & 0xFF, 255)
    }

    func testIndexedColorSpaceLookup() {
        let base = DeviceRGBColorSpace()
        let lookup: [UInt8] = [255, 0, 0, 0, 255, 0, 0, 0, 255]
        let indexed = IndexedColorSpace(base: base, hival: 2, lookup: lookup)
        XCTAssertEqual(indexed.numberOfComponents, 1)
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(indexed, components: [0]), 0xFFFF0000)
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(indexed, components: [1]), 0xFF00FF00)
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(indexed, components: [2]), 0xFF0000FF)
    }

    func testICCBasedAndSeparationFallbacks() {
        let icc4 = ICCBasedColorSpace(numberOfComponents: 4, alternate: DeviceCMYKColorSpace(), profileName: "CoatedFOGRA39")
        XCTAssertEqual(icc4.label, "ICCBased (CoatedFOGRA39)")
        XCTAssertEqual(ColorSpaceMath.fromColorSpace(icc4, components: [0, 1, 1, 0]), 0xFFFF0000)

        let sep = SeparationColorSpace(colorantName: "SpotRed", alternate: DeviceRGBColorSpace())
        XCTAssertEqual(sep.label, "Separation (SpotRed)")
        let full = ColorSpaceMath.fromColorSpace(sep, components: [1.0])
        XCTAssertEqual(full, 0xFFFFFFFF)
    }

    func testHexFormattingAndParsing() {
        XCTAssertEqual(ColorSpaceMath.argbToHex(0xFFFF0000), "#FF0000")
        XCTAssertEqual(ColorSpaceMath.argbToHex(0xFF006B5B), "#006B5B")
        XCTAssertEqual(ColorSpaceMath.parseHex("#00FF88"), 0xFF00FF88)
        XCTAssertEqual(ColorSpaceMath.parseHex("123456"), 0xFF123456)
        XCTAssertNil(ColorSpaceMath.parseHex("#12345"))
        XCTAssertNil(ColorSpaceMath.parseHex("ZZZZZZ"))
    }
}
