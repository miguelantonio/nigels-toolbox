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
        // 62s stereo 44.1 kHz WAV with a dead-silent pause window between 42.5s and 44.0s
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

        // Verify vDSP_rmsqv picked the silent valley [42.5s ... 44.0s] rather than cutting mid-tone at 45.0s or 54.0s
        let firstSplitTime = chunks[0].durationSeconds
        XCTAssertGreaterThanOrEqual(firstSplitTime, 42.3)
        XCTAssertLessThanOrEqual(firstSplitTime, 44.2)

        let totalReconstructedDuration = chunks.reduce(0.0) { $0 + $1.durationSeconds }
        XCTAssertEqual(totalReconstructedDuration, 62.0, accuracy: 0.25)

        // Verify output chunk is 16 kHz mono readable by AVAudioFile
        let firstChunkAudio = try AVAudioFile(forReading: chunks[0].fileURL)
        XCTAssertEqual(firstChunkAudio.processingFormat.sampleRate, 16_000.0, accuracy: 1.0)
        XCTAssertEqual(firstChunkAudio.processingFormat.channelCount, 1)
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
