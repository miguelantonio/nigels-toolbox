import SwiftUI

/// Row representing a queued input file inside a tool workspace, showing media icon, optional role badge
/// (such as BASELINE vs REVISED in Contract Redliner), source badge, extension, and size.
public struct InputQueueRow: View {
    public let index: Int
    public let item: InputFileItem
    public let accentColor: Color
    public let roleLabel: String?

    public init(
        index: Int,
        item: InputFileItem,
        accentColor: Color,
        roleLabel: String? = nil
    ) {
        self.index = index
        self.item = item
        self.accentColor = accentColor
        self.roleLabel = roleLabel
    }

    public var body: some View {
        HStack(spacing: 12) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(accentColor)
                .frame(width: 24, height: 24)
                .background(accentColor.opacity(0.14), in: Circle())

            Image(systemName: item.mediaKind.systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(accentColor)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let roleLabel {
                        Text(roleLabel)
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(accentColor)
                    }

                    Text(item.originalFilename)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 6) {
                    Label(item.sourceOrigin.localizedName, systemImage: item.sourceOrigin.systemImage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Text("•")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Text(item.fileExtensionBadge)
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)

                    Text("•")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Text(item.formattedSize)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)
        }
        .padding(.vertical, 3)
    }
}
