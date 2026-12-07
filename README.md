# Nigel’s Toolbox for iOS

An extensible, searchable, **strictly 100% local on-device** utility app for iPhone built with **SwiftUI**, **Swift Structured Concurrency**, **Speech**, **Vision**, **AVFoundation**, **Accelerate (`vDSP`)**, **Compression**, **ImageIO**, **PDFKit**, and **CoreText**.

> **Strict Zero-API-Call Guarantee**: Nigel’s Toolbox contains **zero** `URLSession`, `URLRequest`, `WKWebView`, or cloud API calls anywhere in its codebase. Every byte of audio, video, image, PDF, and legal contract processing runs offline on your iPhone’s CPU, GPU, Media Engine, and Neural Engine.

---

## Six Built-In Hardware-Optimal Tools

| Tool | Inputs | Multi-Source Pickers | 100% Local Apple Silicon Pipeline | Output |
| :--- | :--- | :--- | :--- | :--- |
| **1. Audio Transcriber** (`audio-transcriber`) | Audio of almost any extension (`.m4a`, `.mp3`, `.wav`, `.flac`, `.caf`, `.aac`, `.ogg`, `.opus`, `.aiff`, `.amr`, etc.) + Videos (`.mov`, `.mp4`, `.m4v`, `.3gp`) | Files, Google Drive, **iOS Audio Recorder**, **Videos from Photos**, Share Sheet | **iOS 26+**: Installed offline `SpeechAnalyzer` + `SpeechTranscriber` on ANE.<br>**iOS 17–25**: Strict `requiresOnDeviceRecognition = true` `SFSpeechRecognizer` + `AVAssetReader` 16 kHz mono decoder + `Accelerate` `vDSP_rmsqv` silence-valley chunker. | Single unified `.txt` |
| **2. Images OCR to TXT** (`images-ocr-txt`) | Multiple photos & scans (`.heic`, `.jpg`, `.png`, `.webp`, `.tiff`, ProRAW/DNG) | **Photos Library**, Camera Page Scanner, Files, Google Drive, Share Sheet | `ImageIO` hardware thumbnail downsampling + bounded parallel `VNRecognizeTextRequest` Neural Engine lanes + reading-order paragraph reconstruction. | Single unified `.txt` |
| **3. Images to Text PDF** (`images-to-text-pdf`) | Multiple photos & scans | **Photos Library**, Camera Page Scanner, Files, Google Drive, Share Sheet | Streaming `UIGraphicsPDFRenderer.writePDF(to:)` + hardware JPEG XObject compression + **1:1 `CoreText` invisible OCR text selection layer** or **Reflowed Clean Typography PDF**. | Single unified searchable `.pdf` |
| **4. PDFs Text & OCR** (`pdfs-text-ocr-txt`) | Multiple digital or scanned `.pdf` documents | Files, Google Drive, Share Sheet | **Smart Hybrid**: `PDFKit` digital vector fast-path (`< 0.5 ms/page`) + automatic 216 DPI `autoreleasepool` rasterization & Neural Engine `VNRecognizeTextRequest` on scanned pages. | Single unified `.txt` |
| **5. Contract Redliner** (`pdf-contract-redliner`) | Any two `.pdf`, `.docx`, `.doc`, `.rtf`, `.odt`, or `.txt` documents (including cross-format PDF vs Word & scanned PDFs) | Files, Google Drive, Share Sheet (Mail, Word, Pages, WhatsApp) | Local PDF/OCR + native ZIP/OOXML `word/document.xml` + legacy OLE2 `.doc` parser -> Two-tier Jaccard clause alignment & word-level Myers/LCS diff -> Native ECMA-376 `.docx` package writer (`Compression` RFC 1951 DEFLATE) supporting both **Visual Legal Blackline** and **Word Track Changes (`<w:ins>`/`<w:del>`)**. | Redlined `.docx` + in-app color preview |
| **6. Photo & Video Metadata Cleaner** (`media-metadata-cleaner`) | Multiple photos (`.heic`, `.jpg`, `.png`, RAW) & videos (`.mov`, `.mp4`, `.m4v`, `.3gp`) | **Photos & Videos** (Photos Library), Files, Google Drive, Share Sheet | **Photos**: `ImageIO` EXIF-oriented pixel rebuild (`kCGImageDestinationMergeMetadata: false`) wiping GPS, EXIF, MakerApple UUIDs, IPTC, XMP, and embedded thumbnails.<br>**Videos**: `AVMutableComposition` + `AVAssetExportPresetPassthrough` lossless flash remux dropping QuickTime `ISO6709` GPS atoms & frame-level timed `.metadata` telemetry tracks. | Sanitized media files (Save to Photos / Share) or `.zip` bundle |

---

## Receiving & Sending Files Across Apps
- **Receive Files Into Nigel’s Toolbox**:
  1. **Native Share Extension (`NigelsToolboxShareExtension`)**: Share multiple items from **Photos**, **Voice Memos**, **Files**, **Google Drive**, **Mail**, **Word**, **Pages**, **Safari**, or **WhatsApp** -> tap **Nigel’s Toolbox** -> pick the target tool.
  2. **System "Open In" (`CFBundleDocumentTypes` + `onOpenURL`)**: Handles `.pdf`, `.docx`, `.doc`, `.rtf`, audio, video, and image handoffs with burst coalescing.
  3. **Drag & Drop**: Drop files onto the Home screen or any Tool Workspace.
- **Send Outputs Out to Other Apps**:
  1. **Send to App (`UIActivityViewController`)**: Export `.txt`, `.pdf`, `.docx`, `.zip`, or batch-cleaned photos/videos to Microsoft Word, Apple Pages, Mail, Messages, Signal, WhatsApp, AirDrop, Notes, or Google Drive.
  2. **Save to Photos (`PHPhotoLibrary`)**: One-tap Camera Roll save for metadata-scrubbed photos and videos.
  3. **Save to Files (`.fileExporter` & `UIFileSharingEnabled`)**: Save directly to On My iPhone, iCloud Drive, Google Drive FileProvider, or external USB-C SSDs.

---

## Extending Nigel’s Toolbox With a New Tool
Implement [`ToolboxTool`](NigelsToolbox/Core/ToolboxTool.swift) and register your struct inside [`ToolRegistry.registerBuiltInTools()`](NigelsToolbox/Core/ToolRegistry.swift):

```swift
registry.register(MyCustomLocalTool())
```

---

## Opening & Running in Xcode

1. Open `NigelsToolbox.xcodeproj` in **Xcode 16+** (or **Xcode 26+** to compile the iOS 26 `SpeechAnalyzer` / `SpeechTranscriber` offline engine path).
2. In **Signing & Capabilities** for `NigelsToolbox` and `NigelsToolboxShareExtension`, select your Apple Developer Team and customize the Bundle Identifier / App Group (`group.com.nigel.toolbox`) if deploying to a physical iPhone.
