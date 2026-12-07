import SwiftUI

/// In-app Privacy, Cloud Input, Hardware Architecture & Open Non-Commercial License sheet.
public struct AboutPrivacySheet: View {
    @Environment(\.dismiss) private var dismiss

    public init() {}

    private var appVersionString: String {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
        return "Version \(version) (\(build))"
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "lock.shield.fill")
                                .font(.title2)
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("100% On-Device Tool Processing")
                                    .font(.headline)
                                Text(appVersionString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text("All 6 processing tools in Nigel’s Toolbox—audio transcription, language auto-detection, OCR, searchable PDF creation, contract redlining, and photo/video metadata scrubbing—execute 100% locally on your iPhone’s Apple Silicon hardware. Network access is used exclusively when you explicitly sign into your Google Account to browse and download your own files from Google Drive (read-only).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                    .padding(.vertical, 6)
                }

                Section("Free & Non-Commercial License") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("PolyForm Noncommercial License 1.0.0")
                            .font(.subheadline.weight(.semibold))
                        Text("Nigel’s Toolbox is always free to use, study, modify, and share for personal, educational, research, charitable, and noncommercial purposes. Commercial use is prohibited.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }

                Section("Hardware Frameworks Used Locally") {
                    frameworkRow(
                        title: "Speech, NaturalLanguage & Accelerate",
                        detail: "Offline speech transcription, automatic spoken language detection, and vDSP silence splitting.",
                        icon: "waveform.and.mic"
                    )
                    frameworkRow(
                        title: "Vision & ImageIO",
                        detail: "Parallel Neural Engine OCR and EXIF/GPS-free pixel container reconstruction.",
                        icon: "text.viewfinder"
                    )
                    frameworkRow(
                        title: "PDFKit, CoreGraphics & CoreText",
                        detail: "Hybrid vector/OCR PDF extraction and 1:1 selectable OCR PDF generation.",
                        icon: "doc.richtext"
                    )
                    frameworkRow(
                        title: "Compression & OOXML",
                        detail: "Local clause alignment, Myers word diffing, and ECMA-376 redlined .docx creation.",
                        icon: "doc.on.doc.fill"
                    )
                    frameworkRow(
                        title: "AVFoundation Passthrough",
                        detail: "Lossless video stream remuxing that strips QuickTime GPS & timed telemetry tracks.",
                        icon: "film"
                    )
                }

                Section("Why Optional Permissions Are Requested") {
                    permissionRow(
                        title: "Speech Recognition",
                        detail: "Used exclusively in on-device offline mode to auto-detect language and transcribe queued audio/video files."
                    )
                    permissionRow(
                        title: "Microphone",
                        detail: "Used only when recording voice clips inside the built-in iOS Audio Recorder."
                    )
                    permissionRow(
                        title: "Camera",
                        detail: "Used only when scanning physical pages with the built-in Document Scanner."
                    )
                    permissionRow(
                        title: "Photos (Add Only)",
                        detail: "Used only when you tap 'Save to Photos' after scrubbing photo or video metadata."
                    )
                    permissionRow(
                        title: "Google Account (Optional OAuth 2.0 PKCE)",
                        detail: "Used only when you tap 'Google Drive' to browse and download selected files using read-only Drive scope stored in your iPhone Keychain."
                    )
                }
            }
            .navigationTitle("Privacy & License")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func frameworkRow(title: String, detail: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(.indigo)
                .frame(width: 24)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func permissionRow(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.medium))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
