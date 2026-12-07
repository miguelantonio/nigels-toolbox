# App Store Submission Copy & Listing Kit — Nigel’s Toolbox

Copy and paste the fields below directly into **App Store Connect** (`https://appstoreconnect.apple.com`).

---

## 1. App Information

- **App Name** *(30 chars max)*: `Nigel’s Toolbox`
- **Subtitle** *(30 chars max)*: `Offline OCR, Redline & Audio` *(28 chars)*
- **Bundle ID**: `cl.miguel.nigelstoolbox`
  - Share Extension: `cl.miguel.nigelstoolbox.ShareExtension`
  - App Group: `group.cl.miguel.nigelstoolbox`
- **Pricing**: **Free** ($0.00 — Free forever, zero In-App Purchases, zero subscriptions)
- **Primary Category**: `Productivity`
- **Secondary Category**: `Utilities`
- **Support URL**: `https://miguelantonio.github.io/nigels-toolbox/#support`
- **Privacy Policy URL**: `https://miguelantonio.github.io/nigels-toolbox/`
- **Support Email**: `contacto@miguel.cl`
- **Languages Supported**: Automatically matches device language across 11 languages (`en`, `es`, `pt-BR`, `fr`, `de`, `it`, `zh-Hans`, `ja`, `ko`, `ar`, `ru`).
- **Content Rights**: Does not contain, show, or access third-party content (`No`)
- **Age Rating**: `4+` (Select `None` / `No` for all restricted content categories)
- **Export Compliance**: Automatically handled via `ITSAppUsesNonExemptEncryption = NO` in `Info.plist`.

---

## 2. App Privacy ("Nutrition Label")

Because `PrivacyInfo.xcprivacy` is bundled in both `NigelsToolbox` and `NigelsToolboxShareExtension` and the app makes zero network calls:
1. In **App Store Connect → App Privacy**, click **Get Started**.
2. Set **Privacy Policy URL** to `https://miguelantonio.github.io/nigels-toolbox/`.
3. Select **"No, we do not collect data from this app."**
4. Save and Publish. Your App Store listing will display Apple’s verified **"Data Not Collected"** badge.

---

## 3. Version 1.0 Listing Copy

### Promotional Text *(170 chars max — editable anytime without a new build)*
`100% offline, free-forever iPhone toolbox: transcribe audio with auto language detection, OCR images & PDFs, build searchable PDFs, redline contracts & strip GPS/EXIF.` *(167 chars)*

### Keywords *(100 chars max, comma-separated, no spaces)*
`ocr,transcribe,redline,docx,pdf,exif,metadata,gps,scanner,contract,diff,audio,voice,offline,privacy` *(99 chars)*

### Description
```text
Nigel’s Toolbox is a fast, distraction-free, free-forever iPhone utility suite engineered to run 100% locally on Apple Silicon. Every tool runs offline on your iPhone’s Neural Engine, Media Engine, and CPU—with zero accounts, zero subscriptions, zero ads, zero in-app purchases, zero trackers, and zero external API calls.

SIX HARDWARE-ACCELERATED TOOLS IN ONE SEARCHABLE APP:

1. Audio & Video Transcriber → Unified .TXT
• Transcribe multiple audio files of almost any extension (.m4a, .mp3, .wav, .flac, .caf, .aac, .ogg, .opus, .aiff, .amr) plus video tracks (.mov, .mp4) into one clean unified .txt file.
• Automatic spoken language detection right inside the language selector, or pick any installed offline language.
• Record voice notes directly with the built-in hardware Audio Recorder, pick videos from Photos, or share recordings straight from Voice Memos.

2. Images OCR → Unified .TXT
• Extract accurate, reading-order text across multiple photos, receipts, whiteboards, or camera scans into a single unified .txt document.

3. Images → Unified Searchable Text .PDF
• Combine multiple photos or scanned pages into one compact PDF with an embedded 1:1 selectable & searchable OCR text layer—or export as a clean reflowed typography PDF.

4. PDFs Text & OCR → Unified .TXT
• Hybrid extraction across multiple PDFs: instant digital vector extraction on native pages paired with automatic 216 DPI Neural Engine Vision OCR on scanned pages.

5. iPhone-Native Contract Redliner → Redlined .DOCX
• Compare any two .pdf, .docx, .doc, .rtf, .odt, or .txt agreements—even comparing a Word draft against a scanned PDF—and generate a genuine redlined .docx document locally.
• Choose between Universal Legal Blackline (red strikethrough + bold blue underline + margin change-bars) or native Microsoft Word Track Changes (<w:ins> / <w:del>).

6. Photo & Video Metadata Cleaner
• Scrub hidden GPS coordinates, EXIF camera/lens serial numbers, MakerApple UUIDs, IPTC tags, QuickTime ISO6709 location atoms, and timed telemetry tracks locally—without re-encoding video quality.

BUILT FOR EVERYDAY USABILITY:
• Free forever with zero in-app purchases, open-source under GNU AGPL-3.0.
• Automatically adapts to your iPhone’s language (English, Español, Português, Français, Deutsch, Italiano, 简体中文, 日本語, 한국어, العربية, Русский).
• Recent Outputs drawer lets you preview, share, or manage previously generated files anytime.
• Share files directly INTO Nigel’s Toolbox from Mail, Messages, Voice Memos, Photos, Word, Pages, or Safari, and export outputs to any app.
```

---

## 4. App Review Information (Notes for Reviewer)

Paste this into **App Store Connect → Version → App Review Information → Notes** (no sign-in credentials are required):

```text
No account or sign-in is required. This app is free forever with zero in-app purchases, and all 6 tools execute 100% offline on-device with zero external servers or API calls.

Contact: contacto@miguel.cl

Quick Reviewer Testing Guide:
1. Searchable Tools & Recent Outputs: Use the search bar on the home screen (e.g., type "docx", "exif", or "mp3") to filter tools, or tap the clock icon for Recent Outputs.
2. Audio Transcriber: Tap "Audio Transcriber" -> "Record Audio" to record a short voice clip (requests Microphone permission), tap "Add to Queue", then tap "Generate Unified .TXT" (requests Speech Recognition permission for strictly offline on-device transcription with Auto-Detect Language).
3. Images OCR & Searchable PDF: Tap "Images to Text PDF" -> "Photos" (or "Scan Pages" with Camera) -> select 1+ images -> tap "Generate Unified .PDF".
4. Contract Redliner: Tap "Contract Redliner" -> select Original (#1) and Revised (#2) PDF or .docx documents -> tap "Compare & Generate Redlined .DOCX" to inspect the visual redline and QuickLook .docx output.
5. Photo & Video Metadata Cleaner: Tap "Photo & Video Metadata Cleaner" -> "Photos & Videos" -> select photos/videos -> tap "Generate Cleaned Media", then optionally tap "Save to Photos" (requests Add-Only Photos permission).
6. Share Extension: Select photos, PDFs, or audio recordings in Files or Photos -> Share -> "Nigel’s Toolbox" to route files directly into a compatible tool.
```
