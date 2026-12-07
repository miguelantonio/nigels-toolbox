import Foundation
import AVFoundation
import CoreMedia
import Accelerate

/// Represents a normalized 16 kHz mono PCM slice split cleanly on a low-energy silence boundary.
public struct AudioChunkSegment: Sendable {
    public let fileURL: URL
    public let startTimeSeconds: Double
    public let durationSeconds: Double
    public let isTemporary: Bool
}

/// Hardware-accelerated universal audio & video-track decoder.
/// Combines Apple Silicon Media Engine (`AVAssetReader`) with CoreAudio (`AVAudioFile` / `AVAudioConverter`)
/// and SIMD NEON `Accelerate` (`vDSP_rmsqv`) energy-valley detection so audio of almost any extension
/// (plus `.mov` / `.mp4` videos from Photos) decodes cleanly with minimal RAM footprint.
public enum UniversalAudioDecoder {

    public static let targetSampleRate: Double = 16_000.0

    /// Prepares an `AVAudioFile`-readable URL for modern streaming analyzers (such as iOS 26 `SpeechAnalyzer`).
    /// If the input is already directly readable by CoreAudio (`m4a`, `mp3`, `wav`, `flac`, `caf`, `aiff`),
    /// zero intermediate transcoding is performed. If it is a video container (`mov`, `mp4`, `m4v`, `3gp`) or
    /// exotic stream, extracts a compact 16 kHz mono `.caf` audio track via `AVAssetReader`.
    public static func preparePlayableAudioFile(
        from sourceURL: URL
    ) async throws -> (audioURL: URL, isTemporary: Bool, durationSeconds: Double) {
        if let directFile = try? AVAudioFile(forReading: sourceURL), directFile.length > 0 {
            let duration = Double(directFile.length) / max(directFile.processingFormat.sampleRate, 1.0)
            return (sourceURL, false, duration)
        }

        let tempCAF = FileManager.default.temporaryDirectory
            .appendingPathComponent("nt_extracted_\(UUID().uuidString).caf")

        let samples = try await decodeAllSamples16kHzMono(from: sourceURL)
        guard !samples.isEmpty else {
            throw ToolboxExecutionError.unreadableMediaFile(sourceURL.lastPathComponent)
        }

        try writeFloatSamplesToCAF(samples: samples[...], destinationURL: tempCAF)
        let duration = Double(samples.count) / targetSampleRate
        return (tempCAF, true, duration)
    }

    /// Decodes any supported audio or video container into 16 kHz mono PCM `.caf` chunks aligned on natural speech pauses
    /// using `Accelerate` SIMD RMS energy analysis (`vDSP_rmsqv`).
    /// Prevents `SFSpeechRecognizer`'s ~60s utterance window from ever cutting words or truncating multi-hour files.
    public static func decodeIntoSilenceAlignedChunks(
        from sourceURL: URL,
        preferredChunkSeconds: Double = 45.0,
        maxChunkSeconds: Double = 54.0
    ) async throws -> [AudioChunkSegment] {
        // Fast path: if file is short (< 48s) and directly readable as standard audio (not video), avoid re-writing if possible.
        let kind = InputMediaKind.classify(url: sourceURL)
        if kind == .audio,
           let directFile = try? AVAudioFile(forReading: sourceURL),
           directFile.length > 0 {
            let duration = Double(directFile.length) / max(directFile.processingFormat.sampleRate, 1.0)
            if duration <= 48.0 {
                return [
                    AudioChunkSegment(
                        fileURL: sourceURL,
                        startTimeSeconds: 0,
                        durationSeconds: duration,
                        isTemporary: false
                    )
                ]
            }
        }

        let allSamples = try await decodeAllSamples16kHzMono(from: sourceURL)
        guard !allSamples.isEmpty else {
            throw ToolboxExecutionError.unreadableMediaFile(sourceURL.lastPathComponent)
        }

        let sampleRateInt = Int(targetSampleRate)
        let minSplitOffset = Int(36.0 * targetSampleRate)
        let preferredSplitOffset = Int(preferredChunkSeconds * targetSampleRate)
        let maxSplitOffset = Int(maxChunkSeconds * targetSampleRate)

        var chunks: [AudioChunkSegment] = []
        var cursor = 0
        let totalSamples = allSamples.count

        while cursor < totalSamples {
            try Task.checkCancellation()
            let remaining = totalSamples - cursor

            let splitLength: Int
            if remaining <= maxSplitOffset {
                splitLength = remaining
            } else {
                let searchStart = cursor + minSplitOffset
                let searchEnd = min(cursor + maxSplitOffset, totalSamples)
                splitLength = findLowestEnergySplitOffset(
                    in: allSamples,
                    chunkStart: cursor,
                    searchRange: searchStart..<searchEnd,
                    fallbackLength: preferredSplitOffset
                )
            }

            let slice = allSamples[cursor..<(cursor + splitLength)]
            let chunkURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("nt_chunk_\(UUID().uuidString).caf")
            try writeFloatSamplesToCAF(samples: slice, destinationURL: chunkURL)

            let startSec = Double(cursor) / Double(sampleRateInt)
            let durSec = Double(splitLength) / Double(sampleRateInt)
            chunks.append(
                AudioChunkSegment(
                    fileURL: chunkURL,
                    startTimeSeconds: startSec,
                    durationSeconds: durSec,
                    isTemporary: true
                )
            )

            cursor += splitLength
        }

        return chunks
    }

    // MARK: - SIMD Silence Boundary Finder (Accelerate / vDSP)

    /// Scans 100 ms windows across `searchRange` using Apple Silicon NEON `vDSP_rmsqv`
    /// to locate the quietest breath or pause, preventing mid-word splits.
    private static func findLowestEnergySplitOffset(
        in samples: [Float],
        chunkStart: Int,
        searchRange: Range<Int>,
        fallbackLength: Int
    ) -> Int {
        let windowSize = 1_600 // 100 ms at 16 kHz
        let hopSize = 800      // 50 ms stride
        guard searchRange.count > windowSize else {
            return fallbackLength
        }

        var lowestRMS: Float = .greatestFiniteMagnitude
        var bestSplitIndex: Int = chunkStart + fallbackLength

        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            var index = searchRange.lowerBound
            while index + windowSize <= searchRange.upperBound {
                var rms: Float = 0
                vDSP_rmsqv(base.advanced(by: index), 1, &rms, vDSP_Length(windowSize))
                if rms < lowestRMS {
                    lowestRMS = rms
                    bestSplitIndex = index + (windowSize / 2)
                }
                index += hopSize
            }
        }

        return max(bestSplitIndex - chunkStart, windowSize)
    }

    // MARK: - Active Speech Probe Extraction for Auto-Detect Language

    /// Extracts a compact 16 kHz mono `.caf` probe containing the highest-energy spoken window (default 12s)
    /// from the first `maxScanHorizonSeconds` of an audio or video file, skipping leading silence via `vDSP_rmsqv`.
    public static func extractActiveSpeechProbe(
        from sourceURL: URL,
        probeDurationSeconds: Double = 12.0,
        maxScanHorizonSeconds: Double = 60.0
    ) async throws -> AudioChunkSegment {
        let horizonSamples = try await decodeAllSamples16kHzMono(
            from: sourceURL,
            maxDurationSeconds: maxScanHorizonSeconds
        )
        guard !horizonSamples.isEmpty else {
            throw ToolboxExecutionError.unreadableMediaFile(sourceURL.lastPathComponent)
        }

        let targetProbeSamples = max(Int(probeDurationSeconds * targetSampleRate), 1_600)
        let sliceStart: Int
        let sliceLength: Int

        if horizonSamples.count <= targetProbeSamples {
            sliceStart = 0
            sliceLength = horizonSamples.count
        } else {
            // Slide window in 1.0s strides using Accelerate vDSP_rmsqv to find strongest sustained speech window
            let hop = Int(targetSampleRate)
            var bestRMS: Float = -1.0
            var bestOffset = 0

            horizonSamples.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                var offset = 0
                while offset + targetProbeSamples <= horizonSamples.count {
                    var rms: Float = 0
                    vDSP_rmsqv(base.advanced(by: offset), 1, &rms, vDSP_Length(targetProbeSamples))
                    if rms > bestRMS {
                        bestRMS = rms
                        bestOffset = offset
                    }
                    offset += hop
                }
            }
            sliceStart = bestOffset
            sliceLength = targetProbeSamples
        }

        let probeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nt_langprobe_\(UUID().uuidString).caf")
        try writeFloatSamplesToCAF(
            samples: horizonSamples[sliceStart..<(sliceStart + sliceLength)],
            destinationURL: probeURL
        )

        return AudioChunkSegment(
            fileURL: probeURL,
            startTimeSeconds: Double(sliceStart) / targetSampleRate,
            durationSeconds: Double(sliceLength) / targetSampleRate,
            isTemporary: true
        )
    }

    // MARK: - Hardware Decoding (AVAssetReader + CoreAudio Fallback)

    private static func decodeAllSamples16kHzMono(
        from sourceURL: URL,
        maxDurationSeconds: Double? = nil
    ) async throws -> [Float] {
        // Primary pathway: Hardware AVAssetReader (handles .m4a, .mp3, .flac, .wav, .aac, .mov, .mp4, .3gp, .m4v, etc.)
        if let assetSamples = try? await decodeViaAVAssetReader(url: sourceURL, maxDurationSeconds: maxDurationSeconds),
           !assetSamples.isEmpty {
            return assetSamples
        }

        // Secondary pathway: CoreAudio ExtAudioFile + AVAudioConverter (handles raw .caf, .au, .aiff, .amr variants)
        return try decodeViaAVAudioConverter(url: sourceURL, maxDurationSeconds: maxDurationSeconds)
    }

    private static func decodeViaAVAssetReader(
        url: URL,
        maxDurationSeconds: Double? = nil
    ) async throws -> [Float] {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let primaryTrack = audioTracks.first else {
            throw ToolboxExecutionError.unreadableMediaFile(url.lastPathComponent)
        }

        let reader = try AVAssetReader(asset: asset)
        if let maxDurationSeconds, maxDurationSeconds > 0 {
            reader.timeRange = CMTimeRange(
                start: .zero,
                duration: CMTime(seconds: maxDurationSeconds, preferredTimescale: 600)
            )
        }

        let pcmOutputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        let trackOutput = AVAssetReaderTrackOutput(track: primaryTrack, outputSettings: pcmOutputSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else {
            throw ToolboxExecutionError.unreadableMediaFile(url.lastPathComponent)
        }
        reader.add(trackOutput)

        guard reader.startReading() else {
            throw reader.error ?? ToolboxExecutionError.unreadableMediaFile(url.lastPathComponent)
        }

        var accumulated: [Float] = []
        if let maxDurationSeconds {
            accumulated.reserveCapacity(Int(maxDurationSeconds * targetSampleRate))
        } else if let estimatedDuration = try? await asset.load(.duration).seconds,
                  estimatedDuration.isFinite && estimatedDuration > 0 && estimatedDuration < 14_400 {
            accumulated.reserveCapacity(Int(estimatedDuration * targetSampleRate))
        }

        while reader.status == .reading {
            try Task.checkCancellation()
            guard let sampleBuffer = trackOutput.copyNextSampleBuffer() else {
                break
            }
            if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
                let byteLength = CMBlockBufferGetDataLength(blockBuffer)
                let floatCount = byteLength / MemoryLayout<Float>.size
                if floatCount > 0 {
                    let currentCount = accumulated.count
                    accumulated.append(contentsOf: repeatElement(0, count: floatCount))
                    accumulated.withUnsafeMutableBufferPointer { destBuffer in
                        if let destBase = destBuffer.baseAddress {
                            let rawDest = UnsafeMutableRawPointer(destBase.advanced(by: currentCount))
                            _ = CMBlockBufferCopyDataBytes(
                                blockBuffer,
                                atOffset: 0,
                                dataLength: floatCount * MemoryLayout<Float>.size,
                                destination: rawDest
                            )
                        }
                    }
                }
            }
        }

        if reader.status == .failed {
            throw reader.error ?? ToolboxExecutionError.unreadableMediaFile(url.lastPathComponent)
        }

        return accumulated
    }

    private static func decodeViaAVAudioConverter(
        url: URL,
        maxDurationSeconds: Double? = nil
    ) throws -> [Float] {
        let inputFile: AVAudioFile
        do {
            inputFile = try AVAudioFile(forReading: url)
        } catch {
            throw ToolboxExecutionError.unreadableMediaFile(url.lastPathComponent)
        }
        let inputFormat = inputFile.processingFormat
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ),
        let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw ToolboxExecutionError.unreadableMediaFile(url.lastPathComponent)
        }

        let inputFrameCapacity: AVAudioFrameCount = 16_384
        let ratio = targetSampleRate / max(inputFormat.sampleRate, 1.0)
        let outputFrameCapacity = AVAudioFrameCount(Double(inputFrameCapacity) * ratio) + 512

        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: inputFrameCapacity),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputFrameCapacity) else {
            throw ToolboxExecutionError.unreadableMediaFile(url.lastPathComponent)
        }

        let maxSampleLimit = maxDurationSeconds.map { Int($0 * targetSampleRate) }
        var samples: [Float] = []
        var reachedEOF = false

        while !reachedEOF {
            if let maxSampleLimit, samples.count >= maxSampleLimit {
                break
            }
            try Task.checkCancellation()
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if reachedEOF {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try inputFile.read(into: inputBuffer)
                    if inputBuffer.frameLength == 0 {
                        reachedEOF = true
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    outStatus.pointee = .haveData
                    return inputBuffer
                } catch {
                    reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
            }

            if let conversionError {
                throw conversionError
            }

            let frameCount = Int(outputBuffer.frameLength)
            if frameCount > 0, let channelData = outputBuffer.floatChannelData?[0] {
                samples.append(contentsOf: UnsafeBufferPointer(start: channelData, count: frameCount))
            }

            if status == .endOfStream || status == .error {
                break
            }
        }

        return samples
    }

    private static func writeFloatSamplesToCAF(samples: ArraySlice<Float>, destinationURL: URL) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw ToolboxExecutionError.outputWriteFailed("Could not initialize 16 kHz PCM format.")
        }

        let frameCount = AVAudioFrameCount(samples.count)
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channelPtr = pcmBuffer.floatChannelData?[0] else {
            throw ToolboxExecutionError.outputWriteFailed("Could not allocate PCM write buffer.")
        }

        pcmBuffer.frameLength = frameCount
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress {
                channelPtr.update(from: base, count: samples.count)
            }
        }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try? FileManager.default.removeItem(at: destinationURL)
        }

        let outputFile = try AVAudioFile(
            forWriting: destinationURL,
            settings: format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try outputFile.write(from: pcmBuffer)
    }
}
