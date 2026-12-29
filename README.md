<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# PDF Inspector for iOS

A native iOS DevTools-style element inspector and editor for PDFs built with Swift, SwiftUI, CoreGraphics, and PDFKit.

Ported from [shardulvs/pdfinspector-android](https://github.com/shardulvs/pdfinspector-android) (commit `ced9758`).

## Original Attribution

- **Upstream project**: PDF Inspector (Android) by Shardul Vikram Singh (`shardulvs/pdfinspector-android`)
- **Original copyright**: Copyright (c) 2026 Shardul Vikram Singh
- **Original license**: MIT License (preserved in `NOTICE`)
- **iOS port license**: GNU Affero General Public License v3.0 only (`AGPL-3.0-only`)

## Features

- **Pure-Swift PDF parser & content-stream engine**: reads PDF cross-reference tables/streams, FlateDecode/ASCIIHex/ASCII85 streams with predictor reversal, page boxes/resources/fonts/color spaces, and interprets PDF content-stream operators into a navigable element tree with exact operator token ranges and bounding boxes.
- **Two-way selection**: tap an element on the rendered page canvas or select its row in the inspector tree; both highlight together on the canvas with clear outline overlays.
- **In-place editing & surgical deletion**: translate, resize, recolor fills/strokes (hex `#RRGGBB`), retype inline or via the Edit Sheet with fallback font matching, or delete any element by slicing its operator token range.
- **Full undo / redo history** and **Save a copy** share-sheet export without ever overwriting the original document.
- **Zoom & pan canvas**: pinch-to-zoom, drag-to-pan, fit-to-width / fit-to-height, crisp zoomed tile re-rendering, and full-screen mode.
- **Dockable translucent inspector**: dock to bottom or side, drag to resize, toggle translucent overlay.
- **Debug HUD overlay**: displays memory footprint, page resolution, bitmap/tile sizes, zoom factor, and font-matcher diagnostics.
- **Built-in sample PDF**: two-page multi-element sample document for immediate inspection and testing.
- **Themes & accents**: System / Light / Dark appearance modes with five accent palettes (Teal, Blue, Violet, Green, Amber) persisted via `UserDefaults`.
- **Private & open**: zero external dependencies, no accounts, no telemetry, no network requests.

## Architecture

- `Sources/PDFInspectorCore`: `Geometry`, `ColorSpace`, `PDFObject`, `PDFByteStream` (zlib Flate + `PDFBuilder`), `PDFTranslator` (`PDFParser`/`PDFScanner`), `DrawNode`, `ContentStreamEngine`, `ElementEditor` (`PDFDocumentSession`), `PDFFont`, `PDFFontCatalog`, `PDFRenderingEngine`, `PDFDocumentViewModel`, `ThemePrefs`.
- `Sources/PDFInspectorApp`: `PDFInspectorApp`, `InspectorScreen`, `InspectorToolbar`, `InspectorDockView`, `InspectorPaneView`, `PdfCanvasView`, `ElementEditSheet`, `ThemeSettingsSheet`, `DebugOverlayView`.
- `Tests/PDFInspectorTests`: comprehensive unit & end-to-end integration tests linking only `PDFInspectorCore`.
- `UITests/PDFInspectorUITests`: XCUITest UI journeys covering sample opening, tree inspection, selection, editing sheet, deletion/undo, page switching, debug overlay, and theme settings.

## Build & Test

Requires macOS with Xcode 16+ and XcodeGen (`brew install xcodegen`):

```bash
xcodegen generate
xcodebuild test \
  -project PDFInspector.xcodeproj \
  -scheme PDFInspector \
  -destination "platform=iOS Simulator,name=iPhone 16" \
  CODE_SIGNING_ALLOWED=NO
```

## License

Licensed under `AGPL-3.0-only`. See `LICENSE` and `NOTICE`.
