import SwiftUI

/// In-app Privacy & Hardware Transparency sheet aiding both users and Apple App Review verification.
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
                                Text("100% On-Device Privacy Guarantee")
                                    .font(.headline)
                                Text(appVersionString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text("Nigel’s Toolbox processes every audio recording, video, photo, PDF, and legal contract strictly locally on your iPhone’s Apple Silicon hardware. Zero data is ever uploaded, logged, tracked, or sent to any external server or API.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                    .padding(.vertical, 6)
                }

                Section("Hardware Frameworks Used Locally") {
                    frameworkRow(
                        title: "Speech & Accelerate (vDSP)",
                        detail: "Offline on-device speech transcription & SIMD silence-boundary audio splitting.",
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
                        detail: "Used exclusively in on-device offline mode to transcribe queued audio and video files."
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
                }
            }
            .navigationTitle("Privacy & Architecture")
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
