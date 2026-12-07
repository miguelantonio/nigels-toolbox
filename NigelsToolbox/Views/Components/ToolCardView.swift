import SwiftUI

/// Clean, scannable Apple-HIG card displaying a searchable tool in Nigel's Toolbox without technical jargon.
public struct ToolCardView: View {
    public let tool: any ToolboxTool
    public let queuedCount: Int

    public init(tool: any ToolboxTool, queuedCount: Int = 0) {
        self.tool = tool
        self.queuedCount = queuedCount
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tool.tint.color.opacity(0.14))
                    .frame(width: 50, height: 50)
                Image(systemName: tool.systemImage)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(tool.tint.color)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(tool.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if queuedCount > 0 {
                        Text("\(queuedCount)")
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(tool.tint.color, in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Text(tool.outputBadge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                Text(tool.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
