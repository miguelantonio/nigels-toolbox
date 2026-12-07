import SwiftUI

/// History drawer allowing users to preview, share, or clean up previously generated local files
/// stored inside `Documents/GeneratedOutputs` without leaving Nigel's Toolbox.
public struct RecentOutputsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var outputs: [SavedOutputItem] = []
    @State private var previewingItem: SavedOutputItem?
    @State private var sharingItem: SavedOutputItem?
    @State private var showingClearAllConfirmation: Bool = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if outputs.isEmpty {
                    ContentUnavailableView(
                        L10n.tr("No Recent Outputs"),
                        systemImage: "tray",
                        description: Text(L10n.tr("Generated files appear here so you can preview or share them anytime."))
                    )
                } else {
                    List {
                        Section {
                            ForEach(outputs) { item in
                                HStack(spacing: 12) {
                                    Button {
                                        previewingItem = item
                                    } label: {
                                        HStack(spacing: 12) {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(Color.accentColor.opacity(0.14))
                                                    .frame(width: 40, height: 40)
                                                Image(systemName: item.systemImage)
                                                    .font(.body.weight(.semibold))
                                                    .foregroundStyle(Color.accentColor)
                                            }

                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(item.filename)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)

                                                HStack(spacing: 6) {
                                                    Text(item.fileExtensionBadge)
                                                        .font(.caption2.monospaced().weight(.semibold))
                                                        .foregroundStyle(.secondary)
                                                    Text("•")
                                                        .font(.caption2)
                                                        .foregroundStyle(.tertiary)
                                                    Text(item.formattedSize)
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                    Text("•")
                                                        .font(.caption2)
                                                        .foregroundStyle(.tertiary)
                                                    Text(item.createdAt, style: .relative)
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)

                                    Spacer(minLength: 4)

                                    Button {
                                        sharingItem = item
                                    } label: {
                                        Image(systemName: "square.and.arrow.up")
                                            .font(.subheadline.weight(.semibold))
                                            .padding(8)
                                            .background(Color(.tertiarySystemFill), in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(L10n.tr("Share"))
                                }
                                .padding(.vertical, 3)
                            }
                            .onDelete { offsets in
                                for index in offsets {
                                    FileStagingService.deleteSavedOutput(outputs[index])
                                }
                                outputs.remove(atOffsets: offsets)
                            }
                        } header: {
                            HStack {
                                Text(L10n.format("Saved Locally (%lld)", outputs.count))
                                Spacer()
                                Button(L10n.tr("Clear All"), role: .destructive) {
                                    showingClearAllConfirmation = true
                                }
                                .font(.caption.weight(.semibold))
                                .textCase(nil)
                            }
                        } footer: {
                            Text(L10n.tr("Also available in the iOS Files app under On My iPhone > Nigel’s Toolbox."))
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(L10n.tr("Recent Outputs"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("Done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                outputs = FileStagingService.listSavedOutputs()
            }
            .confirmationDialog(
                L10n.tr("Delete all saved outputs from this device?"),
                isPresented: $showingClearAllConfirmation,
                titleVisibility: .visible
            ) {
                Button(L10n.tr("Delete All Outputs"), role: .destructive) {
                    FileStagingService.clearAllSavedOutputs()
                    outputs = []
                }
                Button(L10n.tr("Cancel"), role: .cancel) {}
            }
            .sheet(item: $previewingItem) { item in
                SavedOutputPreviewSheet(item: item)
            }
            .sheet(item: $sharingItem) { item in
                ActivityShareSheet(activityItems: [item.fileURL])
            }
        }
    }
}

/// Self-contained QuickLook modal with an integrated Share sheet (eliminates timed sheet-swap races).
private struct SavedOutputPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: SavedOutputItem
    @State private var showingShareSheet: Bool = false

    var body: some View {
        NavigationStack {
            QuickLookPreviewView(urls: [item.fileURL])
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(item.filename)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showingShareSheet = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel(L10n.tr("Share"))
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.tr("Done")) {
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
                .sheet(isPresented: $showingShareSheet) {
                    ActivityShareSheet(activityItems: [item.fileURL])
                }
        }
    }
}
