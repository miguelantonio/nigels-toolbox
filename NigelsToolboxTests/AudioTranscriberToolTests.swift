import XCTest
import AVFoundation
@testable import NigelsToolbox

final class AudioTranscriberToolTests: XCTestCase {
    private var workspaceURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        workspaceURL = try TestMediaFixtures.makeTempWorkspace()
    }

    override func tearDownWithError() throws {
        if let workspaceURL {
            try? FileManager.default.removeItem(at: workspaceURL)
        }
        try super.tearDownWithError()
    }

    func testSilenceAlignedChunkerFindsQuietPauseUsingAccelerateVDSP() async throws {
        let wavURL = try TestMediaFixtures.makeStereoWAVWithSilentPause(
            totalDurationSeconds: 62.0,
            silentWindow: 42.5...44.0,
            filename: "Lecture_62s.wav",
            in: workspaceURL
        )

        let chunks = try await UniversalAudioDecoder.decodeIntoSilenceAlignedChunks(
            from: wavURL,
            preferredChunkSeconds: 45.0,
            maxChunkSeconds: 54.0
        )
        defer {
            for chunk in chunks where chunk.isTemporary {
                try? FileManager.default.removeItem(at: chunk.fileURL)
            }
        }

        XCTAssertEqual(chunks.count, 2, "62-second file should split into exactly 2 chunks")

        let firstSplitTime = chunks[0].durationSeconds
        XCTAssertGreaterThanOrEqual(firstSplitTime, 42.3)
        XCTAssertLessThanOrEqual(firstSplitTime, 44.2)

        let totalReconstructedDuration = chunks.reduce(0.0) { $0 + $1.durationSeconds }
        XCTAssertEqual(totalReconstructedDuration, 62.0, accuracy: 0.25)

        let firstChunkAudio = try AVAudioFile(forReading: chunks[0].fileURL)
        XCTAssertEqual(firstChunkAudio.processingFormat.sampleRate, 16_000.0, accuracy: 1.0)
        XCTAssertEqual(firstChunkAudio.processingFormat.channelCount, 1)
    }

    func testActiveSpeechProbeSkipsLeadingSilenceForLanguageDetection() async throws {
        // 30-second WAV whose first 10 seconds are completely silent, followed by 20 seconds of active audio
        let wavURL = try TestMediaFixtures.makeStereoWAVWithSilentPause(
            totalDurationSeconds: 30.0,
            silentWindow: 0.0...10.0,
            filename: "LeadingSilence_30s.wav",
            in: workspaceURL
        )

        let probe = try await UniversalAudioDecoder.extractActiveSpeechProbe(
            from: wavURL,
            probeDurationSeconds: 10.0,
            maxScanHorizonSeconds: 30.0
        )
        defer {
            if probe.isTemporary {
                try? FileManager.default.removeItem(at: probe.fileURL)
            }
        }

        XCTAssertEqual(probe.durationSeconds, 10.0, accuracy: 0.2)
        XCTAssertGreaterThanOrEqual(probe.startTimeSeconds, 9.5, "vDSP energy window must skip the 10s silent intro")
    }

    func testLanguageCandidateScoringRanksMatchingSpokenLanguageHighest() {
        let spanishTranscript = "Hola, buenos días a todos, hoy vamos a revisar los puntos principales de nuestra reunión semanal."
        let esScore = SpeechTranscriptionEngine.scoreLanguageCandidate(
            transcript: spanishTranscript,
            meanAcousticConfidence: 0.82,
            candidateLocale: Locale(identifier: "es-CL"),
            isUserPreferred: false
        )
        let enMismatchScore = SpeechTranscriptionEngine.scoreLanguageCandidate(
            transcript: spanishTranscript,
            meanAcousticConfidence: 0.45,
            candidateLocale: Locale(identifier: "en-US"),
            isUserPreferred: true
        )

        XCTAssertGreaterThan(esScore.nlMatchProbability, 0.85)
        XCTAssertGreaterThan(esScore.totalScore, enMismatchScore.totalScore)

        let englishTranscript = "Welcome everyone, today we are reviewing the architecture and hardware optimizations for our mobile project."
        let enScore = SpeechTranscriptionEngine.scoreLanguageCandidate(
            transcript: englishTranscript,
            meanAcousticConfidence: 0.84,
            candidateLocale: Locale(identifier: "en-US"),
            isUserPreferred: false
        )
        let esMismatchScore = SpeechTranscriptionEngine.scoreLanguageCandidate(
            transcript: englishTranscript,
            meanAcousticConfidence: 0.42,
            candidateLocale: Locale(identifier: "es-ES"),
            isUserPreferred: true
        )

        XCTAssertGreaterThan(enScore.nlMatchProbability, 0.85)
        XCTAssertGreaterThan(enScore.totalScore, esMismatchScore.totalScore)
    }

    func testSpeechLocaleOptionsAutoVsSystemVsExplicit() {
        var options = ToolExecutionOptions()
        XCTAssertEqual(options.speechLocaleIdentifier, "auto")
        XCTAssertTrue(options.isAutoDetectSpeechLanguage)
        XCTAssertNil(options.resolvedExplicitLocale)

        options.speechLocaleIdentifier = "system"
        XCTAssertFalse(options.isAutoDetectSpeechLanguage)
        XCTAssertEqual(options.resolvedExplicitLocale, Locale.current)

        options.speechLocaleIdentifier = "es-CL"
        XCTAssertFalse(options.isAutoDetectSpeechLanguage)
        XCTAssertEqual(options.resolvedExplicitLocale?.identifier, "es-CL")
    }

    func testAudioTranscriberRejectsEmptyInputs() async {
        let tool = AudioTranscriberTool()
        XCTAssertTrue(tool.acceptedMediaKinds.contains(.audio))
        XCTAssertTrue(tool.acceptedMediaKinds.contains(.video))

        do {
            _ = try await tool.execute(inputs: [], options: tool.makeDefaultOptions()) { _ in }
            XCTFail("Expected ToolboxExecutionError.noInputFiles")
        } catch let error as ToolboxExecutionError {
            if case .noInputFiles = error {
                // Expected
            } else {
                XCTFail("Unexpected ToolboxExecutionError case: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testUnreadableCorruptAudioFileThrowsCleanError() async throws {
        let corruptURL = workspaceURL.appendingPathComponent("corrupt.opus")
        try Data("NOT_A_VALID_AUDIO_STREAM".utf8).write(to: corruptURL)

        do {
            _ = try await UniversalAudioDecoder.preparePlayableAudioFile(from: corruptURL)
            XCTFail("Expected unreadableMediaFile error on corrupt bytes")
        } catch let error as ToolboxExecutionError {
            if case .unreadableMediaFile = error {
                // Expected clean error
            } else {
                XCTFail("Unexpected ToolboxExecutionError: \(error)")
            }
        }
    }
}
