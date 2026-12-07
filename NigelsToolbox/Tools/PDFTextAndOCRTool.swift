import Foundation
import UniformTypeIdentifiers

/// Tool 4: Extracts both digital vector text and Neural Engine Vision OCR from multiple PDF documents
/// into a single unified UTF-8 `.txt` document.
public struct PDFTextAndOCRTool: ToolboxTool {
    public let id = "pdfs-text-ocr-txt"
    public var title: String { L10n.tr("PDFs Text & OCR") }
    public var subtitle: String { L10n.tr("Extract digital text and Vision OCR from multiple PDFs into one unified .txt") }
    public let systemImage = "doc.text.magnifyingglass"
    public let tint: ToolTint = .blue
    public let category: ToolCategory = .pdfAndDocuments
    public let searchKeywords: [String] = [
        "pdf", "pdfs", "ocr", "text", "txt", "extract", "scanned", "document",
        "book", "paper", "contract", "combine", "unified", "extraer", "texto"
    ]
    public let acceptedMediaKinds: Set<InputMediaKind> = [.pdf]
    public let configurableFields: [ToolOptionField] = [
        .pdfExtractionMode,
        .ocrRecognitionSpeed,
        .usesLanguageCorrection,
        .includeSectionHeaders
    ]
    public var outputBadge: String { L10n.tr("Unified .TXT") }
    public let outputUTType: UTType = .utf8PlainText
    public var hardwareSummary: String { L10n.tr("PDFKit Vector + Vision ANE Hybrid") }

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
        let batchResult = try await PDFProcessingEngine.extractUnifiedTextFromPDFs(
            items: inputs,
            options: options,
            onProgress: onProgress
        )

        let outputURL = FileStagingService.makeOutputFileURL(prefix: "Unified_PDF_Text", fileExtension: "txt")
        do {
            try Data(batchResult.unifiedText.utf8).write(to: outputURL, options: .atomic)
        } catch {
            throw ToolboxExecutionError.outputWriteFailed(error.localizedDescription)
        }

        let elapsed = Date().timeIntervalSince(startClock)
        let wordCount = batchResult.unifiedText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count

        onProgress(
            ToolProgress(
                fractionCompleted: 1.0,
                currentStepDescription: "Unified PDF text extraction complete",
                processedUnits: batchResult.totalPagesProcessed,
                totalUnits: max(batchResult.totalPagesProcessed, 1),
                hardwareEngineLabel: "Completed"
            )
        )

        return ToolOutputArtifact(
            fileURL: outputURL,
            filename: outputURL.lastPathComponent,
            utType: .utf8PlainText,
            previewText: batchResult.unifiedText,
            metrics: [
                OutputMetric(label: "PDFs", value: "\(inputs.count)"),
                OutputMetric(label: "Pages (Dig/OCR)", value: "\(batchResult.digitalPagesCount)/\(batchResult.ocrPagesCount)"),
                OutputMetric(label: "Words", value: "\(wordCount)"),
                OutputMetric(label: "Elapsed", value: String(format: "%.1fs", elapsed))
            ],
            elapsedSeconds: elapsed
        )
    }
}
