import Foundation
import UniformTypeIdentifiers

/// Tool 6: 100% Local Photo & Video Metadata Cleaner.
/// Scrubs GPS coordinates, EXIF camera/lens serials, MakerApple UUIDs, IPTC records, QuickTime ISO6709 location atoms,
/// and timed telemetry `.metadata` tracks strictly on-device with zero quality loss on videos.
public struct MediaMetadataCleanerTool: ToolboxTool {
    public let id = "media-metadata-cleaner"
    public var title: String { L10n.tr("Photo & Video Metadata Cleaner") }
    public var subtitle: String { L10n.tr("Strip GPS, EXIF, MakerApple & video telemetry tracks locally") }
    public let systemImage = "eye.slash.circle.fill"
    public let tint: ToolTint = .emerald
    public let category: ToolCategory = .privacyAndSecurity
    public let searchKeywords: [String] = [
        "metadata", "exif", "gps", "location", "clean", "cleaner", "strip",
        "scrub", "remove", "privacy", "sanitize", "anonymize", "photo", "photos",
        "image", "video", "videos", "heic", "jpg", "jpeg", "png", "mov", "mp4", "quicktime",
        "metadatos", "limpiar", "ubicacion", "privacidad"
    ]
    public let acceptedMediaKinds: Set<InputMediaKind> = [.image, .video]
    public let configurableFields: [ToolOptionField] = [
        .metadataCleanOutputMode
    ]
    public var outputBadge: String { L10n.tr("Cleaned Media") }
    public let outputUTType: UTType = .data
    public var hardwareSummary: String { L10n.tr("ImageIO Rebuild + Passthrough Remux") }

    public init() {}

    public func execute(
        inputs: [InputFileItem],
        options: ToolExecutionOptions,
        onProgress: @escaping @Sendable (ToolProgress) -> Void
    ) async throws -> ToolOutputArtifact {
        guard !inputs.isEmpty else {
            throw ToolboxExecutionError.noInputFiles
        }

        let startClock = Date()
        let result = try await MediaMetadataCleanerEngine.cleanBatch(
            items: inputs,
            options: options,
            onProgress: onProgress
        )
        let elapsed = Date().timeIntervalSince(startClock)

        onProgress(
            ToolProgress(
                fractionCompleted: 1.0,
                currentStepDescription: "Metadata scrubbed & verified locally",
                processedUnits: inputs.count,
                totalUnits: inputs.count,
                hardwareEngineLabel: "Verified Clean"
            )
        )

        let totalOutputs = 1 + result.additionalURLs.count
        let displayFilename = (totalOutputs > 1)
            ? "\(totalOutputs) Cleaned Media Files"
            : result.primaryURL.lastPathComponent

        return ToolOutputArtifact(
            fileURL: result.primaryURL,
            additionalFileURLs: result.additionalURLs,
            filename: displayFilename,
            utType: result.outputUTType,
            previewText: result.auditReportText,
            metrics: [
                OutputMetric(label: "Cleaned", value: "\(inputs.count)"),
                OutputMetric(label: "Tags Stripped", value: "\(result.totalTagsRemoved)"),
                OutputMetric(label: "GPS Wiped", value: "\(result.gpsFilesScrubbed)"),
                OutputMetric(label: "Elapsed", value: String(format: "%.1fs", elapsed))
            ],
            elapsedSeconds: elapsed
        )
    }
}
