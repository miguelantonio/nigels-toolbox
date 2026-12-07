# Nigel’s Toolbox for iOS

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-orange.svg)](LICENSE)
[![100% Offline](https://img.shields.io/badge/Processing-100%25_Offline-10b981.svg)](docs/index.html)
[![Free Forever](https://img.shields.io/badge/Price-Free_Forever_%7C_No_IAP-2563eb.svg)](docs/index.html)

An extensible, searchable, **100% offline**, **free-forever** iPhone utility suite (`cl.miguel.nigelstoolbox`) built with **SwiftUI**, **Swift Structured Concurrency**, **Speech**, **NaturalLanguage**, **Vision**, **AVFoundation**, **Accelerate (`vDSP`)**, **Compression**, **ImageIO**, **PDFKit**, and **CoreText**.

- **100% Offline & Zero APIs**: Every tool executes locally on your iPhone’s Apple Silicon CPU, Media Engine, and Neural Engine. Zero cloud APIs, zero accounts, zero servers, zero trackers.
- **Free Forever**: Zero subscriptions, zero ads, zero paywalls, and zero in-app purchases.
- **Multi-Language (Automatic Device Language)**: Adapts automatically to your iPhone’s language across **11 languages** (`en`, `es`, `pt-BR`, `fr`, `de`, `it`, `zh-Hans`, `ja`, `ko`, `ar`, `ru`).
- **Privacy Policy & Support**: [https://miguelantonio.github.io/nigels-toolbox/](https://miguelantonio.github.io/nigels-toolbox/) • Support: [`contacto@miguel.cl`](mailto:contacto@miguel.cl)

---

## Six Built-In Hardware-Optimal Tools

| Tool | Inputs | Local Input Sources | 100% Local Apple Silicon Pipeline | Output |
| :--- | :--- | :--- | :--- | :--- |
| **1. Audio Transcriber** (`audio-transcriber`) | Audio of almost any extension (`.m4a`, `.mp3`, `.wav`, `.flac`, `.caf`, `.aac`, `.ogg`, `.opus`, `.aiff`, `.amr`, etc.) + Videos (`.mov`, `.mp4`, `.m4v`, `.3gp`) | **Record Audio (Mic)**, **Videos (Photos)**, **Files (iPhone & iCloud)**, Share Sheet | **Auto-Detect Spoken Language** (12s `vDSP` active-speech probe + `NLLanguageRecognizer` + offline acoustic confidence scoring) + **iOS 26+** `SpeechAnalyzer` / **iOS 17–25** on-device `SFSpeechRecognizer` + `vDSP_rmsqv` silence-valley chunker. | Single unified `.txt` |
| **2. Images OCR to TXT** (`images-ocr-txt`) | Multiple photos & scans (`.heic`, `.jpg`, `.png`, `.webp`, `.tiff`, ProRAW/DNG) | **Photos Library**, **Camera Scanner**, **Files**, Share Sheet | `ImageIO` hardware thumbnail downsampling + bounded parallel `VNRecognizeTextRequest` Neural Engine lanes + reading-order paragraph reconstruction. | Single unified `.txt` |
| **3. Images to Text PDF** (`images-to-text-pdf`) | Multiple photos & scans | **Photos Library**, **Camera Scanner**, **Files**, Share Sheet | Streaming `UIGraphicsPDFRenderer.writePDF(to:)` + hardware JPEG XObject compression + **1:1 `CoreText` invisible OCR text selection layer** or **Reflowed Clean Typography PDF**. | Single unified searchable `.pdf` |
| **4. PDFs Text & OCR** (`pdfs-text-ocr-txt`) | Multiple digital or scanned `.pdf` documents | **Files**, Share Sheet | **Smart Hybrid**: `PDFKit` digital vector fast-path (`< 0.5 ms/page`) + automatic 216 DPI `autoreleasepool` rasterization & Neural Engine `VNRecognizeTextRequest` on scanned pages. | Single unified `.txt` |
| **5. Contract Redliner** (`pdf-contract-redliner`) | Any two `.pdf`, `.docx`, `.doc`, `.rtf`, `.odt`, or `.txt` documents (including cross-format PDF vs Word & scanned PDFs) | Dedicated **Slot 1 (Original)** & **Slot 2 (Revised)** pickers + **Swap 1↔2**, **Files**, Share Sheet | Local PDF/OCR + native ZIP/OOXML `word/document.xml` + legacy OLE2 `.doc` parser → Jaccard clause alignment & word-level Myers/LCS diff → Native ECMA-376 `.docx` writer (`Compression` RFC 1951 DEFLATE) supporting **Visual Legal Blackline** and **Word Track Changes (`<w:ins>`/`<w:del>`)**. | Redlined `.docx` + in-app color preview |
| **6. Photo & Video Metadata Cleaner** (`media-metadata-cleaner`) | Multiple photos (`.heic`, `.jpg`, `.png`, RAW) & videos (`.mov`, `.mp4`, `.m4v`, `.3gp`) | **Photos & Videos**, **Files**, Share Sheet | **Photos**: `ImageIO` EXIF-oriented pixel rebuild (`kCGImageDestinationMergeMetadata: false`) wiping GPS, EXIF, MakerApple UUIDs, IPTC, XMP, and embedded thumbnails.<br>**Videos**: `AVMutableComposition` + `AVAssetExportPresetPassthrough` lossless flash remux dropping QuickTime `ISO6709` GPS atoms & timed `.metadata` telemetry tracks. | Sanitized media files (Save to Photos / Share) or `.zip` bundle |

---

## Usability & Workflow Highlights

- **Recent Outputs Drawer**: Re-open, QuickLook, share, or delete any previously generated `.txt`, `.pdf`, `.docx`, `.zip`, or cleaned media file directly from the Home screen.
- **2-Slot Contract Comparison**: Pick **1. Original Document** and **2. Revised Document** independently (or both at once) and swap them in one tap.
- **Adaptive Source Grid**: Thumb-friendly source cards with no cramped horizontal scrolling, plus collapsible **More Settings** so key options stay one tap away.
- **iOS Share Extension**: Send files straight into Nigel’s Toolbox from Photos, Voice Memos, Files, Mail, Safari, or messaging apps.

---

## Extending Nigel’s Toolbox With a New Tool

Implement [`ToolboxTool`](NigelsToolbox/Core/ToolboxTool.swift) and register your struct inside [`ToolRegistry.registerBuiltInTools()`](NigelsToolbox/Core/ToolRegistry.swift):

```swift
registry.register(MyCustomLocalTool())
```

---

## Running Unit Tests

Run all **42 local unit tests** from Terminal (automatically boots an iOS Simulator with clear progress messages):

```bash
./scripts/run_tests.sh
```

Or open `NigelsToolbox.xcodeproj` in Xcode and press **`⌘U`**.

---

## License — GNU AGPL-3.0

Nigel’s Toolbox is free, open-source software licensed under the **[GNU Affero General Public License v3.0 (AGPL-3.0)](LICENSE)**.
