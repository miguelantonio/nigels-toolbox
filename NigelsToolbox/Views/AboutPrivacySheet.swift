import SwiftUI
import UIKit

/// Clean, scannable in-app Privacy, Free Forever Guarantee, Support Contact & GNU AGPL-3.0 License sheet.
public struct AboutPrivacySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copiedSupportEmail: Bool = false
    @State private var showingPermissions: Bool = false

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

                        Text(L10n.tr("All tools run strictly on your iPhone. Zero cloud APIs, zero servers, zero trackers, and zero data collection."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                }

                Section(L10n.tr("Free Forever & Open Source")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(L10n.tr("Free Forever • No In-App Purchases"), systemImage: "heart.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(L10n.tr("No subscriptions, no ads, and no in-app purchases—ever."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("GNU AGPL-3.0")
                            .font(.subheadline.weight(.semibold))
                        Text(L10n.tr("Free to use, study, modify, and share under the GNU AGPL-3.0 open-source license."))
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
                    .padding(.vertical, 2)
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
                                .foregroundStyle(Color.accentColor)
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

                Section {
                    DisclosureGroup(L10n.tr("Optional Device Permissions"), isExpanded: $showingPermissions) {
                        permissionRow(
                            title: L10n.tr("Speech Recognition"),
                            detail: L10n.tr("Offline transcription and language detection.")
                        )
                        permissionRow(
                            title: L10n.tr("Microphone"),
                            detail: L10n.tr("Recording audio clips in the built-in recorder.")
                        )
                        permissionRow(
                            title: L10n.tr("Camera"),
                            detail: L10n.tr("Scanning paper documents for OCR or PDF.")
                        )
                        permissionRow(
                            title: L10n.tr("Photos (Add Only)"),
                            detail: L10n.tr("Saving cleaned photos and videos when requested.")
                        )
                    }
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
