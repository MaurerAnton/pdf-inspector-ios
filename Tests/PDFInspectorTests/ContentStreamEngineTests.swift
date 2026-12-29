// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import XCTest
@testable import PDFInspectorCore

final class ContentStreamEngineTests: XCTestCase {

    // Ported from ContentStreamEngineTest.parsesTextImageAndPath
    func testParsesTextImageAndPath() throws {
        let pdf = buildSamplePdf()
        let parser = try PDFParser(data: pdf)
        let page = parser.loadPage(0)!
        let parsed = ContentStreamEngine.parse(page: page, parser: parser)

        let kinds = parsed.leaves.map(\.kind)
        XCTAssertTrue(kinds.contains(.text), "expected a text node")
        XCTAssertTrue(kinds.contains(.path), "expected a path node")

        let text = parsed.leaves.first(where: { $0.kind == .text })!
        XCTAssertTrue(text.label.contains("Hello World"), "text label should carry preview")
        XCTAssertLessThanOrEqual(text.startIndex, text.endIndex, "token range should be ordered")
        XCTAssertNotNil(text.bounds, "text should have bounds")
    }

    // Ported from ContentStreamEngineTest.deletingTextRewritesTheStream
    func testDeletingTextRewritesTheStream() throws {
        let pdf = buildSamplePdf()
        let session = try PDFDocumentSession(data: pdf)
        let page = session.pageModel(at: 0)!
        let parsed = ContentStreamEngine.parse(page: page, parser: session.parser)
        let text = parsed.leaves.first(where: { $0.kind == .text })!

        let kept = ElementEditor.deleteRange(
            document: session,
            pageIndex: 0,
            tokens: parsed.tokens,
            start: text.startIndex,
            end: text.endIndex
        )
        XCTAssertLessThan(kept.count, parsed.tokens.count, "tokens should shrink")

        let updatedPage = session.pageModel(at: 0)!
        let reparsed = ContentStreamEngine.parse(page: updatedPage, parser: session.parser)
        let stillThere = reparsed.leaves.contains { $0.kind == .text && $0.label.contains("Hello World") }
        XCTAssertFalse(stillThere, "deleted text should be gone after re-parse")
        XCTAssertTrue(reparsed.leaves.contains(where: { $0.kind == .path }), "the path should survive")
    }

    // Ported from ContentStreamEngineTest.textRunCarriesFontResourceAndSize
    func testTextRunCarriesFontResourceAndSize() throws {
        let pdf = buildSamplePdf()
        let parser = try PDFParser(data: pdf)
        let page = parser.loadPage(0)!
        let parsed = ContentStreamEngine.parse(page: page, parser: parser)
        let textObj = parsed.leaves.first(where: { $0.kind == .text })!
        let run = textObj.children.first(where: { $0.kind == .text })!
        XCTAssertEqual(run.fontResourceName, "F1")
        XCTAssertEqual(run.fontSize, 24, accuracy: 1e-4)
    }

    func testFlateCompressDecompressRoundTrip() throws {
        let raw = Array(String(repeating: "BT /F1 18 Tf (Compressed PDF stream test 12345) Tj ET\n", count: 20).utf8)
        let compressed = try Flate.encode(raw)
        XCTAssertLessThan(compressed.count, raw.count)
        let restored = try Flate.decode(compressed)
        XCTAssertEqual(restored, raw)
    }

    func testASCIIHexAndASCII85Decoding() {
        XCTAssertEqual(Flate.decodeASCIIHex(Array("48656C6C6F>".utf8)), Array("Hello".utf8))
        XCTAssertEqual(Flate.decodeASCII85(Array("87cURD]i,\"Ebo80~>".utf8)), Array("Hello World!".utf8))
    }

    func testGraphicsStateGroupsAndCTMTransform() {
        let content = """
        q
        1 0 0 1 100 50 cm
        0 0 1 rg
        10 20 40 30 re f
        Q
        0 1 0 rg
        40 40 20 20 re f
        """
        let parsed = ContentStreamEngine.parse(content: content)
        XCTAssertEqual(parsed.leaves.count, 2)
        let first = parsed.leaves[0]
        XCTAssertEqual(first.bounds!.minX, 110, accuracy: 0.01)
        XCTAssertEqual(first.bounds!.minY, 70, accuracy: 0.01)
        XCTAssertEqual(first.colorArgb, 0xFF0000FF)
        let second = parsed.leaves[1]
        XCTAssertEqual(second.bounds!.minX, 40, accuracy: 0.01)
        XCTAssertEqual(second.bounds!.minY, 40, accuracy: 0.01)
        XCTAssertEqual(second.colorArgb, 0xFF00FF00)
        XCTAssertTrue(parsed.leaves.count == 2)
        let group = parsed.root.children.first(where: { $0.kind == .group })
        XCTAssertNotNil(group)
        XCTAssertEqual(group?.children.count, 1)
    }

    func testTJArrayWithKernAndQuoteOperators() {
        let content = """
        BT
        /F1 12 Tf
        10 10 Td
        [(Hello) -300 (World)] TJ
        0 -14 Td
        (Next line) '
        ET
        """
        let parsed = ContentStreamEngine.parse(content: content)
        XCTAssertEqual(parsed.leaves.count, 1)
        let block = parsed.leaves[0]
        XCTAssertEqual(block.kind, .text)
        XCTAssertEqual(block.children.count, 2)
        XCTAssertEqual(block.children[0].text, "Hello World")
        XCTAssertEqual(block.children[1].text, "Next line")
    }

    func testPathOperatorsCurveAndStroke() {
        let content = """
        0 0 0 RG
        2 w
        10 10 m
        50 10 l
        60 30 80 40 100 60 c
        20 80 40 90 v
        10 90 50 20 y
        S
        """
        let parsed = ContentStreamEngine.parse(content: content)
        let path = parsed.leaves.first(where: { $0.kind == .path })
        XCTAssertNotNil(path)
        XCTAssertEqual(path?.label, "Path stroke")
        XCTAssertEqual(path!.bounds!.minX, 10, accuracy: 0.01)
        XCTAssertEqual(path!.bounds!.maxX, 100, accuracy: 0.01)
        XCTAssertEqual(path!.bounds!.minY, 10, accuracy: 0.01)
        XCTAssertEqual(path!.bounds!.maxY, 90, accuracy: 0.01)
    }

    func testXObjectImageAndForm() {
        let res = PageResources(
            fonts: [:],
            colorSpaces: [:],
            colorSpaceLabels: [:],
            xObjects: [
                "Im1": .image(name: "Im1", width: 320, height: 200),
                "Fm1": .form(name: "Fm1", bbox: Bounds(minX: 0, minY: 0, maxX: 120, maxY: 80)),
            ]
        )
        let parsed = ContentStreamEngine.parse(
            content: "q 1 0 0 1 50 60 cm /Im1 Do Q /Fm1 Do",
            resources: res
        )
        let imageNode = parsed.leaves.first(where: { $0.label == "Image" })
        let formNode = parsed.leaves.first(where: { $0.label == "Form" })
        XCTAssertEqual(imageNode?.detail, "Im1  320×200")
        XCTAssertEqual(imageNode!.bounds!.minX, 50, accuracy: 0.01)
        XCTAssertEqual(imageNode!.bounds!.maxX, 51, accuracy: 0.01)
        XCTAssertEqual(imageNode!.bounds!.minY, 60, accuracy: 0.01)
        XCTAssertEqual(imageNode!.bounds!.maxY, 61, accuracy: 0.01)
        XCTAssertEqual(formNode!.bounds!.maxX, 120, accuracy: 0.01)
        XCTAssertEqual(formNode!.bounds!.maxY, 80, accuracy: 0.01)
    }

    private func buildSamplePdf() -> Data {
        let content = "BT /F1 24 Tf 100 700 Td (Hello World) Tj ET\n1 0 0 rg\n50 50 200 100 re f\n"
        return PDFBuilder.buildSinglePage(
            content: content,
            resources: "<< /Font << /F1 5 0 R >> >>"
        )
    }
}
