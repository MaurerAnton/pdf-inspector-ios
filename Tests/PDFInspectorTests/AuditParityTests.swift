// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import XCTest
import CoreText
import PDFInspectorCore

final class AuditParityTests: XCTestCase {

    // MARK: - 1. PDF 1.5+ XRef Stream & /ObjStm Compressed Objects

    /// Builds a genuine PDF 1.5 file whose Catalog (1), Pages (2), Page (3), Font (5),
    /// and Info (6) objects are compressed inside an `/ObjStm` stream (object 7), referenced
    /// by a FlateDecode xref stream (object 8) with `/W [1 4 2]`.
    private func buildPDF15CompressedObjectsDocument() throws -> Data {
        let content = "BT /F1 18 Tf 72 700 Td (Compressed 1.5 Object Stream) Tj ET\n1 0 0 rg\n60 100 180 80 re f\n"
        let contentBytes = Array(content.utf8)

        // Objects embedded inside /ObjStm (object 7)
        let obj1 = "<< /Type /Catalog /Pages 2 0 R >>"
        let obj2 = "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
        let obj3 = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
        let obj5 = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
        let obj6 = "<< /Producer (PDF15 ObjStm Test) /Title (Compressed Doc) >>"

        let stmObjects: [(Int, String)] = [(1, obj1), (2, obj2), (3, obj3), (5, obj5), (6, obj6)]

        var headerParts: [String] = []
        var bodyParts: String = ""
        for (num, text) in stmObjects {
            let relOffset = bodyParts.utf8.count
            headerParts.append("\(num) \(relOffset)")
            bodyParts += text + "\n"
        }
        let headerString = headerParts.joined(separator: " ") + "\n"
        let firstOffset = headerString.utf8.count
        let objStmRaw = headerString + bodyParts
        let objStmCompressed = try Flate.encode(Array(objStmRaw.utf8))

        // Assemble file and record offsets for object 4 (content stream), 7 (/ObjStm), and 8 (XRef stream)
        var data = Data("%PDF-1.5\n%\u{00E2}\u{00E3}\u{00CF}\u{00D3}\n".utf8)

        // Object 4: uncompressed page content stream
        let off4 = data.count
        let stream4 = "<< /Length \(contentBytes.count) >>\nstream\n\(content)\nendstream"
        data.append(contentsOf: "4 0 obj\n\(stream4)\nendobj\n".utf8)

        // Object 7: compressed /ObjStm container holding {1, 2, 3, 5, 6}
        let off7 = data.count
        let stm7Dict = "<< /Type /ObjStm /N \(stmObjects.count) /First \(firstOffset) /Filter /FlateDecode /Length \(objStmCompressed.count) >>"
        data.append(contentsOf: "7 0 obj\n\(stm7Dict)\nstream\n".utf8)
        data.append(contentsOf: objStmCompressed)
        data.append(contentsOf: "\nendstream\nendobj\n".utf8)

        // Object 8: XRef stream with /W [1 4 2], /Index [0 9]
        // Entries 0..8:
        // 0: free (type 0, f1=0, f2=65535)
        // 1: compressed in 7 at idx 0
        // 2: compressed in 7 at idx 1
        // 3: compressed in 7 at idx 2
        // 4: uncompressed at off4
        // 5: compressed in 7 at idx 3
        // 6: compressed in 7 at idx 4
        // 7: uncompressed at off7
        // 8: uncompressed at off8
        let off8 = data.count
        var xrefRaw: [UInt8] = []
        func appendEntry(type: UInt8, f1: Int, f2: Int) {
            xrefRaw.append(type)
            xrefRaw.append(UInt8((f1 >> 24) & 0xFF))
            xrefRaw.append(UInt8((f1 >> 16) & 0xFF))
            xrefRaw.append(UInt8((f1 >> 8) & 0xFF))
            xrefRaw.append(UInt8(f1 & 0xFF))
            xrefRaw.append(UInt8((f2 >> 8) & 0xFF))
            xrefRaw.append(UInt8(f2 & 0xFF))
        }
        appendEntry(type: 0, f1: 0, f2: 65535)
        appendEntry(type: 2, f1: 7, f2: 0) // obj 1
        appendEntry(type: 2, f1: 7, f2: 1) // obj 2
        appendEntry(type: 2, f1: 7, f2: 2) // obj 3
        appendEntry(type: 1, f1: off4, f2: 0)
        appendEntry(type: 2, f1: 7, f2: 3) // obj 5
        appendEntry(type: 2, f1: 7, f2: 4) // obj 6
        appendEntry(type: 1, f1: off7, f2: 0)
        appendEntry(type: 1, f1: off8, f2: 0)

        let xrefCompressed = try Flate.encode(xrefRaw)
        let xrefDict = "<< /Type /XRef /Size 9 /W [1 4 2] /Root 1 0 R /Info 6 0 R /Filter /FlateDecode /Length \(xrefCompressed.count) >>"
        data.append(contentsOf: "8 0 obj\n\(xrefDict)\nstream\n".utf8)
        data.append(contentsOf: xrefCompressed)
        data.append(contentsOf: "\nendstream\nendobj\n".utf8)

        data.append(contentsOf: "startxref\n\(off8)\n%%EOF\n".utf8)
        return data
    }

    func testPDF15XRefStreamAndObjStmCompressedObjectParsingAndSaveRoundTrip() throws {
        let pdf15 = try buildPDF15CompressedObjectsDocument()
        let parser = try PDFParser(data: pdf15)

        // Verify /ObjStm entries were registered as compressed object containers
        XCTAssertEqual(parser.compressedObjects[1]?.container, 7)
        XCTAssertEqual(parser.compressedObjects[1]?.index, 0)
        XCTAssertEqual(parser.compressedObjects[3]?.container, 7)
        XCTAssertEqual(parser.compressedObjects[3]?.index, 2)
        XCTAssertEqual(parser.compressedObjects[6]?.container, 7)
        XCTAssertEqual(parser.compressedObjects[6]?.index, 4)

        // Resolve objects stored inside /ObjStm
        let catalog = parser.resolveDictionary(.reference(PDFReference(number: 1)))
        XCTAssertEqual(catalog?["Type"]?.nameValue, "Catalog")
        XCTAssertEqual(catalog?["Pages"]?.referenceValue?.number, 2)

        let info = parser.resolveDictionary(.reference(PDFReference(number: 6)))
        XCTAssertEqual(info?["Producer"]?.stringBytes.map { String(bytes: $0, encoding: .utf8) } ?? nil, "PDF15 ObjStm Test")

        // Parse page & elements
        let pageModel = try XCTUnwrap(parser.loadPage(0))
        let parsed = ContentStreamEngine.parse(page: pageModel, parser: parser)
        XCTAssertTrue(parsed.leaves.contains { $0.kind == .text && ($0.text?.contains("Compressed 1.5 Object Stream") ?? false) })
        XCTAssertTrue(parsed.leaves.contains { $0.kind == .path })

        // Open session, edit text and recolor path, save incremental AND save full
        let session = try PDFDocumentSession(data: pdf15)
        let textBlock = try XCTUnwrap(parsed.leaves.first(where: { $0.kind == .text }))
        let run = try XCTUnwrap(textBlock.children.first)
        let editRes = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: parsed.tokens,
            node: run,
            request: EditRequest(fillArgb: 0xFF0055AA, newText: "Updated 1.5 Stream")
        )
        guard case .applied = editRes else {
            XCTFail("edit on PDF 1.5 stream should apply")
            return
        }

        for (label, saved) in [("incremental", session.saveIncremental()), ("full", session.saveFull())] {
            let reloaded = try PDFDocumentSession(data: saved)

            // Original compressed objects must survive save (Catalog, Pages, Page, Font, Info)
            let reloadedCatalog = reloaded.parser.resolveDictionary(.reference(PDFReference(number: 1)))
            XCTAssertEqual(reloadedCatalog?["Type"]?.nameValue, "Catalog", "\(label): Catalog from ObjStm preserved")
            let reloadedInfo = reloaded.parser.resolveDictionary(.reference(PDFReference(number: 6)))
            let producer = reloadedInfo?["Producer"]?.stringBytes.flatMap { String(bytes: $0, encoding: .utf8) }
            XCTAssertEqual(producer, "PDF15 ObjStm Test", "\(label): Info object from ObjStm preserved")

            let reloadedPage = try XCTUnwrap(reloaded.pageModel(at: 0))
            XCTAssertEqual(reloadedPage.mediaBox.maxX, 612, accuracy: 0.5)
            let reparsed = ContentStreamEngine.parse(page: reloadedPage, parser: reloaded.parser)
            XCTAssertTrue(reparsed.leaves.contains { $0.kind == .text && ($0.text?.contains("Updated 1.5 Stream") ?? false) }, "\(label): edit survived")
            XCTAssertTrue(reparsed.leaves.contains { $0.kind == .path }, "\(label): original path survived")

            let pdfKit = PDFRenderingEngine.inspectWithPDFKit(saved)
            XCTAssertEqual(pdfKit?.pageCount, 1, "\(label): PDFKit reads saved PDF 1.5 document")
        }
    }

    // MARK: - 2. Type0 /DescendantFonts /W Widths & /ToUnicode CMap Decoding

    func testType0DescendantFontsWidthsAndToUnicodeCMapDecoding() throws {
        let cmapText = """
        /CIDInit /ProcSet findresource begin
        12 dict begin
        begincmap
        /CMapName /Test-UCS def
        /CMapType 2 def
        1 begincodespacerange
        <0000> <FFFF>
        endcodespacerange
        2 beginbfchar
        <0001> <0048>
        <0002> <0065>
        endbfchar
        2 beginbfrange
        <0003> <0005> <006C>
        <000A> <000B> [<20AC> <00E9>]
        endbfrange
        endcmap
        CMapName currentdict /CMap defineresource pop
        end
        end
        """
        let cmapBytes = Array(cmapText.utf8)
        let content = "BT /F1 12 Tf 50 700 Td <00010002000300040005000A000B> Tj ET\n"
        let contentBytes = Array(content.utf8)

        let objects: [(Int, String)] = [
            (1, "<< /Type /Catalog /Pages 2 0 R >>"),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"),
            (4, "<< /Length \(contentBytes.count) >>\nstream\n\(content)\nendstream"),
            (5, "<< /Type /Font /Subtype /Type0 /BaseFont /TestType0 /Encoding /Identity-H /DescendantFonts [6 0 R] /ToUnicode 7 0 R >>"),
            (6, "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /TestType0 /DW 1000 /W [1 [250 300] 10 12 650] /CIDToGIDMap /Identity >>"),
            (7, "<< /Length \(cmapBytes.count) >>\nstream\n\(cmapText)\nendstream"),
        ]

        var data = Data("%PDF-1.4\n".utf8)
        var offsets = [Int](repeating: 0, count: 8)
        for (id, body) in objects {
            offsets[id] = data.count
            data.append(contentsOf: "\(id) 0 obj\n\(body)\nendobj\n".utf8)
        }
        let xrefOffset = data.count
        data.append(contentsOf: "xref\n0 8\n0000000000 65535 f \n".utf8)
        for id in 1...7 {
            data.append(contentsOf: String(format: "%010d 00000 n \n", offsets[id]).utf8)
        }
        data.append(contentsOf: "trailer\n<< /Size 8 /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n".utf8)

        let parser = try PDFParser(data: data)
        let page = try XCTUnwrap(parser.loadPage(0))
        let resources = PageResources.from(page: page, parser: parser)
        let font = try XCTUnwrap(resources.fonts["F1"])
        XCTAssertTrue(font.isTwoByte)
        XCTAssertEqual(font.bytesPerCode, 2)

        // Verify /W widths from both array form and range form, plus /DW default
        XCTAssertEqual(font.glyphWidth(1), 250, accuracy: 0.01)
        XCTAssertEqual(font.glyphWidth(2), 300, accuracy: 0.01)
        XCTAssertEqual(font.glyphWidth(10), 650, accuracy: 0.01)
        XCTAssertEqual(font.glyphWidth(11), 650, accuracy: 0.01)
        XCTAssertEqual(font.glyphWidth(12), 650, accuracy: 0.01)
        XCTAssertEqual(font.glyphWidth(99), 1000, accuracy: 0.01)

        // Verify ToUnicode CMap decoding for both beginbfchar and beginbfrange (scalar & array)
        let parsed = ContentStreamEngine.parse(page: page, parser: parser)
        let textNode = try XCTUnwrap(parsed.leaves.first(where: { $0.kind == .text }))
        XCTAssertEqual(textNode.text, "Hellmn€é")
        XCTAssertTrue(textNode.label.contains("Hellmn€é"))

        // Width calculation: codes 1,2,3,4,5,10,11 -> 250+300+650+650+650+650+650 = 3800 units -> at 12pt = 45.6
        let decoded = font.decodeBytes([0x00, 0x01, 0x00, 0x02, 0x00, 0x03, 0x00, 0x04, 0x00, 0x05, 0x00, 0x0A, 0x00, 0x0B], fontSize: 12)
        XCTAssertEqual(decoded.text, "Hellmn€é")
        XCTAssertEqual(decoded.width, 45.6, accuracy: 0.05)
    }

    // MARK: - 3. Bundled 53 TTF Fonts, Real Unicode Metrics & Embedded Type0 Save Round-Trip

    func testAll53BundledTTFFontsLoadAndHaveRealMetrics() {
        let catalog = FontCatalog(customDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("ttf-all-\(UUID().uuidString)"))
        let bundledOptions = catalog.options().filter { $0.source == .bundled }
        XCTAssertEqual(bundledOptions.count, 53, "All 53 upstream .ttf fonts must be cataloged")

        var loadedCount = 0
        for opt in bundledOptions {
            let tt = catalog.loadTrueType(id: opt.id)
            XCTAssertNotNil(tt, "TrueTypeFont must parse for \(opt.id)")
            if let tt {
                XCTAssertGreaterThan(tt.unitsPerEm, 0, "\(opt.id) unitsPerEm")
                XCTAssertGreaterThan(tt.numGlyphs, 100, "\(opt.id) numGlyphs")
                XCTAssertFalse(tt.postScriptName.isEmpty, "\(opt.id) postScriptName")
                let data = catalog.loadEmbeddedData(id: opt.id)
                XCTAssertNotNil(data, "raw ttf data available for \(opt.id)")
                XCTAssertGreaterThan(data?.count ?? 0, 10_000, "raw ttf size > 10KB for \(opt.id)")
                loadedCount += 1
            }
        }
        XCTAssertEqual(loadedCount, 53)
    }

    func testRealTrueTypeUnicodeEncodingDecodingWidthsAndCoreTextBridging() throws {
        let catalog = FontCatalog(customDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("ttf-uni-\(UUID().uuidString)"))
        let font = try XCTUnwrap(catalog.resolve("bundled:LiberationSans-Regular"))
        XCTAssertTrue(font.isEmbeddableTrueType)
        XCTAssertGreaterThan(font.embeddedFontData?.count ?? 0, 100_000)

        // Real metrics from LiberationSans-Regular.ttf (2048 UPM):
        // ' ' = 569/2048*1000 = 277.8, 'A' = 1366/2048*1000 = 667.0, 'é' matches 'e' = 1139/2048*1000 = 556.2, '€' = 556.2
        XCTAssertEqual(font.stringWidth(" "), 277.8, accuracy: 0.5)
        XCTAssertEqual(font.stringWidth("A"), 667.0, accuracy: 0.5)
        XCTAssertEqual(font.stringWidth("é"), 556.2, accuracy: 0.5)
        XCTAssertEqual(font.stringWidth("€"), 556.2, accuracy: 0.5)
        XCTAssertEqual(font.stringWidth("—"), 1000.0, accuracy: 0.5)

        // Real non-ASCII Unicode encode & decode round-trip
        let unicodeText = "Café €100 — Ω α"
        XCTAssertTrue(font.canEncode(unicodeText))
        let encoded = try font.encode(unicodeText)
        XCTAssertEqual(encoded.count, unicodeText.count * 2, "Identity-H emits 2 bytes per glyph")
        let decoded = font.decodeBytes(encoded, fontSize: 14)
        XCTAssertEqual(decoded.text, unicodeText)
        XCTAssertGreaterThan(decoded.width, 50)

        // Emoji unsupported in LiberationSans should fail graceful encode
        XCTAssertFalse(font.canEncode("Hi 🌍"))

        // CoreText bridging from bundled TrueType bytes
        let ctFont = try XCTUnwrap(font.makeCoreTextFont(size: 16))
        let ctGlyphCount = CTFontGetGlyphCount(ctFont)
        XCTAssertGreaterThan(ctGlyphCount, 500, "CTFont from bundled TTF has full glyph repertoire")
        // Verify CoreText glyph advance for 'A' is non-zero
        var chars: [UniChar] = [0x0041]
        var glyphs = [CGGlyph](repeating: 0, count: 1)
        XCTAssertTrue(CTFontGetGlyphsForCharacters(ctFont, &chars, &glyphs, 1))
        XCTAssertGreaterThan(glyphs[0], 0)
    }

    func testBundledFontsEmbeddedUniqueResourceNamesAndUnicodeSaveRoundTrip() throws {
        let catalog = FontCatalog(customDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("ttf-embed-\(UUID().uuidString)"))
        let serifBold = try XCTUnwrap(catalog.resolve("bundled:LiberationSerif-Bold"))
        let carlito = try XCTUnwrap(catalog.resolve("bundled:Carlito-Regular"))
        let p052 = try XCTUnwrap(catalog.resolve("bundled:P052-Italic"))

        let original = PDFBuilder.buildSinglePage(
            content: "BT /F1 16 Tf 72 700 Td (First Run) Tj ET\nBT /F1 14 Tf 72 660 Td (Second Run) Tj ET\n",
            resources: "<< /Font << /F1 5 0 R >> >>"
        )
        let session = try PDFDocumentSession(data: original)
        let parsed = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        let runs = parsed.leaves.filter { $0.kind == .text }.compactMap { $0.children.first }
        XCTAssertEqual(runs.count, 2)

        // Edit first run with LiberationSerif-Bold + Unicode text -> allocates FSub1
        let r1 = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: parsed.tokens,
            node: runs[0],
            request: EditRequest(newText: "Café €100 — Ω"),
            substituteFont: serifBold
        )
        guard case .applied(let tokens1) = r1 else {
            XCTFail("first font edit should apply")
            return
        }
        XCTAssertTrue(tokens1.contains { $0.nameValue == "FSub1" }, "unique resource name FSub1 allocated")

        // Re-parse and edit second run with Carlito-Regular -> allocates FSub2 (does NOT clobber FSub1)
        let parsed2 = ContentStreamEngine.parse(page: session.pageModel(at: 0)!, parser: session.parser)
        let runs2 = parsed2.leaves.filter { $0.kind == .text }.compactMap { $0.children.first }
        let r2 = ElementEditor.editElement(
            document: session,
            pageIndex: 0,
            tokens: parsed2.tokens,
            node: runs2[1],
            request: EditRequest(newText: "Carlito naïve ñ"),
            substituteFont: carlito
        )
        guard case .applied(let tokens2) = r2 else {
            XCTFail("second font edit should apply")
            return
        }
        XCTAssertTrue(tokens2.contains { $0.nameValue == "FSub2" }, "second edit gets unique FSub2")
        XCTAssertEqual(session.updatedResourceFonts[session.pageReferences[0].number]?.keys.sorted(), ["FSub1", "FSub2"])

        // Also verify P052-Italic works as TTX from URW family
        XCTAssertTrue(p052.isEmbeddableTrueType)

        // Save full (embeds Type0 + CIDFontType2 + FontFile2 + ToUnicode for both fonts)
        let saved = session.saveFull()
        let rawString = String(bytes: saved, encoding: .isoLatin1) ?? ""
        XCTAssertTrue(rawString.contains("/FontFile2"), "FontFile2 embedded in saved PDF")
        XCTAssertTrue(rawString.contains("/ToUnicode"), "ToUnicode CMap embedded in saved PDF")
        XCTAssertTrue(rawString.contains("/CIDFontType2"), "CIDFontType2 embedded in saved PDF")
        XCTAssertTrue(rawString.contains("/FSub1"), "FSub1 resource present")
        XCTAssertTrue(rawString.contains("/FSub2"), "FSub2 resource present")

        // Reload with our parser + engine and confirm Unicode text round-trips
        let reloaded = try PDFDocumentSession(data: saved)
        let pageR = try XCTUnwrap(reloaded.pageModel(at: 0))
        let parsedR = ContentStreamEngine.parse(page: pageR, parser: reloaded.parser)
        let texts = parsedR.leaves.compactMap(\.text)
        XCTAssertTrue(texts.contains("Café €100 — Ω"), "Unicode text 1 decoded from embedded font ToUnicode: \(texts)")
        XCTAssertTrue(texts.contains("Carlito naïve ñ"), "Unicode text 2 decoded from embedded font ToUnicode: \(texts)")

        // Apple PDFKit must parse and extract Unicode text too
        let pdfKit = PDFRenderingEngine.inspectWithPDFKit(saved)
        let pdfKitText = pdfKit?.firstPageText ?? ""
        XCTAssertEqual(pdfKit?.pageCount, 1)
        XCTAssertTrue(pdfKitText.contains("Café") || pdfKitText.contains("100"), "PDFKit extracts saved text: \(pdfKitText)")

        // CoreGraphics render should succeed cleanly
        let cg = PDFRenderingEngine.renderPage(pdfData: saved, pageIndex: 0)
        XCTAssertNotNil(cg)
        XCTAssertGreaterThan(cg?.width ?? 0, 500)
    }
}
