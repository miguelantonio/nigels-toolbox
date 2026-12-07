import SwiftUI
import UIKit

/// In-app Privacy, Free Forever Guarantee, Support Contact, Hardware Architecture & GNU AGPLv3 License sheet.
public struct AboutPrivacySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copiedSupportEmail: Bool = false

    private let supportEmail = "contacto@miguel.cl"
    private let privacyPolicyURLString = "https://miguelantonio.github.io/nigels-toolbox/"
    private let sourceRepoURLString = "https://github.com/miguelantonio/nigels-toolbox"

    public init() {}

    private var appVersionString: String {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
        return L10n.format("Version %@ (%@)", version, build)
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
                                Text(L10n.tr("100% Offline & Private"))
                                    .font(.headline)
                                Text(appVersionString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text(L10n.tr("Every tool in Nigel’s Toolbox—audio transcription with automatic language detection, image & PDF OCR, searchable PDF creation, contract redlining, and photo/video metadata scrubbing—runs 100% locally on your iPhone’s Apple Silicon hardware. Zero cloud APIs, zero servers, zero analytics, and zero data collection."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                    .padding(.vertical, 6)
                }

                Section(L10n.tr("Free Forever & Open Source")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(L10n.tr("Free Forever • No In-App Purchases"), systemImage: "heart.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(L10n.tr("Nigel’s Toolbox is completely free forever—with zero subscriptions, zero ads, zero paywalls, and zero in-app purchases."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("GNU Affero General Public License v3.0 (AGPL-3.0)")
                            .font(.subheadline.weight(.semibold))
                        Text(L10n.tr("Open-source software licensed under AGPL-3.0. You are free to use, study, modify, and share the source code under the terms of the AGPL-3.0 license."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let repoURL = URL(string: sourceRepoURLString) {
                            Link(destination: repoURL) {
                                Label("github.com/miguelantonio/nigels-toolbox", systemImage: "chevron.left.forwardslash.chevron.right")
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(.vertical, 3)
                }

                Section(L10n.tr("Support & Privacy Policy")) {
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.tr("Support Email"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(supportEmail)
                                    .font(.subheadline.weight(.semibold))
                                    .textSelection(.enabled)
                            }
                        } icon: {
                            Image(systemName: "envelope.fill")
                                .foregroundStyle(.orange)
                        }

                        Spacer()

                        Button {
                            UIPasteboard.general.string = supportEmail
                            copiedSupportEmail = true
                            Task {
                                try? await Task.sleep(nanoseconds: 1_600_000_000)
                                copiedSupportEmail = false
                            }
                        } label: {
                            Label(
                                copiedSupportEmail ? L10n.tr("Copied") : L10n.tr("Copy"),
                                systemImage: copiedSupportEmail ? "checkmark" : "doc.on.doc"
                            )
                            .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if let mailURL = URL(string: "mailto:\(supportEmail)?subject=Nigel's%20Toolbox%20Support") {
                        Link(destination: mailURL) {
                            Label(L10n.tr("Send Email to Support"), systemImage: "paperplane.fill")
                                .font(.subheadline)
                        }
                    }

                    if let policyURL = URL(string: privacyPolicyURLString) {
                        Link(destination: policyURL) {
                            Label(L10n.tr("View Hosted Privacy Policy"), systemImage: "hand.raised.fill")
                                .font(.subheadline)
                        }
                    }
                }

                Section(L10n.tr("On-Device Hardware Frameworks")) {
                    frameworkRow(
                        title: "Speech, NaturalLanguage & Accelerate",
                        detail: L10n.tr("Offline speech transcription, automatic spoken language detection, and vDSP silence splitting."),
                        icon: "waveform.and.mic"
                    )
                    frameworkRow(
                        title: "Vision & ImageIO",
                        detail: L10n.tr("Parallel Neural Engine OCR and EXIF/GPS-free pixel container reconstruction."),
                        icon: "text.viewfinder"
                    )
                    frameworkRow(
                        title: "PDFKit, CoreGraphics & CoreText",
                        detail: L10n.tr("Hybrid vector/OCR PDF extraction and 1:1 selectable OCR PDF generation."),
                        icon: "doc.richtext"
                    )
                    frameworkRow(
                        title: "Compression & OOXML",
                        detail: L10n.tr("Local clause alignment, Myers word diffing, and ECMA-376 redlined .docx creation."),
                        icon: "doc.on.doc.fill"
                    )
                    frameworkRow(
                        title: "AVFoundation Passthrough",
                        detail: L10n.tr("Lossless video stream remuxing that strips QuickTime GPS & timed telemetry tracks."),
                        icon: "film"
                    )
                }

                Section(L10n.tr("Optional Device Permissions")) {
                    permissionRow(
                        title: L10n.tr("Speech Recognition"),
                        detail: L10n.tr("Used strictly in offline on-device mode to auto-detect language and transcribe selected audio or video files.")
                    )
                    permissionRow(
                        title: L10n.tr("Microphone"),
                        detail: L10n.tr("Used only when recording voice clips inside the built-in Audio Recorder.")
                    )
                    permissionRow(
                        title: L10n.tr("Camera"),
                        detail: L10n.tr("Used only when scanning physical pages with the built-in Document Scanner.")
                    )
                    permissionRow(
                        title: L10n.tr("Photos (Add Only)"),
                        detail: L10n.tr("Used only when you tap 'Save to Photos' after scrubbing photo or video metadata.")
                    )
                }
            }
            .navigationTitle(L10n.tr("Privacy & Info"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("Done")) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func frameworkRow(title: String, detail: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(.orange)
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
