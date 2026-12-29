// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import XCTest
import UIKit
import CoreText
@testable import PDFInspectorCore

@MainActor
final class DocumentViewModelTests: XCTestCase {

    func testOpenSampleDocumentParsesPagesAndElements() async {
        let vm = PDFDocumentViewModel()
        await vm.openSampleDocument()

        XCTAssertTrue(vm.state.hasDocument)
        XCTAssertEqual(vm.state.pageCount, 2)
        XCTAssertEqual(vm.state.pageIndex, 0)
        XCTAssertGreaterThanOrEqual(vm.state.elementCount, 8)
        XCTAssertNotNil(vm.state.pageImage)
        XCTAssertNotNil(vm.state.page)
        XCTAssertNotNil(vm.state.pageTransform)
        XCTAssertFalse(vm.state.canUndo)
        XCTAssertFalse(vm.state.canRedo)
        XCTAssertFalse(vm.state.dirty)
    }

    func testPageSwitching() async {
        let vm = PDFDocumentViewModel()
        await vm.openSampleDocument()
        await vm.showPage(1)
        XCTAssertEqual(vm.state.pageIndex, 1)
        XCTAssertGreaterThanOrEqual(vm.state.elementCount, 2)
        await vm.showPage(0)
        XCTAssertEqual(vm.state.pageIndex, 0)
    }

    func testSelectExpandToggleRawAndCopy() async {
        let vm = PDFDocumentViewModel()
        await vm.openSampleDocument()
        let textLeaf = vm.state.page!.leaves.first(where: { $0.kind == .text })!
        vm.select(id: textLeaf.id, reveal: true)
        XCTAssertEqual(vm.state.selectedId, textLeaf.id)
        XCTAssertEqual(vm.state.revealTick, 1)
        XCTAssertNotNil(vm.selectedText())

        var copiedText: String?
        vm.copyToClipboard = { copiedText = $0 }
        vm.copySelectedText()
        XCTAssertEqual(copiedText, textLeaf.text)
        XCTAssertEqual(vm.state.statusMessage, "Copied text")

        let beforeCount = vm.state.expanded.count
        let wasExpanded = vm.state.expanded.contains(0)
        vm.toggleExpand(id: 0)
        XCTAssertEqual(vm.state.expanded.count, wasExpanded ? beforeCount - 1 : beforeCount + 1)
        vm.toggleExpand(id: 0)
        XCTAssertEqual(vm.state.expanded.count, beforeCount)

        XCTAssertFalse(vm.state.showRaw)
        vm.toggleRaw()
        XCTAssertTrue(vm.state.showRaw)
    }

    func testEditPathGeometryAndColorThenUndoRedo() async {
        let vm = PDFDocumentViewModel()
        await vm.openSampleDocument()

        let path = vm.state.page!.leaves.first(where: { $0.kind == .path })!
        vm.beginEdit(id: path.id)
        let target = vm.editTarget()
        XCTAssertNotNil(target)
        XCTAssertTrue(target!.caps.canGeom)
        XCTAssertTrue(target!.caps.canFill)

        await vm.applyEdit(EditRequest(dx: 18, dy: 12, fillArgb: 0xFFAA33CC))
        XCTAssertTrue(vm.state.dirty)
        XCTAssertTrue(vm.state.canUndo)
        XCTAssertFalse(vm.state.canRedo)

        let updatedPath = vm.state.page!.leaves.first(where: { $0.id == path.id })!
        XCTAssertEqual(updatedPath.bounds!.minX, path.bounds!.minX + 18, accuracy: 0.5)
        XCTAssertEqual(updatedPath.colorArgb, 0xFFAA33CC)

        await vm.undo()
        XCTAssertTrue(vm.state.canRedo)
        let undonePath = vm.state.page!.leaves.first(where: { $0.kind == .path })!
        XCTAssertEqual(undonePath.bounds!.minX, path.bounds!.minX, accuracy: 0.5)

        await vm.redo()
        let redonePath = vm.state.page!.leaves.first(where: { $0.kind == .path })!
        XCTAssertEqual(redonePath.bounds!.minX, path.bounds!.minX + 18, accuracy: 0.5)
    }

    func testEditTextRunAndDeleteElementThenSaveCopy() async throws {
        let vm = PDFDocumentViewModel()
        await vm.openSampleDocument()
        let initialCount = vm.state.elementCount

        let textLeaf = vm.state.page!.leaves.first(where: { $0.kind == .text })!
        let run = textLeaf.children.first!
        await vm.applyInlineText(id: run.id, newText: "Custom Inspected Headline")
        XCTAssertTrue(vm.state.dirty)
        XCTAssertTrue(vm.state.page!.leaves.contains(where: { $0.text?.contains("Custom Inspected Headline") ?? false }))

        // Delete a path leaf
        let path = vm.state.page!.leaves.first(where: { $0.kind == .path })!
        vm.select(id: path.id)
        await vm.deleteSelected()
        XCTAssertEqual(vm.state.elementCount, initialCount - 1)

        let saved = vm.saveCopyData()
        XCTAssertNotNil(saved)
        XCTAssertFalse(vm.state.dirty)
        if let saved {
            let pdfKit = PDFRenderingEngine.inspectWithPDFKit(saved)
            XCTAssertEqual(pdfKit?.pageCount, 2)
            let reParsed = try PDFDocumentSession(data: saved)
            let p0 = ContentStreamEngine.parse(page: reParsed.pageModel(at: 0)!, parser: reParsed.parser)
            XCTAssertTrue(p0.leaves.contains(where: { $0.text?.contains("Custom Inspected Headline") ?? false }))
        }
    }

    func testCloseDocumentResetsState() async {
        let vm = PDFDocumentViewModel()
        await vm.openSampleDocument()
        XCTAssertTrue(vm.state.hasDocument)
        let path = vm.state.page!.leaves.first(where: { $0.kind == .path })!
        vm.beginEdit(id: path.id)
        await vm.applyEdit(EditRequest(dx: 10))
        XCTAssertTrue(vm.state.dirty)
        XCTAssertTrue(vm.state.canUndo)

        vm.closeDocument()
        XCTAssertFalse(vm.state.hasDocument)
        XCTAssertNil(vm.state.page)
        XCTAssertNil(vm.state.pageImage)
        XCTAssertNil(vm.documentSession)
        XCTAssertNil(vm.parsed)
        XCTAssertFalse(vm.state.dirty)
        XCTAssertFalse(vm.state.canUndo)
        XCTAssertFalse(vm.state.canRedo)
        XCTAssertEqual(vm.state.fileName, "")
    }

    func testImportRealTTFFontIncrementsFontCatalogTickAndUpdatesOptionsLive() throws {
        let customDir = FileManager.default.temporaryDirectory.appendingPathComponent("vm-font-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: customDir) }
        let catalog = FontCatalog(customDirectory: customDir)
        let vm = PDFDocumentViewModel(fontCatalog: catalog)
        await vm.openSampleDocument()

        let beforeTick = vm.state.fontCatalogTick
        let beforeOptions = catalog.options()

        // Copy a real bundled TTF to a staged file and import it as a custom font
        let bundledData = try XCTUnwrap(catalog.loadEmbeddedData(id: "bundled:LiberationSans-Regular"))
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("UserImport-\(UUID().uuidString).ttf")
        try bundledData.write(to: staged)
        defer { try? FileManager.default.removeItem(at: staged) }

        vm.importFont(from: staged)
        XCTAssertEqual(vm.state.fontCatalogTick, beforeTick + 1, "fontCatalogTick must increment on custom font import")
        XCTAssertEqual(vm.state.statusMessage, "Font added")

        let afterOptions = catalog.options()
        XCTAssertEqual(afterOptions.count, beforeOptions.count + 1)
        XCTAssertTrue(afterOptions.contains { $0.source == .custom && $0.id == "custom:\(staged.lastPathComponent)" })

        // Re-open edit target for a text run and confirm live options include the newly imported custom font
        let textLeaf = vm.state.page!.leaves.first(where: { $0.kind == .text })!
        vm.beginEdit(id: textLeaf.id)
        let target = try XCTUnwrap(vm.editTarget())
        XCTAssertTrue(target.fontOptions.contains { $0.source == .custom && $0.displayName.contains("UserImport") })
    }

    func testInlineFontFaceScaleAndCoreTextForSampleTextRun() async throws {
        let vm = PDFDocumentViewModel()
        await vm.openSampleDocument()
        let textLeaf = vm.state.page!.leaves.first(where: { $0.kind == .text })!
        let run = try XCTUnwrap(textLeaf.children.first)

        let face = try XCTUnwrap(vm.inlineFontFace(id: run.id))
        XCTAssertEqual(face, .asset("Fonts/LiberationSans-Regular.ttf"))

        let scale = vm.inlineFontScale(id: run.id)
        XCTAssertGreaterThanOrEqual(scale, 0.5)
        XCTAssertLessThanOrEqual(scale, 2.0)

        let ctFont = try XCTUnwrap(vm.inlineCoreTextFont(id: run.id, size: 18))
        XCTAssertGreaterThan(CTFontGetGlyphCount(ctFont), 100)
    }

    func testThemePreferencesPersistence() {
        let suite = "theme-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let state1 = ThemeState(defaults: defaults)
        XCTAssertEqual(state1.mode, .system)
        XCTAssertEqual(state1.accent, .teal)
        XCTAssertTrue(state1.dynamic)

        state1.updateMode(.dark)
        state1.updateAccent(.violet)
        state1.updateDynamic(false)

        let state2 = ThemeState(defaults: defaults)
        XCTAssertEqual(state2.mode, .dark)
        XCTAssertEqual(state2.accent, .violet)
        XCTAssertFalse(state2.dynamic)
    }
}
