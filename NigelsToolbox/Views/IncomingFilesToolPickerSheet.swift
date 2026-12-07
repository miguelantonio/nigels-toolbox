import SwiftUI

/// Modal picker shown when external apps send files that match multiple tools
/// (for instance, sharing photos can route to either "Images OCR to TXT" or "Images to Text PDF").
public struct IncomingFilesToolPickerSheet: View {
    public let batch: PendingIncomingBatch
    public let onSelectTool: (any ToolboxTool) -> Void
    public let onCancel: () -> Void

    public init(
        batch: PendingIncomingBatch,
        onSelectTool: @escaping (any ToolboxTool) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.batch = batch
        self.onSelectTool = onSelectTool
        self.onCancel = onCancel
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(batch.compatibleTools.enumerated()), id: \.offset) { _, tool in
                        Button {
                            onSelectTool(tool)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: tool.systemImage)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(tool.tint.color)
                                    .frame(width: 34)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(tool.title)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(tool.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Text(tool.outputBadge)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color(.tertiarySystemFill), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    Text("Choose Tool for \(batch.items.count) Incoming File\(batch.items.count == 1 ? "" : "s")")
                }
            }
            .navigationTitle("Open in Nigel’s Toolbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
