import SwiftUI

/// Tactile, clean Apple-HIG card displaying a searchable tool in Nigel's Toolbox.
public struct ToolCardView: View {
    public let tool: any ToolboxTool
    public let queuedCount: Int

    public init(tool: any ToolboxTool, queuedCount: Int = 0) {
        self.tool = tool
        self.queuedCount = queuedCount
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tool.tint.color.opacity(0.14))
                    .frame(width: 52, height: 52)
                Image(systemName: tool.systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(tool.tint.color)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(tool.title)
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Spacer()

                    if queuedCount > 0 {
                        Text(L10n.format("%lld queued", queuedCount))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(tool.tint.color.opacity(0.18), in: Capsule())
                            .foregroundStyle(tool.tint.color)
                    }

                    Text(tool.outputBadge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(.secondary)
                }

                Text(tool.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    Image(systemName: "cpu")
                        .font(.caption2)
                        .foregroundStyle(tool.tint.color)
                    Text(tool.hardwareSummary)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 18)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
