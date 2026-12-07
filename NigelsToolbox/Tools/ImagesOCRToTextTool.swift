import Foundation
import UniformTypeIdentifiers

/// Tool 2: Extracts optical character recognition (OCR) text across multiple photos/images
/// into a single unified UTF-8 `.txt` document using parallel Apple Neural Engine Vision pipelines.
public struct ImagesOCRToTextTool: ToolboxTool {
    public let id = "images-ocr-txt"
    public var title: String { L10n.tr("Images OCR to TXT") }
    public var subtitle: String { L10n.tr("Recognize text across multiple images into a single unified .txt") }
    public let systemImage = "text.viewfinder"
    public let tint: ToolTint = .teal
    public let category: ToolCategory = .visionAndOCR
    public let searchKeywords: [String] = [
        "image", "images", "photo", "photos", "ocr", "scan", "text", "txt",
        "heic", "jpg", "jpeg", "png", "webp", "screenshot", "receipt", "notes", "extract",
        "foto", "fotos", "imagen", "texto", "escanear"
    ]
    public let acceptedMediaKinds: Set<InputMediaKind> = [.image]
    public let configurableFields: [ToolOptionField] = [
        .ocrRecognitionSpeed,
        .usesLanguageCorrection,
        .includeSectionHeaders
    ]
    public var outputBadge: String { L10n.tr("Unified .TXT") }
    public let outputUTType: UTType = .utf8PlainText
    public var hardwareSummary: String { L10n.tr("Parallel Vision ANE + ImageIO") }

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
        let total = inputs.count
        let lanes = HardwareExecutionMonitor.optimalVisionConcurrency
        let engineLabel = "Vision ANE • \(lanes)x Parallel Lane\(lanes == 1 ? "" : "s")"

        onProgress(
            ToolProgress(
                fractionCompleted: 0.02,
                currentStepDescription: "Preparing \(total) image(s) for Vision OCR…",
                processedUnits: 0,
                totalUnits: total,
                hardwareEngineLabel: engineLabel
            )
        )

        let results = try await VisionOCREngine.recognizeImages(
            items: inputs,
            speed: options.ocrSpeed,
            usesLanguageCorrection: options.usesLanguageCorrection
        ) { completed, count, filename in
            onProgress(
                ToolProgress(
                    fractionCompleted: Double(completed) / Double(max(count, 1)),
                    currentStepDescription: "Recognized \(filename) (\(completed)/\(count))",
                    processedUnits: completed,
                    totalUnits: count,
                    hardwareEngineLabel: engineLabel
                )
            )
        }

        var sections: [String] = []
        sections.reserveCapacity(results.count)
        for (idx, itemResult) in results.enumerated() {
            let trimmed = itemResult.assembledText.trimmingCharacters(in: .whitespacesAndNewlines)
            if options.includeSectionHeaders {
                let header = "========================================\nIMAGE \(idx + 1): \(itemResult.filename)\n========================================"
                sections.append("\(header)\n\n\(trimmed.isEmpty ? "[No text detected]" : trimmed)")
            } else if !trimmed.isEmpty {
                sections.append(trimmed)
            }
        }

        let unifiedText = sections.joined(separator: "\n\n\n")
        let outputURL = FileStagingService.makeOutputFileURL(prefix: "Unified_Image_OCR", fileExtension: "txt")

        do {
            try Data(unifiedText.utf8).write(to: outputURL, options: .atomic)
        } catch {
            throw ToolboxExecutionError.outputWriteFailed(error.localizedDescription)
        }

        let elapsed = Date().timeIntervalSince(startClock)
        let words = unifiedText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count

        return ToolOutputArtifact(
            fileURL: outputURL,
            filename: outputURL.lastPathComponent,
            utType: .utf8PlainText,
            previewText: unifiedText,
            metrics: [
                OutputMetric(label: "Images", value: "\(total)"),
                OutputMetric(label: "Words", value: "\(words)"),
                OutputMetric(label: "ANE Lanes", value: "\(lanes)x"),
                OutputMetric(label: "Elapsed", value: String(format: "%.1fs", elapsed))
            ],
            elapsedSeconds: elapsed
        )
    }
}
