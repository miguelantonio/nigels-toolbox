import Foundation
import UniformTypeIdentifiers

/// Tool 3: Converts multiple images/scans into a single unified text-enabled `.pdf` document
/// (either a Searchable Image PDF with an embedded 1:1 CoreText OCR selection layer, or a Clean Typography Text PDF).
public struct ImagesToTextPDFTool: ToolboxTool {
    public let id = "images-to-text-pdf"
    public var title: String { L10n.tr("Images to Text PDF") }
    public var subtitle: String { L10n.tr("Merge multiple images into a unified searchable or reflowed text PDF") }
    public let systemImage = "doc.viewfinder.fill"
    public let tint: ToolTint = .orange
    public let category: ToolCategory = .pdfAndDocuments
    public let searchKeywords: [String] = [
        "image", "images", "photo", "photos", "pdf", "searchable", "text pdf",
        "scan", "document", "merge", "combine", "ocr", "heic", "jpg", "png",
        "unir", "escanear", "documento"
    ]
    public let acceptedMediaKinds: Set<InputMediaKind> = [.image]
    public let configurableFields: [ToolOptionField] = [
        .pdfGenerationStyle,
        .pdfImageQuality,
        .ocrRecognitionSpeed,
        .usesLanguageCorrection
    ]
    public var outputBadge: String { L10n.tr("Unified .PDF") }
    public let outputUTType: UTType = .pdf
    public var hardwareSummary: String { L10n.tr("Vision ANE + CoreGraphics PDF") }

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
        let buildResult = try await PDFProcessingEngine.buildUnifiedTextPDF(
            from: inputs,
            options: options,
            onProgress: onProgress
        )
        let elapsed = Date().timeIntervalSince(startClock)

        onProgress(
            ToolProgress(
                fractionCompleted: 1.0,
                currentStepDescription: "Unified PDF generated",
                processedUnits: inputs.count,
                totalUnits: inputs.count,
                hardwareEngineLabel: "Completed"
            )
        )

        return ToolOutputArtifact(
            fileURL: buildResult.outputURL,
            filename: buildResult.outputURL.lastPathComponent,
            utType: .pdf,
            previewText: buildResult.combinedPlainText,
            metrics: [
                OutputMetric(label: "PDF Pages", value: "\(buildResult.pageCount)"),
                OutputMetric(label: "Indexed Words", value: "\(buildResult.wordCount)"),
                OutputMetric(label: "Mode", value: options.pdfStyle.shortLabel),
                OutputMetric(label: "Elapsed", value: String(format: "%.1fs", elapsed))
            ],
            elapsedSeconds: elapsed
        )
    }
}
