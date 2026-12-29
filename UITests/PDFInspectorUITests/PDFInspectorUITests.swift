// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import XCTest

final class PDFInspectorUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testOpenSampleInspectSelectEditDeleteUndoAndDebugOverlay() throws {
        let app = XCUIApplication()
        app.launch()

        // 1) Empty state offers built-in sample PDF.
        let sampleButton = app.buttons["empty.sampleButton"]
        XCTAssertTrue(sampleButton.waitForExistence(timeout: 10), "Sample button should appear on launch")
        sampleButton.tap()

        // 2) Document opens and Inspector pane shows elements.
        let inspectorTitle = app.staticTexts["inspector.title"]
        XCTAssertTrue(inspectorTitle.waitForExistence(timeout: 12), "Inspector pane should appear")
        XCTAssertEqual(inspectorTitle.label, "Inspector")

        let countLabel = app.staticTexts["inspector.elementCount"]
        XCTAssertTrue(countLabel.exists)
        XCTAssertTrue(countLabel.label.contains("elements"))

        // 3) Toggle raw operators mode and back.
        let rawButton = app.buttons["inspector.rawButton"]
        XCTAssertTrue(rawButton.exists)
        rawButton.tap()

        // 4) Toggle debug overlay via toolbar.
        let debugButton = app.buttons["toolbar.debugButton"]
        XCTAssertTrue(debugButton.waitForExistence(timeout: 5))
        if !debugButton.isHittable {
            let toolbarScroll = app.scrollViews["toolbar.scroll"]
            if toolbarScroll.exists {
                toolbarScroll.swipeLeft()
            }
        }
        debugButton.tap()
        let debugOverlay = app.descendants(matching: .any)["debugOverlay.container"]
        XCTAssertTrue(debugOverlay.waitForExistence(timeout: 6), "Debug overlay should show")
        debugOverlay.tap()

        // 5) Find first leaf row in inspector tree and select it.
        let firstRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'inspector.row.'"))
            .element(boundBy: 1)
        XCTAssertTrue(firstRow.waitForExistence(timeout: 6), "Inspector tree rows should exist")
        firstRow.tap()

        // 6) Tap the edit button that appears on selected row, open ElementEditSheet.
        let editButton = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'inspector.editButton.'")).firstMatch
        XCTAssertTrue(editButton.waitForExistence(timeout: 5), "Edit button should appear for selected leaf")
        editButton.tap()

        let editTitle = app.staticTexts["editSheet.title"]
        XCTAssertTrue(editTitle.waitForExistence(timeout: 6), "ElementEditSheet should present")
        let cancelButton = app.buttons["editSheet.cancelButton"]
        XCTAssertTrue(cancelButton.exists)
        cancelButton.tap()

        // 7) Select an element again and delete it via inspector tool button.
        firstRow.tap()
        let deleteButton = app.buttons["inspector.deleteButton"]
        XCTAssertTrue(deleteButton.exists)
        let previousCount = countLabel.label
        deleteButton.tap()

        // Wait briefly for re-parse and verify Undo is now enabled.
        let undoButton = app.buttons["toolbar.undoButton"]
        XCTAssertTrue(undoButton.waitForExistence(timeout: 6))
        if !undoButton.isHittable {
            let toolbarScroll = app.scrollViews["toolbar.scroll"]
            if toolbarScroll.exists { toolbarScroll.swipeRight() }
        }
        XCTAssertTrue(undoButton.isEnabled, "Undo should become enabled after deletion")
        XCTAssertNotEqual(countLabel.label, previousCount)

        // 8) Undo restores the element.
        undoButton.tap()
        sleep(1)
        let redoButton = app.buttons["toolbar.redoButton"]
        XCTAssertTrue(redoButton.isEnabled, "Redo should be enabled after undo")

        // 9) Switch pages using next button.
        let nextButton = app.buttons["toolbar.nextButton"]
        XCTAssertTrue(nextButton.exists)
        if !nextButton.isHittable {
            let toolbarScroll = app.scrollViews["toolbar.scroll"]
            if toolbarScroll.exists { toolbarScroll.swipeRight() }
        }
        nextButton.tap()
        let pageIndicator = app.staticTexts["toolbar.pageIndicator"]
        XCTAssertTrue(pageIndicator.waitForExistence(timeout: 6))
        XCTAssertEqual(pageIndicator.label, "2 / 2")

        // 10) Close document via toolbar button returns to EmptyStateView.
        let closeButton = app.buttons["toolbar.closeButton"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5), "Close document button should exist in toolbar")
        if !closeButton.isHittable {
            let toolbarScroll = app.scrollViews["toolbar.scroll"]
            if toolbarScroll.exists { toolbarScroll.swipeRight() }
        }
        closeButton.tap()
        XCTAssertTrue(app.buttons["empty.sampleButton"].waitForExistence(timeout: 6), "Closing document should return to empty state")
    }

    func testThemeSettingsSheetAndAccentSelection() throws {
        let app = XCUIApplication()
        app.launch()

        let settingsButton = app.buttons["empty.settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10))
        settingsButton.tap()

        let sheetTitle = app.staticTexts["themeSheet.title"]
        XCTAssertTrue(sheetTitle.waitForExistence(timeout: 6), "ThemeSettingsSheet should appear")

        let dynamicToggle = app.switches["themeSheet.dynamicToggle"]
        XCTAssertTrue(dynamicToggle.exists)
        // Turn off dynamic color to enable accent selection.
        if dynamicToggle.value as? String == "1" {
            dynamicToggle.tap()
        }

        let blueAccent = app.buttons["themeSheet.accent.BLUE"]
        XCTAssertTrue(blueAccent.waitForExistence(timeout: 4))
        blueAccent.tap()

        let doneButton = app.buttons["themeSheet.doneButton"]
        XCTAssertTrue(doneButton.exists)
        doneButton.tap()

        // Verify app returned to empty state cleanly.
        XCTAssertTrue(app.buttons["empty.sampleButton"].waitForExistence(timeout: 5))
    }
}
