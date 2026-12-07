# Nigel’s Toolbox for iOS

[![License: PolyForm Noncommercial 1.0.0](https://img.shields.io/badge/License-PolyForm_Noncommercial_1.0.0-indigo.svg)](LICENSE)

An extensible, searchable, **always-free** iPhone utility suite built with **SwiftUI**, **Swift Structured Concurrency**, **Speech**, **NaturalLanguage**, **Vision**, **AVFoundation**, **Accelerate (`vDSP`)**, **Compression**, **ImageIO**, **PDFKit**, and **CoreText**.

> **100% On-Device Tool Processing**: All 6 processing tools run strictly locally on your iPhone’s CPU, GPU, Media Engine, and Neural Engine—zero third-party processing APIs or analytics SDKs. Network connections are made **only** when you explicitly sign into your Google Account (`ASWebAuthenticationSession` OAuth 2.0 PKCE, read-only `drive.readonly` scope) to browse and download files you select from your own Google Drive.

---

## Six Built-In Hardware-Optimal Tools

| Tool | Inputs | Multi-Source Pickers | 100% Local Apple Silicon Pipeline | Output |
| :--- | :--- | :--- | :--- | :--- |
| **1. Audio Transcriber** (`audio-transcriber`) | Audio of almost any extension (`.m4a`, `.mp3`, `.wav`, `.flac`, `.caf`, `.aac`, `.ogg`, `.opus`, `.aiff`, `.amr`, etc.) + Videos (`.mov`, `.mp4`, `.m4v`, `.3gp`) | Files, **Google Drive (Google Account OAuth)**, **iOS Audio Recorder**, **Videos from Photos**, Share Sheet | **Auto-Detect Spoken Language** (12s `vDSP` active-speech probe + `NLLanguageRecognizer` + offline acoustic confidence scoring) + **iOS 26+** `SpeechAnalyzer` / **iOS 17–25** on-device `SFSpeechRecognizer` + `vDSP_rmsqv` silence-valley chunker. | Single unified `.txt` |
| **2. Images OCR to TXT** (`images-ocr-txt`) | Multiple photos & scans (`.heic`, `.jpg`, `.png`, `.webp`, `.tiff`, ProRAW/DNG) | **Photos Library**, Camera Page Scanner, Files, **Google Drive**, Share Sheet | `ImageIO` hardware thumbnail downsampling + bounded parallel `VNRecognizeTextRequest` Neural Engine lanes + reading-order paragraph reconstruction. | Single unified `.txt` |
| **3. Images to Text PDF** (`images-to-text-pdf`) | Multiple photos & scans | **Photos Library**, Camera Page Scanner, Files, **Google Drive**, Share Sheet | Streaming `UIGraphicsPDFRenderer.writePDF(to:)` + hardware JPEG XObject compression + **1:1 `CoreText` invisible OCR text selection layer** or **Reflowed Clean Typography PDF**. | Single unified searchable `.pdf` |
| **4. PDFs Text & OCR** (`pdfs-text-ocr-txt`) | Multiple digital or scanned `.pdf` documents | Files, **Google Drive** (with Google Docs → PDF export), Share Sheet | **Smart Hybrid**: `PDFKit` digital vector fast-path (`< 0.5 ms/page`) + automatic 216 DPI `autoreleasepool` rasterization & Neural Engine `VNRecognizeTextRequest` on scanned pages. | Single unified `.txt` |
| **5. Contract Redliner** (`pdf-contract-redliner`) | Any two `.pdf`, `.docx`, `.doc`, `.rtf`, `.odt`, or `.txt` documents (including cross-format PDF vs Word & scanned PDFs) | Files, **Google Drive** (with Google Docs → `.docx` export), Share Sheet | Local PDF/OCR + native ZIP/OOXML `word/document.xml` + legacy OLE2 `.doc` parser → Jaccard clause alignment & word-level Myers/LCS diff → Native ECMA-376 `.docx` writer (`Compression` RFC 1951 DEFLATE) supporting **Visual Legal Blackline** and **Word Track Changes (`<w:ins>`/`<w:del>`)**. | Redlined `.docx` + in-app color preview |
| **6. Photo & Video Metadata Cleaner** (`media-metadata-cleaner`) | Multiple photos (`.heic`, `.jpg`, `.png`, RAW) & videos (`.mov`, `.mp4`, `.m4v`, `.3gp`) | **Photos & Videos** (Photos Library), Files, **Google Drive**, Share Sheet | **Photos**: `ImageIO` EXIF-oriented pixel rebuild (`kCGImageDestinationMergeMetadata: false`) wiping GPS, EXIF, MakerApple UUIDs, IPTC, XMP, and embedded thumbnails.<br>**Videos**: `AVMutableComposition` + `AVAssetExportPresetPassthrough` lossless flash remux dropping QuickTime `ISO6709` GPS atoms & timed `.metadata` telemetry tracks. | Sanitized media files (Save to Photos / Share) or `.zip` bundle |

---

## Google Account & Google Drive Setup

1. Open [Google Cloud Console](https://console.cloud.google.com/), create or select a project, and enable the **Google Drive API**.
2. Go to **APIs & Services → Credentials → Create Credentials → OAuth client ID**, select **Application type: iOS**, and enter your app’s **Bundle ID** (shown with a one-tap **Copy ID** button inside the app’s Google Drive sheet).
3. Paste the generated `*.apps.googleusercontent.com` Client ID directly into the Google Drive sheet on your iPhone (or pre-fill `GoogleDriveOAuthClientID` in [`Info.plist`](NigelsToolbox/Resources/Info.plist)).
4. Tap **Sign In with Google Account** to pick any Google account, browse **My Drive** folders, **Matching Files**, or **Shared With Me**, and download multiple files straight into any tool.

---

## Extending Nigel’s Toolbox With a New Tool

Implement [`ToolboxTool`](NigelsToolbox/Core/ToolboxTool.swift) and register your struct inside [`ToolRegistry.registerBuiltInTools()`](NigelsToolbox/Core/ToolRegistry.swift):

```swift
registry.register(MyCustomLocalTool())
```

---

## License — Always Free & Non-Commercial

Nigel’s Toolbox is licensed under the **[PolyForm Noncommercial License 1.0.0](LICENSE)** (with required notice in **[NOTICE](NOTICE)**):

- **Free Forever**: Free to use, run, study, modify, and redistribute modified or unmodified copies for any **personal, educational, academic, charitable, non-profit, or noncommercial purpose**.
- **No Commercial Use**: Commercial use, commercial redistribution, or paid bundling is strictly prohibited under this license.
