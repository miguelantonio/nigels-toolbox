import Foundation
import AVFoundation
import Speech
import NaturalLanguage
import os

/// Result for a single transcribed audio/video input file before unifying across the batch.
public struct FileTranscriptResult: Sendable {
    public let filename: String
    public let text: String
    public let durationSeconds: Double
    public let detectedLocale: Locale
    public let wasLanguageAutoDetected: Bool
    public let engineUsed: String

    public var languageDisplayName: String {
        Locale.current.localizedString(forIdentifier: detectedLocale.identifier)
            ?? detectedLocale.identifier
    }
}

/// Strictly 100% On-Device Speech-to-Text & Spoken Language Auto-Detection Engine.
/// - Supports **Auto-Detect Language** mode by probing an active 12-second speech slice across installed on-device
///   recognizers and ranking acoustic phoneme confidence + `NLLanguageRecognizer` (`NaturalLanguage`) linguistic coherence.
/// - On iOS 26+ (Swift 6.2+ SDK), prioritizes Apple's local Neural Engine `SpeechAnalyzer` + `SpeechTranscriber`.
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
    /// Pass `explicitLocale = nil` to automatically detect the spoken language of the file on-device.
    public static func transcribeFile(
        item: InputFileItem,
        explicitLocale: Locale?,
        includeTimestamps: Bool,
        onSubProgress: @escaping @Sendable (_ fraction: Double, _ engineLabel: String) -> Void
    ) async throws -> FileTranscriptResult {
        try Task.checkCancellation()

        let resolvedLocale: Locale
        let didAutoDetect: Bool

        if let explicitLocale {
            resolvedLocale = explicitLocale
            didAutoDetect = false
        } else {
            onSubProgress(0.02, "Auto-Detecting Spoken Language Locally…")
            resolvedLocale = try await detectSpokenLocaleOnDevice(for: item) { status in
                onSubProgress(0.04, status)
            }
            didAutoDetect = true
            let langName = Locale.current.localizedString(forIdentifier: resolvedLocale.identifier) ?? resolvedLocale.identifier
            onSubProgress(0.07, "Detected Language: \(langName)")
        }

        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let modernResult = try await tryModernOfflineSpeechAnalyzer(
                item: item,
                requestedLocale: resolvedLocale,
                wasAutoDetected: didAutoDetect,
                includeTimestamps: includeTimestamps,
                onSubProgress: onSubProgress
            ) {
                return modernResult
            }
        }
        #endif

        try await ensureSpeechAuthorization()
        return try await transcribeOfflineWithSFSpeechRecognizer(
            item: item,
            locale: resolvedLocale,
            wasAutoDetected: didAutoDetect,
            includeTimestamps: includeTimestamps,
            onSubProgress: onSubProgress
        )
    }

    // MARK: - 100% On-Device Spoken Language Auto-Detection (Speech + NaturalLanguage)

    /// Selects up to `maxCandidates` distinct base-language offline recognizers installed on the iPhone,
    /// prioritizing the user's `Locale.preferredLanguages` followed by major world languages.
    public static func candidateAutoDetectLocales(maxCandidates: Int = 6) -> [Locale] {
        let offlineLocales = Array(SFSpeechRecognizer.supportedLocales()).filter {
            SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true
        }
        guard !offlineLocales.isEmpty else {
            return [.current]
        }

        var selected: [Locale] = []
        var seenBaseCodes: Set<String> = []

        func baseCode(of locale: Locale) -> String {
            locale.language.languageCode?.identifier.lowercased()
                ?? locale.identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() }
                ?? locale.identifier.lowercased()
        }

        func tryAppendMatching(_ desiredIdentifier: String) {
            guard selected.count < maxCandidates else { return }
            let desiredLocale = Locale(identifier: desiredIdentifier)
            let desiredBase = baseCode(of: desiredLocale)
            guard !seenBaseCodes.contains(desiredBase) else { return }

            // Prefer exact regional match (e.g. es-CL) first, otherwise any offline locale sharing base language ("es")
            if let exact = offlineLocales.first(where: {
                $0.identifier.replacingOccurrences(of: "_", with: "-").caseInsensitiveCompare(
                    desiredIdentifier.replacingOccurrences(of: "_", with: "-")
                ) == .orderedSame
            }) {
                selected.append(exact)
                seenBaseCodes.insert(desiredBase)
            } else if let regionalFallback = offlineLocales.first(where: { baseCode(of: $0) == desiredBase }) {
                selected.append(regionalFallback)
                seenBaseCodes.insert(desiredBase)
            }
        }

        // 1. User's own configured iOS languages (e.g. Spanish + English on a bilingual iPhone)
        for pref in Locale.preferredLanguages {
            tryAppendMatching(pref)
        }

        // 2. High-frequency global languages available offline on the device
        let globalFallbacks = [
            "en-US", "es-ES", "es-MX", "fr-FR", "de-DE", "pt-BR",
            "it-IT", "ja-JP", "zh-CN", "ko-KR", "nl-NL", "ru-RU", "ar-SA"
        ]
        for candidateID in globalFallbacks {
            tryAppendMatching(candidateID)
        }

        return selected.isEmpty ? [offlineLocales[0]] : selected
    }

    /// Pure scoring function combining `NLLanguageRecognizer` linguistic coherence with acoustic segment confidence.
    public static func scoreLanguageCandidate(
        transcript: String,
        meanAcousticConfidence: Double,
        candidateLocale: Locale,
        isUserPreferred: Bool
    ) -> (totalScore: Double, nlMatchProbability: Double, wordCount: Int) {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (0.0, 0.0, 0)
        }

        let words = trimmed.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        let wordCount = words.count

        let nlRecognizer = NLLanguageRecognizer()
        nlRecognizer.processString(trimmed)
        let hypotheses = nlRecognizer.languageHypotheses(withMaximum: 5)

        let candidateBase = candidateLocale.language.languageCode?.identifier.lowercased()
            ?? candidateLocale.identifier.prefix(2).lowercased()

        var nlMatchProb: Double = 0.0
        for (nlLang, prob) in hypotheses {
            let nlCode = nlLang.rawValue.lowercased()
            if nlCode == candidateBase || nlCode.hasPrefix(candidateBase + "-") {
                nlMatchProb = max(nlMatchProb, prob)
            }
        }

        // Some offline models report 0.0 segment confidence when confidence telemetry is omitted; treat 0 as neutral 0.50.
        let effectiveAcoustic = meanAcousticConfidence > 0.001 ? meanAcousticConfidence : 0.50
        let densityScore = min(Double(wordCount) / 16.0, 1.0)
        let preferenceBonus = isUserPreferred ? 0.025 : 0.0

        let composite = (nlMatchProb * 0.58)
            + (effectiveAcoustic * 0.27)
            + (densityScore * 0.15)
            + preferenceBonus

        return (composite, nlMatchProb, wordCount)
    }

    /// Probes an active 12-second speech window on-device across installed offline recognizers to identify the spoken language.
    public static func detectSpokenLocaleOnDevice(
        for item: InputFileItem,
        onSubProgress: @escaping @Sendable (String) -> Void
    ) async throws -> Locale {
        try await ensureSpeechAuthorization()

        let candidates = candidateAutoDetectLocales(maxCandidates: 6)
        if candidates.count == 1 {
            return candidates[0]
        }

        let probe = try await UniversalAudioDecoder.extractActiveSpeechProbe(
            from: item.stagedURL,
            probeDurationSeconds: 12.0,
            maxScanHorizonSeconds: 60.0
        )
        defer {
            if probe.isTemporary {
                try? FileManager.default.removeItem(at: probe.fileURL)
            }
        }

        let preferredBases: Set<String> = Set(
            Locale.preferredLanguages.compactMap {
                Locale(identifier: $0).language.languageCode?.identifier.lowercased()
            }
        )

        var bestLocale = candidates[0]
        var highestScore: Double = -1.0

        for candidate in candidates {
            try Task.checkCancellation()
            guard let recognizer = SFSpeechRecognizer(locale: candidate),
                  recognizer.isAvailable,
                  recognizer.supportsOnDeviceRecognition else {
                continue
            }

            let langLabel = Locale.current.localizedString(forIdentifier: candidate.identifier) ?? candidate.identifier
            onSubProgress("Auto-Detecting Language (Probing \(langLabel))…")

            guard let probeOutcome = try? await recognizeSingleChunkWithConfidence(
                url: probe.fileURL,
                recognizer: recognizer
            ) else {
                continue
            }

            let base = candidate.language.languageCode?.identifier.lowercased() ?? ""
            let scored = scoreLanguageCandidate(
                transcript: probeOutcome.text,
                meanAcousticConfidence: probeOutcome.meanConfidence,
                candidateLocale: candidate,
                isUserPreferred: preferredBases.contains(base)
            )

            if scored.totalScore > highestScore {
                highestScore = scored.totalScore
                bestLocale = candidate
            }

            // Fast early-exit when linguistic & acoustic evidence strongly confirms this language
            if scored.wordCount >= 6 && scored.nlMatchProbability >= 0.88 && scored.totalScore >= 0.76 {
                return candidate
            }
        }

        return bestLocale
    }

    // MARK: - iOS 26+ Local Neural Engine SpeechAnalyzer (Installed Offline Models Only)

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func tryModernOfflineSpeechAnalyzer(
        item: InputFileItem,
        requestedLocale: Locale,
        wasAutoDetected: Bool,
        includeTimestamps: Bool,
        onSubProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> FileTranscriptResult? {
        guard SpeechTranscriber.isAvailable else {
            return nil
        }
        guard let resolvedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) else {
            return nil
        }

        let installedLocales = await SpeechTranscriber.installedLocales
        let isInstalledLocally = installedLocales.contains {
            $0.identifier(.bcp47) == resolvedLocale.identifier(.bcp47)
        }
        guard isInstalledLocally else {
            return nil
        }

        let langName = Locale.current.localizedString(forIdentifier: resolvedLocale.identifier) ?? resolvedLocale.identifier
        let engineLabel = wasAutoDetected
            ? "Local ANE SpeechAnalyzer • Auto (\(langName))"
            : "Local ANE SpeechAnalyzer • \(langName)"
        onSubProgress(0.09, engineLabel)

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
            detectedLocale: resolvedLocale,
            wasLanguageAutoDetected: wasAutoDetected,
            engineUsed: engineLabel
        )
    }
    #endif

    // MARK: - iOS 17+ Strictly On-Device SFSpeechRecognizer

    private static func transcribeOfflineWithSFSpeechRecognizer(
        item: InputFileItem,
        locale: Locale,
        wasAutoDetected: Bool,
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

        let langName = Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
        let engineLabel = wasAutoDetected
            ? "On-Device Speech • Auto (\(langName))"
            : "On-Device Speech • \(langName)"

        onSubProgress(0.08, "Decoding audio locally via Media Engine…")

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
            let fraction = 0.12 + (0.86 * Double(index) / Double(max(chunks.count, 1)))
            onSubProgress(fraction, engineLabel)

            let outcome = try await recognizeSingleChunkWithConfidence(
                url: chunk.fileURL,
                recognizer: recognizer
            )
            let trimmed = outcome.text.trimmingCharacters(in: .whitespacesAndNewlines)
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
            detectedLocale: recognizer.locale,
            wasLanguageAutoDetected: wasAutoDetected,
            engineUsed: engineLabel
        )
    }

    private struct ChunkRecognitionOutcome: Sendable {
        let text: String
        let meanConfidence: Double
    }

    private static func recognizeSingleChunkWithConfidence(
        url: URL,
        recognizer: SFSpeechRecognizer
    ) async throws -> ChunkRecognitionOutcome {
        try Task.checkCancellation()

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = true

        struct RecognitionState {
            var continuation: CheckedContinuation<ChunkRecognitionOutcome, Error>?
            var task: SFSpeechRecognitionTask?
            var cancelled: Bool = false
        }

        let stateLock = OSAllocatedUnfairLock<RecognitionState>(uncheckedState: RecognitionState())

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let alreadyCancelled = stateLock.withLockUnchecked { state -> Bool in
                    if state.cancelled {
                        return true
                    }
                    state.continuation = continuation
                    return false
                }
                if alreadyCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        let cont = stateLock.withLockUnchecked { state -> CheckedContinuation<ChunkRecognitionOutcome, Error>? in
                            let c = state.continuation
                            state.continuation = nil
                            return c
                        }
                        if let cont {
                            let segments = result.bestTranscription.segments
                            let nonZeroConfidences = segments.map { Double($0.confidence) }.filter { $0 > 0.001 }
                            let avgConf = nonZeroConfidences.isEmpty
                                ? 0.0
                                : (nonZeroConfidences.reduce(0.0, +) / Double(nonZeroConfidences.count))
                            cont.resume(
                                returning: ChunkRecognitionOutcome(
                                    text: result.bestTranscription.formattedString,
                                    meanConfidence: avgConf
                                )
                            )
                        }
                        return
                    }

                    if let error {
                        let cont = stateLock.withLockUnchecked { state -> CheckedContinuation<ChunkRecognitionOutcome, Error>? in
                            let c = state.continuation
                            state.continuation = nil
                            return c
                        }
                        if let cont {
                            let nsError = error as NSError
                            if nsError.domain == "kAFAssistantErrorDomain" && (nsError.code == 1110 || nsError.code == 203) {
                                cont.resume(returning: ChunkRecognitionOutcome(text: "", meanConfidence: 0.0))
                            } else {
                                cont.resume(throwing: error)
                            }
                        }
                    }
                }

                let shouldCancelNow = stateLock.withLockUnchecked { state -> Bool in
                    state.task = task
                    return state.cancelled
                }
                if shouldCancelNow {
                    task.cancel()
                }
            }
        } onCancel: {
            let (taskToCancel, contToResume) = stateLock.withLockUnchecked { state -> (SFSpeechRecognitionTask?, CheckedContinuation<ChunkRecognitionOutcome, Error>?) in
                state.cancelled = true
                let t = state.task
                let c = state.continuation
                state.continuation = nil
                return (t, c)
            }
            taskToCancel?.cancel()
            contToResume?.resume(throwing: CancellationError())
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
