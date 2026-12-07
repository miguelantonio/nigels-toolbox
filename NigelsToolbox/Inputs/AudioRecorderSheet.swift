import SwiftUI
import AVFoundation
import Observation

/// Manages hardware-accelerated iPhone microphone capture (`AVAudioRecorder`) with live dB waveform metering,
/// pause/resume, and multi-take queuing directly into the Audio Transcriber input queue.
@Observable
@MainActor
public final class AudioRecorderController: NSObject, AVAudioRecorderDelegate {
    public enum RecorderState: Equatable {
        case idle
        case recording
        case paused
        case permissionDenied
    }

    public private(set) var state: RecorderState = .idle
    public private(set) var elapsedSeconds: TimeInterval = 0
    public private(set) var meterSamples: [Float] = Array(repeating: 0.08, count: 36)
    public private(set) var recordedClips: [InputFileItem] = []
    public var useLosslessWAV: Bool = false
    public var errorMessage: String?

    private var audioRecorder: AVAudioRecorder?
    private var meterTimer: Timer?
    private var currentClipURL: URL?
    private var clipCounter: Int = 1

    public func startOrResumeRecording() async {
        errorMessage = nil

        if state == .paused, let recorder = audioRecorder {
            recorder.record()
            state = .recording
            startMeterTimer()
            return
        }

        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            state = .permissionDenied
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)

            let ext = useLosslessWAV ? "wav" : "m4a"
            let timestamp = Self.filenameTimestamp()
            let filename = "Recording_\(clipCounter)_\(timestamp).\(ext)"
            let outputURL = FileStagingService.inputsStagingDirectory.appendingPathComponent(filename)

            let settings: [String: Any]
            if useLosslessWAV {
                settings = [
                    AVFormatIDKey: Int(kAudioFormatLinearPCM),
                    AVSampleRateKey: 24_000.0,
                    AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false
                ]
            } else {
                // Hardware AAC encoder on Apple Silicon
                settings = [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 44_100.0,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
                ]
            }

            let recorder = try AVAudioRecorder(url: outputURL, settings: settings)
            recorder.isMeteringEnabled = true
            recorder.delegate = self
            guard recorder.record() else {
                errorMessage = L10n.tr("Could not start hardware audio recorder.")
                return
            }

            self.audioRecorder = recorder
            self.currentClipURL = outputURL
            self.elapsedSeconds = 0
            self.state = .recording
            startMeterTimer()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func pauseRecording() {
        guard state == .recording, let recorder = audioRecorder else { return }
        recorder.pause()
        state = .paused
        stopMeterTimer()
    }

    /// Finalizes the active take and appends it to `recordedClips` so the user can record multiple clips in one session.
    public func finishCurrentClip() {
        guard let recorder = audioRecorder, let url = currentClipURL else { return }
        stopMeterTimer()
        recorder.stop()
        self.audioRecorder = nil
        self.currentClipURL = nil
        self.state = .idle
        self.elapsedSeconds = 0
        self.meterSamples = Array(repeating: 0.08, count: 36)

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard size > 0 else { return }

        let item = InputFileItem(
            stagedURL: url,
            originalFilename: url.lastPathComponent,
            mediaKind: .audio,
            sourceOrigin: .audioRecorder,
            byteSize: size
        )
        recordedClips.append(item)
        clipCounter += 1
    }

    public func cancelActiveTake() {
        stopMeterTimer()
        audioRecorder?.stop()
        if let url = currentClipURL {
            try? FileManager.default.removeItem(at: url)
        }
        audioRecorder = nil
        currentClipURL = nil
        state = .idle
        elapsedSeconds = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startMeterTimer() {
        stopMeterTimer()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampleMeters()
            }
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func sampleMeters() {
        guard let recorder = audioRecorder, state == .recording else { return }
        recorder.updateMeters()
        elapsedSeconds = recorder.currentTime

        // Map decibel range [-55 dB ... 0 dB] into [0.08 ... 1.0] visual bar height
        let power = recorder.averagePower(forChannel: 0)
        let normalized = max(0.08, min(1.0, (power + 55.0) / 55.0))
        meterSamples.removeFirst()
        meterSamples.append(normalized)
    }

    private static func filenameTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HHmmss"
        return formatter.string(from: Date())
    }
}

/// Sleek iOS Voice-Memos-inspired sheet for recording one or more audio clips straight into the tool queue.
public struct AudioRecorderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var controller = AudioRecorderController()
    public let onCommitClips: ([InputFileItem]) -> Void

    public init(onCommitClips: @escaping ([InputFileItem]) -> Void) {
        self.onCommitClips = onCommitClips
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if controller.state == .permissionDenied {
                    ContentUnavailableView(
                        L10n.tr("Microphone Access Needed"),
                        systemImage: "mic.slash.fill",
                        description: Text(L10n.tr("Enable Microphone access in Settings to record voice clips directly into Nigel’s Toolbox."))
                    )
                } else {
                    recorderMainPanel
                }

                if !controller.recordedClips.isEmpty {
                    recordedTakesList
                }

                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle(L10n.tr("Record Audio"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("Cancel")) {
                        controller.cancelActiveTake()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("Add to Queue")) {
                        if controller.state == .recording || controller.state == .paused {
                            controller.finishCurrentClip()
                        }
                        onCommitClips(controller.recordedClips)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(controller.recordedClips.isEmpty && controller.state == .idle)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear {
            if controller.state == .recording || controller.state == .paused {
                controller.cancelActiveTake()
            }
        }
    }

    private var recorderMainPanel: some View {
        VStack(spacing: 18) {
            Picker(L10n.tr("Encoding"), selection: $controller.useLosslessWAV) {
                Text(L10n.tr("Compact (.m4a)")).tag(false)
                Text(L10n.tr("Lossless (.wav)")).tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(controller.state != .idle)

            Text(SpeechTranscriptionEngine.formatTimestamp(controller.elapsedSeconds))
                .font(.system(size: 44, weight: .light, design: .monospaced))
                .foregroundStyle(controller.state == .recording ? .red : .primary)
                .contentTransition(.numericText())

            // Live hardware meter bars
            HStack(alignment: .center, spacing: 4) {
                ForEach(Array(controller.meterSamples.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(controller.state == .recording ? Color.red.gradient : Color.secondary.opacity(0.35).gradient)
                        .frame(width: 5, height: max(6, CGFloat(level) * 68))
                }
            }
            .frame(height: 72)
            .padding(.horizontal, 8)

            if let errorMessage = controller.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 28) {
                if controller.state == .recording {
                    Button {
                        controller.pauseRecording()
                    } label: {
                        Label(L10n.tr("Pause"), systemImage: "pause.circle.fill")
                            .font(.title3.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        Task { await controller.startOrResumeRecording() }
                    } label: {
                        Label(
                            controller.state == .paused ? L10n.tr("Resume") : L10n.tr("Record"),
                            systemImage: "record.circle"
                        )
                        .font(.title3.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }

                if controller.state == .recording || controller.state == .paused {
                    Button {
                        controller.finishCurrentClip()
                    } label: {
                        Label(L10n.tr("Save Clip"), systemImage: "checkmark.circle.fill")
                            .font(.title3.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var recordedTakesList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.format("Recorded Clips (%lld)", controller.recordedClips.count))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(controller.recordedClips) { clip in
                        HStack {
                            Image(systemName: "waveform")
                                .foregroundStyle(.indigo)
                            Text(clip.originalFilename)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                            Text(clip.formattedSize)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .frame(maxHeight: 150)
        }
    }
}
