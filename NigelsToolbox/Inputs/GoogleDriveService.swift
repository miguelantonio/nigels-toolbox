import SwiftUI
import UniformTypeIdentifiers

/// Zero-network Google Drive file importer.
/// Uses iOS's OS-sandboxed `NSFileProviderExtension` (`UIDocumentPickerViewController`) so Nigel's Toolbox
/// never embeds OAuth tokens, never opens `URLSession` connections, and processes every imported file 100% locally on-device.
public struct GoogleDriveImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showingSystemDriveFilePicker = false

    public let allowedUTTypes: [UTType]
    public let acceptedKinds: Set<InputMediaKind>
    public let onImportItems: ([InputFileItem]) -> Void

    public init(
        allowedUTTypes: [UTType],
        acceptedKinds: Set<InputMediaKind>,
        onImportItems: @escaping ([InputFileItem]) -> Void
    ) {
        self.allowedUTTypes = allowedUTTypes
        self.acceptedKinds = acceptedKinds
        self.onImportItems = onImportItems
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showingSystemDriveFilePicker = true
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "externaldrive.fill.badge.icloud")
                                .font(.title2)
                                .foregroundStyle(.teal)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Select Multiple Files from Google Drive")
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text("Opens the native iOS Files provider for Google Drive with multi-selection enabled.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 6)
                    }
                } header: {
                    Text("Google Drive FileProvider")
                }

                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("100% Local On-Device Processing")
                                .font(.subheadline.weight(.semibold))
                            Text("Nigel’s Toolbox makes zero external API calls. Files picked from Google Drive are staged locally via iOS FileProvider and processed strictly on your iPhone’s CPU, GPU, and Neural Engine.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.green)
                    }
                    .padding(.vertical, 4)

                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Enabling Google Drive in iOS Picker")
                                .font(.subheadline.weight(.medium))
                            Text("Ensure the Google Drive app is installed on your iPhone, then tap Browse > Locations > Edit in the picker to toggle Google Drive on.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "checklist")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Privacy & Setup")
                }
            }
            .navigationTitle("Google Drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showingSystemDriveFilePicker) {
                DocumentPickerView(contentTypes: allowedUTTypes, originTag: .googleDrive) { urls, origin in
                    var staged: [InputFileItem] = []
                    for url in urls {
                        if let item = try? FileStagingService.stageIncomingURL(url, origin: origin) {
                            staged.append(item)
                        }
                    }
                    onImportItems(staged)
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
