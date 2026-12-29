// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import XCTest
@testable import PDFInspectorCore

final class FontCatalogTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("font-catalog-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func testAutoMatchAliasesMetricCompatibleFonts() {
        let catalog = FontCatalog(customDirectory: tempDir)

        let arialBold = PDFFont(
            baseFontName: "Arial-BoldMT",
            fontDescriptor: PDFFontDescriptor(fontName: "ABCDEF+Arial-BoldMT", isForceBold: true, fontWeight: 700)
        )
        XCTAssertEqual(catalog.autoMatchId(original: arialBold), "bundled:LiberationSans-Bold")
        XCTAssertEqual(catalog.confidentMatchId(original: arialBold), "bundled:LiberationSans-Bold")

        let timesItalic = PDFFont(
            baseFontName: "Times-Italic",
            fontDescriptor: PDFFontDescriptor(fontName: "TimesNewRomanPS-ItalicMT", isItalic: true, italicAngle: -12)
        )
        XCTAssertEqual(catalog.autoMatchId(original: timesItalic), "bundled:LiberationSerif-Italic")

        let courier = PDFFont(
            baseFontName: "Courier",
            fontDescriptor: PDFFontDescriptor(fontName: "CourierNewPSMT", isFixedPitch: true)
        )
        XCTAssertEqual(catalog.autoMatchId(original: courier), "bundled:LiberationMono-Regular")

        let calibri = PDFFont(
            baseFontName: "Calibri",
            fontDescriptor: PDFFontDescriptor(fontName: "Calibri-Regular")
        )
        XCTAssertEqual(catalog.autoMatchId(original: calibri), "bundled:Carlito-Regular")
    }

    func testAutoMatchComputerModernAndLatinModern() {
        let catalog = FontCatalog(customDirectory: tempDir)
        let cmbx = PDFFont(
            baseFontName: "CMBX12",
            fontDescriptor: PDFFontDescriptor(fontName: "ABCDEF+CMBX12", isForceBold: true, fontWeight: 700)
        )
        XCTAssertEqual(catalog.autoMatchId(original: cmbx), "bundled:LatinModernRoman-Bold")
        let explain = catalog.explainMatch(original: cmbx)
        XCTAssertEqual(explain.step, "tex")
        XCTAssertTrue(explain.confident)
        XCTAssertEqual(explain.original, "CMBX12")
    }

    func testWidthMatchAndWidthScale() {
        let catalog = FontCatalog(customDirectory: tempDir)
        let customSerif = PDFFont(
            baseFontName: "CustomUnknownSerif",
            fontDescriptor: PDFFontDescriptor(fontName: "CustomUnknownSerif", fontWeight: 400, isSerif: true)
        )
        let matchId = catalog.autoMatchId(original: customSerif)
        XCTAssertEqual(matchId, "bundled:LiberationSerif-Regular")
        let scale = catalog.widthScale(original: customSerif, id: matchId!)
        XCTAssertGreaterThanOrEqual(scale, 0.5)
        XCTAssertLessThanOrEqual(scale, 2.0)
        let explain = catalog.explainMatch(original: customSerif)
        XCTAssertEqual(explain.step, "width")
        XCTAssertNotNil(explain.detail)
    }

    func testPanoseFallbackWhenNameHasNoHint() {
        let catalog = FontCatalog(customDirectory: tempDir)
        let panose = PDFPanoseClassification(familyKind: 2, serifStyle: 3, weight: 5, proportion: 9)
        let unknown = PDFFont(
            baseFontName: "XYZFont",
            fontDescriptor: PDFFontDescriptor(fontName: "XYZFont", panose: panose)
        )
        let explain = catalog.explainMatch(original: unknown)
        XCTAssertEqual(explain.step, "panose")
        XCTAssertFalse(explain.confident)
        XCTAssertEqual(explain.match, "LatinModernMono-Regular")
    }

    func testCatalogOptionsAndCustomImport() throws {
        let catalog = FontCatalog(customDirectory: tempDir)
        let initial = catalog.options()
        XCTAssertGreaterThan(initial.count, 40)
        XCTAssertTrue(initial.contains(where: { $0.source == .bundled }))
        XCTAssertTrue(initial.contains(where: { $0.source == .system }))

        let srcFile = tempDir.appendingPathComponent("My_Custom-Font.ttf")
        try Data([0x00, 0x01, 0x00, 0x00, 0xDE, 0xAD]).write(to: srcFile)
        // Import under separate staging dir so it copies cleanly.
        let stage = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).ttf")
        try Data([0x00, 0x01, 0x00, 0x00, 0xBE, 0xEF]).write(to: stage)
        defer { try? FileManager.default.removeItem(at: stage) }

        XCTAssertTrue(catalog.importFont(from: stage))
        let after = catalog.options()
        XCTAssertTrue(after.contains(where: { $0.source == .custom && $0.displayName.contains("Import") }))
        XCTAssertNotNil(catalog.resolve("custom:\(stage.lastPathComponent)"))
    }

    func testFontEncodingAndDecoding() throws {
        let font = PDFFont.helvetica
        let encoded = try font.encode("Hello PDF")
        XCTAssertEqual(encoded, Array("Hello PDF".utf8))
        let decoded = font.decodeBytes(encoded, fontSize: 12)
        XCTAssertEqual(decoded.text, "Hello PDF")
        XCTAssertGreaterThan(decoded.width, 0)

        XCTAssertThrowsError(try font.encode("Hello 🌍"))
    }
}
