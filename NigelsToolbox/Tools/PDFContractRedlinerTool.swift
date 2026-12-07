import Foundation
import UniformTypeIdentifiers

/// Tool 5: iPhone-Native PDF & Doc Contract Redliner.
/// Diffs two `.pdf`, `.docx`, `.doc`, `.rtf`, or `.txt` contracts 100% locally on-device
/// (including Vision Neural Engine OCR for scanned PDF contracts) and generates a standards-compliant redlined `.docx`.
public struct PDFContractRedlinerTool: ToolboxTool {
    public let id = "pdf-contract-redliner"
    public var title: String { L10n.tr("Contract Redliner") }
    public var subtitle: String { L10n.tr("Diff two PDFs or Docs locally and generate a redlined .docx") }
    public let systemImage = "doc.on.doc.fill"
    public let tint: ToolTint = .crimson
    public let category: ToolCategory = .contractsAndLegal
    public let searchKeywords: [String] = [
        "contract", "redline", "redliner", "diff", "compare", "comparison",
        "blackline", "track changes", "pdf", "pdfs", "doc", "docs", "docx",
        "rtf", "word", "legal", "clause", "agreement", "markup",
        "contrato", "comparar", "diferencias"
    ]
    public let acceptedMediaKinds: Set<InputMediaKind> = [.pdf, .wordDocument]
    public let configurableFields: [ToolOptionField] = [
        .redlineMarkupStyle,
        .pdfExtractionMode,
        .includeSectionHeaders
    ]
    public var outputBadge: String { L10n.tr("Redlined .DOCX") }
    public var outputUTType: UTType { InputMediaKind.docxUTType }
    public var hardwareSummary: String { L10n.tr("Local Clause Diff + OOXML + ANE OCR") }
    public let minimumRequiredInputs: Int = 2

    public init() {}

    public func execute(
        inputs: [InputFileItem],
        options: ToolExecutionOptions,
        onProgress: @escaping @Sendable (ToolProgress) -> Void
    ) async throws -> ToolOutputArtifact {
        guard inputs.count >= 2 else {
            throw ToolboxExecutionError.insufficientInputFiles(
                minimum: 2,
                context: "Queue Document 1 as Baseline (Original) and Document 2 as Revised"
            )
        }

        let startClock = Date()
        let baselineItem = inputs[0]
        let revisedItem = inputs[1]

        let summary = try await ContractRedlineEngine.generateContractRedlineDOCX(
            baselineItem: baselineItem,
            revisedItem: revisedItem,
            options: options,
            onProgress: onProgress
        )

        let elapsed = Date().timeIntervalSince(startClock)

        onProgress(
            ToolProgress(
                fractionCompleted: 1.0,
                currentStepDescription: "Redlined .docx ready",
                processedUnits: 2,
                totalUnits: 2,
                hardwareEngineLabel: "Completed Locally"
            )
        )

        return ToolOutputArtifact(
            fileURL: summary.docxURL,
            filename: summary.docxURL.lastPathComponent,
            utType: InputMediaKind.docxUTType,
            previewText: summary.plainTextSummary,
            redlinePreview: summary.previewParagraphs,
            metrics: [
                OutputMetric(label: "Changed Clauses", value: "\(summary.modifiedClauses)"),
                OutputMetric(label: "Inserted", value: "+\(summary.insertedWords)w"),
                OutputMetric(label: "Deleted", value: "-\(summary.deletedWords)w"),
                OutputMetric(label: "Elapsed", value: String(format: "%.1fs", elapsed))
            ],
            elapsedSeconds: elapsed
        )
    }
}
