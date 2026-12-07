# App Store Submission Copy & Listing Kit — Nigel’s Toolbox

Copy and paste the fields below directly into **App Store Connect** (`https://appstoreconnect.apple.com`).

---

## 1. App Information

- **App Name** *(30 chars max)*: `Nigel’s Toolbox`
- **Subtitle** *(30 chars max)*: `Offline OCR, Redline & Audio` *(28 chars)*
- **Primary Category**: `Productivity`
- **Secondary Category**: `Utilities`
- **Content Rights**: Does not contain, show, or access third-party content (`No`)
- **Age Rating**: `4+` (Select `None` / `No` for all restricted content categories)
- **Export Compliance**: Automatically handled via `ITSAppUsesNonExemptEncryption = NO` in `Info.plist`.

---

## 2. App Privacy ("Nutrition Label")

Because `PrivacyInfo.xcprivacy` is bundled in both `NigelsToolbox` and `NigelsToolboxShareExtension`:
1. In **App Store Connect → App Privacy**, click **Get Started**.
2. Select **"No, we do not collect data from this app."**
3. Save and Publish. Your App Store listing will display Apple’s verified **"Data Not Collected"** badge.

---

## 3. Version 1.0 Listing Copy

### Promotional Text *(170 chars max — editable anytime without a new build)*
`100% offline iPhone utility suite: transcribe audio & video, OCR images & PDFs, generate searchable PDFs, redline PDF/Word contracts into .docx, and scrub GPS/EXIF.` *(165 chars)*

### Keywords *(100 chars max, comma-separated, no spaces)*
`ocr,transcribe,redline,docx,pdf,exif,metadata,gps,scanner,contract,diff,audio,voice,offline,privacy` *(99 chars)*

### Description
```text
Nigel’s Toolbox is a fast, distraction-free iPhone utility suite engineered to run 100% locally on Apple Silicon. Every tool runs offline on your iPhone’s Neural Engine, Media Engine, and CPU—with zero accounts, zero subscriptions, zero trackers, and zero external API calls.

SIX HARDWARE-ACCELERATED TOOLS IN ONE SEARCHABLE APP:

1. Audio & Video Transcriber → Unified .TXT
• Transcribe multiple audio files of almost any extension (.m4a, .mp3, .wav, .flac, .caf, .aac, .ogg, .opus, .aiff, .amr) plus video tracks (.mov, .mp4) into one clean unified .txt file.
• Record voice notes directly with the built-in hardware Audio Recorder, pick videos from Photos, or share recordings straight from Voice Memos.
• Uses 100% on-device Apple Speech Recognition with SIMD silence-aligned audio splitting.

2. Images OCR → Unified .TXT
• Extract accurate, reading-order text across multiple photos, receipts, whiteboards, or camera scans into a single unified .txt document.

3. Images → Unified Searchable Text .PDF
• Combine multiple photos or scanned pages into one compact PDF with an embedded 1:1 selectable & searchable OCR text layer—or export as a clean reflowed typography PDF.

4. PDFs Text & OCR → Unified .TXT
• Hybrid extraction across multiple PDFs: instant digital vector extraction on native pages paired with automatic 216 DPI Neural Engine Vision OCR on scanned pages.

5. iPhone-Native Contract Redliner → Redlined .DOCX
• Compare any two .pdf, .docx, .doc, .rtf, or .txt agreements—even comparing a Word draft against a scanned PDF—and generate a genuine redlined .docx document locally.
• Choose between Universal Legal Blackline (red strikethrough + bold blue underline + margin change-bars) or native Microsoft Word Track Changes (<w:ins> / <w:del>).

6. Photo & Video Metadata Cleaner
• Scrub hidden GPS coordinates, EXIF camera/lens serial numbers, MakerApple UUIDs, IPTC tags, QuickTime ISO6709 location atoms, and timed telemetry tracks locally—without re-encoding video quality.

SEAMLESS iOS WORKFLOW:
• Import multiple files from Files, iCloud Drive, Google Drive (via iOS Files Provider), Photos, Camera Scanner, or the built-in Audio Recorder.
• Share files directly INTO Nigel’s Toolbox from Mail, Messages, Voice Memos, Photos, Word, Pages, or Safari, and export unified outputs to any app.
```

---

## 4. App Review Information (Notes for Reviewer)

Paste this into **App Store Connect → Version → App Review Information → Notes** (no sign-in credentials are required):

```text
No account or sign-in is required. All 6 tools execute 100% offline on-device with zero external servers.

Quick Reviewer Testing Guide:
1. Searchable Tools: Use the search bar on the home screen (e.g., type "docx", "exif", or "mp3") to filter tools.
2. Audio Transcriber: Tap "Audio Transcriber" -> "iOS Recorder" to record a short voice clip (requests Microphone permission), tap "Add to Queue", then tap "Generate Unified .TXT" (requests Speech Recognition permission for strictly offline on-device transcription). Note: Ensure an offline dictation language (such as English US) is present on the test device.
3. Images OCR & Searchable PDF: Tap "Images to Text PDF" -> "Photos" (or "Scan Pages" with Camera) -> select 1+ images -> tap "Generate Unified .PDF".
4. Contract Redliner: Tap "Contract Redliner" -> select any two PDF or .docx documents -> tap "Generate Redlined .DOCX" to inspect the visual redline and QuickLook .docx output.
5. Photo & Video Metadata Cleaner: Tap "Photo & Video Metadata Cleaner" -> "Photos & Videos" -> select photos/videos -> tap "Generate Cleaned Media", then optionally tap "Save to Photos" (requests Add-Only Photos permission).
6. Share Extension: Select photos, PDFs, or audio recordings in Files or Photos -> Share -> "Nigel’s Toolbox" to route files directly into a compatible tool.
```
