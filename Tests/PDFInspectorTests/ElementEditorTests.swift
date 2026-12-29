// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import XCTest
@testable import PDFInspectorCore

final class ElementEditorTests: XCTestCase {

    // Ported from ElementEditorTest.translatingPathShiftsBoundsAndWrapsTokens
    func testTranslatingPathShiftsBoundsAndWrapsTokens() throws {
        let session = try PDFDocumentSession(data: buildPathPdf())
        let page = session.pageModel(at: 0)!
        let parsed = ContentStreamEngine.parse(page: page, parser: session.parser)
        let path = parsed.leaves.first(where: { $0.kind == .path })!
        let before = path.bounds!.minX

        let result = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: parsed.tokens,
            node: path,
            request: EditRequest(dx: 10)
        )
        guard case .applied(let tokens) = result else {
            XCTFail("edit should apply")
            return
        }
        let ops = tokens.compactMap(\.opName)
        XCTAssertTrue(ops.contains("q"), "q present")
        XCTAssertTrue(ops.contains("cm"), "cm present")
        XCTAssertTrue(ops.contains("Q"), "Q present")

        let moved = ContentStreamEngine.parse(
            page: session.pageModel(at: 0)!,
            parser: session.parser
        ).leaves.first(where: { $0.kind == .path })!
        XCTAssertEqual(moved.bounds!.minX, before + 10, accuracy: 0.5)
    }

    // Ported from ElementEditorTest.recoloringPathSetsNewFill
    func testRecoloringPathSetsNewFill() throws {
        let session = try PDFDocumentSession(data: buildPathPdf())
        let parsed = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        let path = parsed.leaves.first(where: { $0.kind == .path })!
        let blue: UInt32 = 0xFF0000FF

        let result = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: parsed.tokens,
            node: path,
            request: EditRequest(fillArgb: blue)
        )
        guard case .applied = result else {
            XCTFail("expected applied")
            return
        }
        let recolored = ContentStreamEngine.parse(
            page: session.pageModel(at: 0)!,
            parser: session.parser
        ).leaves.first(where: { $0.kind == .path })!
        XCTAssertEqual(recolored.colorArgb, blue)
    }

    // Ported from ElementEditorTest.colorOnlyEditWrapsWithoutCm
    func testColorOnlyEditWrapsWithoutCm() throws {
        let session = try PDFDocumentSession(data: buildPathPdf())
        let parsed = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        let path = parsed.leaves.first(where: { $0.kind == .path })!
        let green: UInt32 = 0xFF00FF00

        let result = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: parsed.tokens,
            node: path,
            request: EditRequest(fillArgb: green)
        )
        guard case .applied(let tokens) = result else {
            XCTFail("expected applied")
            return
        }
        let ops = tokens.compactMap(\.opName)
        XCTAssertTrue(ops.contains("q"))
        XCTAssertTrue(ops.contains("Q"))
        XCTAssertFalse(ops.contains("cm"), "no cm for color-only")
    }

    // Ported from ElementEditorTest.incrementalSaveReflectsEditOnReload
    func testIncrementalSaveReflectsEditOnReload() throws {
        let session = try PDFDocumentSession(data: buildPathPdf())
        let parsed = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        let path = parsed.leaves.first(where: { $0.kind == .path })!
        _ = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: parsed.tokens,
            node: path,
            request: EditRequest(dx: 10)
        )

        let saved = session.saveIncremental()
        let reloadedSession = try PDFDocumentSession(data: saved)
        let moved = ContentStreamEngine.parse(
            page: reloadedSession.pageModel(at: 0)!,
            parser: reloadedSession.parser
        ).leaves.first(where: { $0.kind == .path })!
        XCTAssertEqual(moved.bounds!.minX, 60, accuracy: 0.5)
    }

    // Ported from ElementEditorTest.twoIncrementalEditsBothSurvive
    func testTwoIncrementalEditsBothSurvive() throws {
        let session = try PDFDocumentSession(data: buildPathPdf())
        var parsed = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        var path = parsed.leaves.first(where: { $0.kind == .path })!
        _ = ElementEditor.editElement(
            document: session, pageIndex: 0, tokens: parsed.tokens, node: path, request: EditRequest(dx: 10)
        )
        parsed = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        path = parsed.leaves.first(where: { $0.kind == .path })!
        _ = ElementEditor.editElement(
            document: session, pageIndex: 0, tokens: parsed.tokens, node: path, request: EditRequest(dy: 5)
        )

        let saved = session.saveIncremental()
        let reloaded = try PDFDocumentSession(data: saved)
        let p = ContentStreamEngine.parse(
            page: reloaded.pageModel(at: 0)!,
            parser: reloaded.parser
        ).leaves.first(where: { $0.kind == .path })!
        XCTAssertEqual(p.bounds!.minX, 60, accuracy: 0.5)
        XCTAssertEqual(p.bounds!.minY, 55, accuracy: 0.5)
    }

    // Ported from ElementEditorTest.blockColorRestatesFillBeforeEachRun
    func testBlockColorRestatesFillBeforeEachRun() throws {
        let tokens: [PDFObject] = [
            .op("BT"),
            .name("F1"), .real(12), .op("Tf"),
            .real(0), .real(0), .real(0), .op("rg"),
            .string(Array("Hi".utf8)), .op("Tj"),
            .op("ET"),
        ]
        let run = DrawNode(
            id: 2, kind: .text, label: "run", detail: "",
            startIndex: 8, endIndex: 9, bounds: nil, colorArgb: 0xFF000000,
            raw: "", children: []
        )
        let block = DrawNode(
            id: 1, kind: .text, label: "block", detail: "",
            startIndex: 0, endIndex: 10, bounds: nil, colorArgb: 0xFF000000,
            raw: "", children: [run]
        )
        let red: UInt32 = 0xFFFF0000
        let result = ElementEditor.rebuild(tokens: tokens, node: block, request: EditRequest(fillArgb: red))
        guard case .applied(let out) = result else {
            XCTFail("expected applied")
            return
        }
        let si = out.firstIndex(where: { if case .string = $0 { return true }; return false })!
        XCTAssertEqual(out[si - 1].opName, "rg")
        XCTAssertEqual(out[si - 4].floatValue!, 1.0, accuracy: 1e-4)
        XCTAssertEqual(out[si - 3].floatValue!, 0.0, accuracy: 1e-4)
        XCTAssertEqual(out[si - 2].floatValue!, 0.0, accuracy: 1e-4)
        XCTAssertEqual(out.first?.opName, "q")
        XCTAssertEqual(out.last?.opName, "Q")
    }

    // Ported from ElementEditorTest.textEditWithoutFontIsRejected
    func testTextEditWithoutFontIsRejected() {
        let tokens: [PDFObject] = [.string(Array("hi".utf8)), .op("Tj")]
        let node = DrawNode(
            id: 1, kind: .text, label: "Text", detail: "",
            startIndex: 0, endIndex: 1, bounds: nil, colorArgb: nil,
            raw: "", children: [], text: "hi", font: nil
        )
        let result = ElementEditor.rebuild(tokens: tokens, node: node, request: EditRequest(newText: "x"))
        guard case .textEncodeFailed = result else {
            XCTFail("missing font should be rejected")
            return
        }
    }

    // Ported from ElementEditorTest.textEditSubstitutesFontAndRestoresOriginal
    func testTextEditSubstitutesFontAndRestoresOriginal() {
        let tokens: [PDFObject] = [
            .name("F1"), .real(12), .op("Tf"),
            .string(Array("Hi".utf8)), .op("Tj"),
        ]
        let run = DrawNode(
            id: 1, kind: .text, label: "Text", detail: "",
            startIndex: 3, endIndex: 4, bounds: nil, colorArgb: nil,
            raw: "", children: [], text: "Hi",
            fontResourceName: "F1", fontSize: 12
        )
        let subFont = PDFFont(baseFontName: "LiberationSans-Regular", resourceName: "FSub")
        let result = ElementEditor.rebuild(
            tokens: tokens,
            node: run,
            request: EditRequest(newText: "Hello"),
            substituteFont: subFont
        )
        guard case .applied(let out) = result else {
            XCTFail("substitution should apply")
            return
        }
        let tfIndices = out.indices.filter { out[$0].opName == "Tf" }
        XCTAssertEqual(tfIndices.count, 3, "original Tf plus switch and restore")
        if let thirdTf = tfIndices.last {
            XCTAssertEqual(out[thirdTf - 2].nameValue, "F1", "original font restored after run")
        }
        if let subTf = tfIndices.count > 1 ? tfIndices[1] : nil {
            XCTAssertEqual(out[subTf - 2].nameValue, "FSub", "substitute font applied")
        }
        XCTAssertTrue(out.contains(where: { $0.opName == "Tj" }), "run still shows text")
    }

    func testCapabilitiesMatrix() {
        let tokens: [PDFObject] = [
            .op("BT"), .name("F1"), .real(12), .op("Tf"),
            .string(Array("Hi".utf8)), .op("Tj"), .op("ET"),
            .real(1), .real(0), .real(0), .real(0), .real(50), .real(50), .op("cm"),
            .real(0), .real(0), .real(10), .real(10), .op("re"),
            .real(1), .real(0), .real(0), .op("rg"), .op("f"),
            .real(0), .real(1), .real(0), .real(0), .real(20), .real(20), .op("cm"),
            .real(0), .real(0), .real(5), .real(5), .op("re"), .op("S"),
        ]
        let run = DrawNode(
            id: 1, kind: .text, label: "run", detail: "",
            startIndex: 4, endIndex: 5, bounds: nil, colorArgb: 0xFF000000,
            raw: "", children: [], text: "Hi"
        )
        let runCaps = ElementEditor.capabilities(tokens: tokens, node: run)
        XCTAssertFalse(runCaps.canGeom)
        XCTAssertTrue(runCaps.canFill)
        XCTAssertFalse(runCaps.canStroke)
        XCTAssertTrue(runCaps.canText)

        let fillPath = DrawNode(
            id: 2, kind: .path, label: "Path fill", detail: "",
            startIndex: 14, endIndex: 19, bounds: Bounds(minX: 50, minY: 50, maxX: 60, maxY: 60),
            colorArgb: 0xFFFF0000, raw: "", children: [], ctm: .identity
        )
        let fillCaps = ElementEditor.capabilities(tokens: tokens, node: fillPath)
        XCTAssertTrue(fillCaps.canGeom)
        XCTAssertTrue(fillCaps.canFill)
        XCTAssertFalse(fillCaps.canStroke)
        XCTAssertFalse(fillCaps.canText)

        let strokePath = DrawNode(
            id: 3, kind: .path, label: "Path stroke", detail: "",
            startIndex: 24, endIndex: 29, bounds: Bounds(minX: 20, minY: 20, maxX: 25, maxY: 25),
            colorArgb: 0xFF00FF00, raw: "", children: [], ctm: .identity
        )
        let strokeCaps = ElementEditor.capabilities(tokens: tokens, node: strokePath)
        XCTAssertTrue(strokeCaps.canGeom)
        XCTAssertFalse(strokeCaps.canFill)
        XCTAssertTrue(strokeCaps.canStroke)
        XCTAssertFalse(strokeCaps.canText)
    }

    func testEndToEndCreateEditSaveAndVerifyWithPDFKit() throws {
        let original = PDFBuilder.buildSinglePage(
            content: "BT /F1 18 Tf 0 0 0 rg 72 700 Td (Original Title) Tj ET\n1 0 0 rg\n60 100 180 90 re f\n",
            resources: "<< /Font << /F1 5 0 R >> >>"
        )
        let session = try PDFDocumentSession(data: original)
        let page0 = session.pageModel(at: 0)!
        let parsed = ContentStreamEngine.parse(page: page0, parser: session.parser)

        let textNode = parsed.leaves.first(where: { $0.kind == .text })!
        let textRun = textNode.children.first!
        let pathNode = parsed.leaves.first(where: { $0.kind == .path })!

        // 1) Recolor path to teal and move +20 X
        let pathEdit = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: parsed.tokens,
            node: pathNode,
            request: EditRequest(dx: 20, dy: 10, fillArgb: 0xFF006B5B)
        )
        guard case .applied = pathEdit else {
            XCTFail("path edit should apply")
            return
        }

        // 2) Retype text run and recolor to blue
        let reparsed1 = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        let runToEdit = reparsed1.leaves.first(where: { $0.kind == .text })!.children.first!
        let textEdit = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: reparsed1.tokens,
            node: runToEdit,
            request: EditRequest(fillArgb: 0xFF0000FF, newText: "Edited Title"),
            substituteFont: PDFFont(baseFontName: "LiberationSans-Regular", resourceName: "FSub"),
            subScale: 1.0
        )
        guard case .applied = textEdit else {
            XCTFail("text edit should apply")
            return
        }

        // 3) Add an extra path and then delete the text block
        let reparsed2 = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        XCTAssertTrue(reparsed2.leaves.contains(where: { $0.kind == .text && ($0.text?.contains("Edited Title") ?? false) }))
        let movedPath = reparsed2.leaves.first(where: { $0.kind == .path })!
        XCTAssertEqual(movedPath.bounds!.minX, 80, accuracy: 0.5)
        XCTAssertEqual(movedPath.colorArgb, 0xFF006B5B)

        let block = reparsed2.leaves.first(where: { $0.kind == .text })!
        _ = ElementEditor.deleteRange(
            document: session,
            pageIndex: 0,
            tokens: reparsed2.tokens,
            start: block.startIndex,
            end: block.endIndex
        )

        let savedData = session.saveFull()
        // 4) Re-parse with PDFKit
        let pdfKitInfo = PDFRenderingEngine.inspectWithPDFKit(savedData)
        XCTAssertNotNil(pdfKitInfo, "saved PDF must be valid for PDFKit")
        XCTAssertEqual(pdfKitInfo?.pageCount, 1)

        // 5) Re-parse with our pure-Swift PDFParser + ContentStreamEngine
        let reloaded = try PDFDocumentSession(data: savedData)
        let reparsedFinal = ContentStreamEngine.parse(page: reloaded.pageModel(at: 0)!, parser: reloaded.parser)
        XCTAssertFalse(reparsedFinal.leaves.contains(where: { $0.kind == .text }), "deleted text should stay deleted")
        XCTAssertTrue(reparsedFinal.leaves.contains(where: { $0.kind == .path && $0.colorArgb == 0xFF006B5B }))

        // 6) Render with CoreGraphics and sample pixel color
        let cgImage = PDFRenderingEngine.renderPage(pdfData: savedData, pageIndex: 0)
        XCTAssertNotNil(cgImage)
        if let cgImage {
            let sampled = PDFRenderingEngine.samplePixelColor(from: cgImage, x: Float(cgImage.width) * 0.25, y: Float(cgImage.height) * 0.82)
            XCTAssertNotNil(sampled)
        }
    }

    private func buildPathPdf() -> Data {
        PDFBuilder.buildSinglePage(
            content: "1 0 0 rg\n50 50 200 100 re f\n",
            resources: "<< >>"
        )
    }
}
