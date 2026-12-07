import Foundation
import AVFoundation
import Speech
import os

/// Result for a single transcribed audio/video input file before unifying across the batch.
public struct FileTranscriptResult: Sendable {
    public let filename: String
    public let text: String
    public let durationSeconds: Double
    public let engineUsed: String
}

/// Strictly 100% On-Device Speech-to-Text engine (Zero Network / Zero API Calls).
/// - On iOS 26+ (Swift 6.2+ SDK), runs Apple's local Neural Engine `SpeechAnalyzer` + `SpeechTranscriber`
///   with offline `Preset.offlineTranscription`.
/// - On iOS 17–25 (or additional offline locales), runs `SFSpeechRecognizer` with `requiresOnDeviceRecognition = true`
///   strictly enforced across `vDSP`-aligned silence chunks—audio never leaves the iPhone.
public enum SpeechTranscriptionEngine {

    /// Returns recognition locales that support strictly offline on-device recognition, sorted by display name.
    public static func supportedLocales() -> [Locale] {
        let allLocales = Array(SFSpeechRecognizer.supportedLocales())
        let offlineCapable = allLocales.filter { locale in
            SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition == true
        }
        let source = offlineCapable.isEmpty ? allLocales : offlineCapable
        return source.sorted { lhs, rhs in
            let lName = Locale.current.localizedString(forIdentifier: lhs.identifier) ?? lhs.identifier
            let rName = Locale.current.localizedString(forIdentifier: rhs.identifier) ?? rhs.identifier
            return lName.localizedCaseInsensitiveCompare(rName) == .orderedAscending
        }
    }

    /// Requests Speech Recognition permission when required by on-device `SFSpeechRecognizer`.
    public static func ensureSpeechAuthorization() async throws {
        let currentStatus = SFSpeechRecognizer.authorizationStatus()
        switch currentStatus {
        case .authorized:
            return
        case .denied, .restricted:
            throw ToolboxExecutionError.speechAuthorizationDenied
        case .notDetermined:
            let grantedStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { newStatus in
                    continuation.resume(returning: newStatus)
                }
            }
            guard grantedStatus == .authorized else {
                throw ToolboxExecutionError.speechAuthorizationDenied
            }
        @unknown default:
            return
        }
    }

    /// Transcribes a single audio or video file strictly locally on Apple Silicon hardware.
    public static func transcribeFile(
        item: InputFileItem,
        locale: Locale,
        includeTimestamps: Bool,
        onSubProgress: @escaping @Sendable (_ fraction: Double, _ engineLabel: String) -> Void
    ) async throws -> FileTranscriptResult {
        try Task.checkCancellation()

        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let modernResult = try await tryModernOfflineSpeechAnalyzer(
                item: item,
                requestedLocale: locale,
                includeTimestamps: includeTimestamps,
                onSubProgress: onSubProgress
            ) {
                return modernResult
            }
        }
        #endif

        // Strict offline SFSpeechRecognizer path (`requiresOnDeviceRecognition = true` always enforced)
        try await ensureSpeechAuthorization()
        return try await transcribeOfflineWithSFSpeechRecognizer(
            item: item,
            locale: locale,
            includeTimestamps: includeTimestamps,
            onSubProgress: onSubProgress
        )
    }

    // MARK: - iOS 26+ Local Neural Engine SpeechAnalyzer (Installed Offline Models Only)

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func tryModernOfflineSpeechAnalyzer(
        item: InputFileItem,
        requestedLocale: Locale,
        includeTimestamps: Bool,
        onSubProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> FileTranscriptResult? {
        guard SpeechTranscriber.isAvailable else {
            return nil
        }
        guard let resolvedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) else {
            return nil
        }

        // Verify the offline speech model is already installed locally on-device so zero network downloads occur.
        let installedLocales = await SpeechTranscriber.installedLocales
        let isInstalledLocally = installedLocales.contains {
            $0.identifier(.bcp47) == resolvedLocale.identifier(.bcp47)
        }
        guard isInstalledLocally else {
            return nil
        }

        let engineLabel = "Local ANE • SpeechAnalyzer (Offline)"
        onSubProgress(0.06, engineLabel)

        let prepared = try await UniversalAudioDecoder.preparePlayableAudioFile(from: item.stagedURL)
        defer {
            if prepared.isTemporary {
                try? FileManager.default.removeItem(at: prepared.audioURL)
            }
        }

        let createdReservation = try await AssetInventory.reserve(locale: resolvedLocale)
        defer {
            if createdReservation {
                Task {
                    _ = await AssetInventory.release(reservedLocale: resolvedLocale)
                }
            }
        }

        let transcriber = SpeechTranscriber(
            locale: resolvedLocale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: includeTimestamps ? [.audioTimeRange] : []
        )

        let audioFile = try AVAudioFile(forReading: prepared.audioURL)
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        onSubProgress(0.18, engineLabel)

        async let collectedLinesTask: [String] = {
            var lines: [String] = []
            for try await result in transcriber.results where result.isFinal {
                let segmentString = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !segmentString.isEmpty else { continue }
                if includeTimestamps {
                    let startSeconds = result.range.start.seconds
                    if startSeconds.isFinite && startSeconds >= 0 {
                        lines.append("[\(formatTimestamp(startSeconds))] \(segmentString)")
                    } else {
                        lines.append(segmentString)
                    }
                } else {
                    lines.append(segmentString)
                }
            }
            return lines
        }()

        if let lastSampleTime = try await analyzer.analyzeSequence(from: audioFile) {
            try await analyzer.finalizeAndFinish(through: lastSampleTime)
        } else {
            await analyzer.cancelAndFinishNow()
        }

        let lines = try await collectedLinesTask
        onSubProgress(1.0, engineLabel)

        let joined = includeTimestamps
            ? lines.joined(separator: "\n")
            : lines.joined(separator: " ")

        return FileTranscriptResult(
            filename: item.originalFilename,
            text: joined,
            durationSeconds: prepared.durationSeconds,
            engineUsed: engineLabel
        )
    }
    #endif

    // MARK: - iOS 17+ Strictly On-Device SFSpeechRecognizer

    private static func transcribeOfflineWithSFSpeechRecognizer(
        item: InputFileItem,
        locale: Locale,
        includeTimestamps: Bool,
        onSubProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> FileTranscriptResult {
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            throw ToolboxExecutionError.speechRecognizerUnavailable(
                "No local speech recognizer available for \(locale.identifier)."
            )
        }

        guard recognizer.supportsOnDeviceRecognition else {
            throw ToolboxExecutionError.speechRecognizerUnavailable(
                "Locale \(locale.identifier) does not have an offline on-device speech model installed. Enable Offline Dictation for this language in iOS Settings > General > Keyboard > Dictation Languages."
            )
        }

        let engineLabel = "Local ANE Speech • 100% On-Device"
        onSubProgress(0.05, "Decoding audio locally via Media Engine…")

        let chunks = try await UniversalAudioDecoder.decodeIntoSilenceAlignedChunks(from: item.stagedURL)
        defer {
            for chunk in chunks where chunk.isTemporary {
                try? FileManager.default.removeItem(at: chunk.fileURL)
            }
        }

        let totalDuration = chunks.reduce(0.0) { $0 + $1.durationSeconds }
        var pieces: [String] = []
        pieces.reserveCapacity(chunks.count)

        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let fraction = 0.1 + (0.88 * Double(index) / Double(max(chunks.count, 1)))
            onSubProgress(fraction, engineLabel)

            let chunkText = try await recognizeSingleChunkStrictlyOffline(
                url: chunk.fileURL,
                recognizer: recognizer
            )
            let trimmed = chunkText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if includeTimestamps {
                    pieces.append("[\(formatTimestamp(chunk.startTimeSeconds))] \(trimmed)")
                } else {
                    pieces.append(trimmed)
                }
            }
        }

        onSubProgress(1.0, engineLabel)
        let combined = includeTimestamps
            ? pieces.joined(separator: "\n")
            : pieces.joined(separator: " ")

        return FileTranscriptResult(
            filename: item.originalFilename,
            text: combined,
            durationSeconds: totalDuration,
            engineUsed: engineLabel
        )
    }

    private static func recognizeSingleChunkStrictlyOffline(
        url: URL,
        recognizer: SFSpeechRecognizer
    ) async throws -> String {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        // Strictly forbid any off-device server transmission:
        request.requiresOnDeviceRecognition = true

        let resumeGuard = OSAllocatedUnfairLock(initialState: false)
        let taskHolder = OSAllocatedUnfairLock<SFSpeechRecognitionTask?>(initialState: nil)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        let shouldResume = resumeGuard.withLock { alreadyResumed -> Bool in
                            guard !alreadyResumed else { return false }
                            alreadyResumed = true
                            return true
                        }
                        if shouldResume {
                            continuation.resume(returning: result.bestTranscription.formattedString)
                        }
                        return
                    }

                    if let error {
                        let shouldResume = resumeGuard.withLock { alreadyResumed -> Bool in
                            guard !alreadyResumed else { return false }
                            alreadyResumed = true
                            return true
                        }
                        if shouldResume {
                            let nsError = error as NSError
                            // Silence-only segments report no speech detected; emit empty string cleanly.
                            if nsError.domain == "kAFAssistantErrorDomain" && (nsError.code == 1110 || nsError.code == 203) {
                                continuation.resume(returning: "")
                            } else {
                                continuation.resume(throwing: error)
                            }
                        }
                    }
                }
                taskHolder.withLock { $0 = task }
            }
        } onCancel: {
            taskHolder.withLock { $0?.cancel() }
        }
    }

    public static func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%02d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}
