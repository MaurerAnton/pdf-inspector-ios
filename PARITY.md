<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Parity Matrix: PDF Inspector (Android -> iOS)

Upstream source: `shardulvs/pdfinspector-android` @ commit `ced9758` (`4498` Kotlin LOC).
Target repository: `MaurerAnton/pdf-inspector-ios` (Swift + SwiftUI + CoreGraphics + PDFKit).

## Engine & Core Modules

| Upstream Kotlin File | Swift Counterpart | Status & Notes |
|---|---|---|
| `engine/Geometry.kt` (`Affine`, `Bounds`) | `Sources/PDFInspectorCore/Engine/Geometry.swift` (`Affine`, `Bounds`, `RectF`) | Full port: `then`, `mapX`/`mapY`, `inverse`, `translate`, `scale`, `rotate`, `scaleAbout`, `Bounds` mutators, plus `RectF` & `CGAffineTransform` bridge. |
| `engine/DrawNode.kt` (`NodeKind`, `DrawNode`, `ParsedPage`, `findNode`, `collectGroupIds`) | `Sources/PDFInspectorCore/Engine/DrawNode.swift` | Full port: `NodeKind` (`GROUP`, `TEXT`, `PATH`, `IMAGE`), `DrawNode`, `ParsedPage`, `findNode`, `collectGroupIds`, `collectAllGroupIds`, plus `PDFPageModel` & `PDFStreamHandle`. |
| `engine/ContentStreamEngine.kt` | `Sources/PDFInspectorCore/Engine/ContentStreamEngine.swift`, `ColorSpace.swift`, `PDFTranslator.swift`, `PDFFont.swift` | Full pure-Swift port replacing PDFBox tokenization/resources/COS parsing: xref + xref stream parser, `FlateDecode`/`ASCIIHexDecode`/`ASCII85Decode` + predictors, `/Resources` resolution (fonts, color spaces, XObjects), and all operators (`q/Q`, `cm`, `BT/ET`, `Tf/TL/Td/TD/Tm/T*`, `Tj/TJ/'/"`, `rg/RG/g/G/k/K/cs/CS/sc/SC/scn/SCN`, `m/l/c/v/y/h/re`, `S/s/f/F/f*/B/B*/b/b*/n`, `Do`). |
| `engine/ElementEditor.kt` | `Sources/PDFInspectorCore/Engine/ElementEditor.swift` | Full port: `EditRequest`, `EditCaps`, `EditResult`, `ElementEditor.deleteRange`, `snapshot`, `restore`, `capabilities`, `editElement`, `rebuild` (`q/cm/Q` wrapper + block fill restatement before each text run), `rebuildTextRun` (font substitute `Tf` + restore), and `PDFDocumentSession` (`saveIncremental`, `saveFull`, Flate compression). |
| `FontCatalog.kt` | `Sources/PDFInspectorCore/Engine/PDFFontCatalog.swift` (`FontCatalog`, `FontOption`, `FontSource`, `FontMatchExplain`, `FaceSource`) | Full port of 51 bundled font definitions, system font catalog, custom font import, 5-stage matcher (`tex`, `alias`, `system`, `width`, `panose`), width tables, `widthScale` normalization, `explainMatch`, and `autoMatchId` / `confidentMatchId`. |
| `PdfDocumentViewModel.kt` | `Sources/PDFInspectorCore/PDFDocumentViewModel.swift` (`PDFDocumentViewModel`, `EditTarget`, `PDFUiState`) | Full `@MainActor ObservableObject` port: open/close, page navigation, element selection + reveal tick, expand/raw toggles, copy selected text, edit target & capabilities, apply edit / inline text edit, substitute resolution, delete selected, undo/redo stacks (max 50 entries / 16 MB), save copy, region tile rendering, pixel swatch sampling. |
| `ui/PageTransform.kt` | `Sources/PDFInspectorCore/Engine/PDFRenderingEngine.swift` (`PageTransform`) | Exact port of crop-box/rotation/scale coordinate mapping (`0`, `90`, `180`, `270`) plus CoreGraphics page & tile rasterizer (`PDFRenderingEngine`). |
| `ui/theme/ThemePrefs.kt`, `ui/theme/Theme.kt`, `ui/theme/Palettes.kt` | `Sources/PDFInspectorCore/ThemePrefs.swift` (`ThemeMode`, `Accent`, `InspectorPalette`, `Palettes`, `ThemeState`) | Complete port of light/dark surfaces and all 5 accent palettes (`Teal`, `Blue`, `Violet`, `Green`, `Amber`) persisted to `UserDefaults`. |
| `ui/Tools.kt` (`Dock`, `FitMode`) | `Sources/PDFInspectorCore/ThemePrefs.swift` (`Dock`, `FitMode`) | Exact enum parity (`BOTTOM`/`SIDE`, `NONE`/`WIDTH`/`HEIGHT`). |

## UI Screens & Components

| Upstream Kotlin File | Swift Counterpart | Status & Notes |
|---|---|---|
| `MainActivity.kt` (`InspectorScreen`, `Workspace`, `InlineTextEditor`, `EmptyState`, `BusyOverlay`) | `Sources/PDFInspectorApp/InspectorScreen.swift` | Full port: empty state with Open PDF + built-in Open Sample PDF, loading/error/busy overlays, bottom/side/translucent dock layouts, drag resizing, inline canvas text editor, fullscreen mode, share-sheet PDF export, file importer, toast/status banner. |
| `ui/Toolbar.kt` | `Sources/PDFInspectorApp/InspectorToolbar.swift` | Full port: filename, copy text, save copy, open, page prev/next + indicator, undo/redo, debug HUD toggle, fit-width/height menu, fullscreen toggle, settings button. |
| `ui/PdfCanvas.kt` | `Sources/PDFInspectorApp/PdfCanvasView.swift` | Full port: `Canvas` rendering with zoom/pan gestures, fit-to-width/height, sharp tile overlay above 1x zoom, run box overlays, selected bounds highlight, tap hit-testing for runs and leaves. |
| `ui/DebugOverlay.kt` | `Sources/PDFInspectorApp/DebugOverlayView.swift` | Full port: RAM/Heap, page resolution, bitmap MB, tile MB, zoom factor, plus font match explanation rows (`Font`, `Step`, `Pick`, `Width`). |
| `ui/InspectorDock.kt` | `Sources/PDFInspectorApp/InspectorDockView.swift` | Full port: bottom/side dock containers with translucent mode and drag resize handles. |
| `ui/InspectorPane.kt` | `Sources/PDFInspectorApp/InspectorPaneView.swift` | Full port: header with element count, raw operator toggle, dock toggle, transparent toggle, delete button; hierarchical `DrawNode` tree with expand/collapse, kind badges, color swatches, raw vs detail labels, reveal scroll, and per-row edit button. |
| `ui/ElementEditSheet.kt` | `Sources/PDFInspectorApp/ElementEditSheet.swift` | Full port: Position (X/Y) and Size (W/H) numeric inputs, Fill/Stroke `#RRGGBB` inputs with color space hint, Text input, Use fallback font toggle, fallback font picker, custom font import, Cancel/Apply actions. |
| `ui/ThemeSettingsSheet.kt` | `Sources/PDFInspectorApp/ThemeSettingsSheet.swift` | Full port: Appearance title, System/Light/Dark segmented picker, Dynamic color switch, 5 accent swatches, Done button. |
| `InspectorApp.kt` | `Sources/PDFInspectorApp/PDFInspectorApp.swift` | SwiftUI `@main` app entry point with URL file opening and theme injection. |

## Test Suite Parity

| Upstream Test File | Swift Counterpart | Ported & Added Cases |
|---|---|---|
| `AffineTest.kt` | `Tests/PDFInspectorTests/AffineTests.swift` | All 4 tests ported (`wrapperMatrixMovesInPageSpace`, `inverseRoundTrips`, `scaleAboutKeepsAnchorFixed`, `degenerateInverseIsNull`) + 3 added (`testTranslateAndScaleComposition`, `testBoundsIncludesPointsAndSubBounds`, `testPageTransformMapsZeroAndRotatedPages`). |
| `ColorSpaceTest.kt` | `Tests/PDFInspectorTests/ColorSpaceTests.swift` | All 2 tests ported (`deviceRgbViaScnResolvesToRed`, `cmykFillReportsCmykModel`) + 5 added (Gray/RGB, CMYK math, Indexed lookup, ICC/Separation fallback, hex formatting/parsing). |
| `ContentStreamEngineTest.kt` | `Tests/PDFInspectorTests/ContentStreamEngineTests.swift` | All 3 tests ported (`parsesTextImageAndPath`, `deletingTextRewritesTheStream`, `textRunCarriesFontResourceAndSize`) + 5 added (Flate round-trip, ASCIIHex/85 decode, `q/cm/Q` groups, `TJ`/`'` arrays, curves, XObject images/forms). |
| `ElementEditorTest.kt` | `Tests/PDFInspectorTests/ElementEditorTests.swift` | All 8 tests ported (`translatingPathShiftsBoundsAndWrapsTokens`, `recoloringPathSetsNewFill`, `colorOnlyEditWrapsWithoutCm`, `incrementalSaveReflectsEditOnReload`, `twoIncrementalEditsBothSurvive`, `blockColorRestatesFillBeforeEachRun`, `textEditWithoutFontIsRejected`, `textEditSubstitutesFontAndRestoresOriginal`) + 2 added (`testCapabilitiesMatrix`, `testEndToEndCreateEditSaveAndVerifyWithPDFKit`). |
| (New for iOS core coverage) | `Tests/PDFInspectorTests/FontCatalogTests.swift`, `DocumentViewModelTests.swift` | 11 additional tests covering font catalog matching, custom font import, encoding, ViewModel open/edit/undo/redo/delete/save-copy/close, and theme preferences persistence. |
| (New XCUITest UI suite) | `UITests/PDFInspectorUITests/PDFInspectorUITests.swift` | 2 end-to-end UI journeys: opening built-in sample PDF, inspecting tree, switching raw mode, toggling debug overlay, selecting element, opening edit sheet, deleting & undoing, page navigation; plus opening ThemeSettingsSheet and selecting accent palette. |
