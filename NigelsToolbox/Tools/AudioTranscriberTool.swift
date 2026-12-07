import Foundation
import UniformTypeIdentifiers

/// Tool 1: Transcribes multiple audio files (of almost any extension) as well as video recordings
/// into a single unified UTF-8 `.txt` document using Apple Silicon Neural Engine speech pipelines.
public struct AudioTranscriberTool: ToolboxTool {
    public let id = "audio-transcriber"
    public let title = "Audio Transcriber"
    public let subtitle = "Convert audio & video files of almost any extension into a unified .txt"
    public let systemImage = "waveform.and.mic"
    public let tint: ToolTint = .indigo
    public let category: ToolCategory = .audioAndSpeech
    public let searchKeywords: [String] = [
        "audio", "transcribe", "transcriber", "speech", "voice", "memo", "recorder",
        "mp3", "m4a", "wav", "flac", "caf", "aac", "ogg", "opus", "aiff", "amr",
        "video", "mov", "mp4", "txt", "text", "dictation", "lecture", "meeting"
    ]
    public let acceptedMediaKinds: Set<InputMediaKind> = [.audio, .video]
    public let configurableFields: [ToolOptionField] = [
        .speechLocale,
        .includeTimestamps,
        .includeSectionHeaders
    ]
    public let outputBadge = "Unified .TXT"
    public let outputUTType: UTType = .utf8PlainText
    public let hardwareSummary = "Neural Engine Speech + vDSP Audio"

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
        let totalFiles = inputs.count
        let locale = options.resolvedLocale

        var fileSections: [String] = []
        fileSections.reserveCapacity(totalFiles)
        var cumulativeAudioDuration: Double = 0

        for (index, item) in inputs.enumerated() {
            try Task.checkCancellation()
            let baseProgress = Double(index) / Double(totalFiles)

            onProgress(
                ToolProgress(
                    fractionCompleted: baseProgress,
                    currentStepDescription: "Transcribing \(item.originalFilename) (\(index + 1)/\(totalFiles))…",
                    processedUnits: index,
                    totalUnits: totalFiles,
                    hardwareEngineLabel: "Apple Silicon Media + Speech Engine"
                )
            )

            let result = try await SpeechTranscriptionEngine.transcribeFile(
                item: item,
                locale: locale,
                includeTimestamps: options.includeTimestamps
            ) { fileFraction, engineLabel in
                let overall = (Double(index) + fileFraction) / Double(totalFiles)
                onProgress(
                    ToolProgress(
                        fractionCompleted: overall,
                        currentStepDescription: "Transcribing \(item.originalFilename) (\(index + 1)/\(totalFiles))…",
                        processedUnits: index,
                        totalUnits: totalFiles,
                        hardwareEngineLabel: engineLabel
                    )
                )
            }

            cumulativeAudioDuration += result.durationSeconds
            let body = result.text.trimmingCharacters(in: .whitespacesAndNewlines)

            if options.includeSectionHeaders {
                let durationBadge = SpeechTranscriptionEngine.formatTimestamp(result.durationSeconds)
                let header = "========================================\nFILE \(index + 1): \(result.filename) (\(durationBadge))\n========================================"
                fileSections.append("\(header)\n\n\(body.isEmpty ? "[No speech detected]" : body)")
            } else if !body.isEmpty {
                fileSections.append(body)
            }
        }

        let unifiedText = fileSections.joined(separator: "\n\n\n")
        let outputURL = FileStagingService.makeOutputFileURL(prefix: "Unified_Transcript", fileExtension: "txt")

        do {
            try Data(unifiedText.utf8).write(to: outputURL, options: .atomic)
        } catch {
            throw ToolboxExecutionError.outputWriteFailed(error.localizedDescription)
        }

        let elapsed = Date().timeIntervalSince(startClock)
        let wordCount = unifiedText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count

        onProgress(
            ToolProgress(
                fractionCompleted: 1.0,
                currentStepDescription: "Unified transcript ready",
                processedUnits: totalFiles,
                totalUnits: totalFiles,
                hardwareEngineLabel: "Completed"
            )
        )

        return ToolOutputArtifact(
            fileURL: outputURL,
            filename: outputURL.lastPathComponent,
            utType: .utf8PlainText,
            previewText: unifiedText,
            metrics: [
                OutputMetric(label: "Inputs", value: "\(totalFiles)"),
                OutputMetric(label: "Audio Length", value: SpeechTranscriptionEngine.formatTimestamp(cumulativeAudioDuration)),
                OutputMetric(label: "Words", value: "\(wordCount)"),
                OutputMetric(label: "Elapsed", value: String(format: "%.1fs", elapsed))
            ],
            elapsedSeconds: elapsed
        )
    }
}
