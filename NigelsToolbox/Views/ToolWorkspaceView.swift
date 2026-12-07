import SwiftUI
import UniformTypeIdentifiers

/// Unified, distraction-free workspace for any `ToolboxTool`:
/// Multi-source input bar (Files, Google Drive, iOS Recorder, Photos/Videos, Document Scanner)
/// + reorderable input queue + declarative options + strictly 100% local Apple Silicon execution bar.
public struct ToolWorkspaceView: View {
    public let tool: any ToolboxTool
    @Bindable public var router: AppRouter

    @State private var options: ToolExecutionOptions
    @State private var isRunning: Bool = false
    @State private var isImportingPhotos: Bool = false
    @State private var liveProgress: ToolProgress?
    @State private var executionTask: Task<Void, Never>?
    @State private var latestArtifact: ToolOutputArtifact?
    @State private var errorBannerMessage: String?
    @State private var completionHapticCounter: Int = 0

    // Source sheets
    @State private var showingFilesPicker: Bool = false
    @State private var showingGoogleDriveSheet: Bool = false
    @State private var showingAudioRecorderSheet: Bool = false
    @State private var showingPhotosPicker: Bool = false
    @State private var showingCameraScanner: Bool = false

    // Output presentation & sharing
    @State private var showingOutputInspector: Bool = false
    @State private var showingShareSheet: Bool = false
    @State private var showingFileExporter: Bool = false

    private let supportedSpeechLocales = SpeechTranscriptionEngine.supportedLocales()

    public init(tool: any ToolboxTool, router: AppRouter) {
        self.tool = tool
        self.router = router
        self._options = State(initialValue: tool.makeDefaultOptions())
    }

    private var queuedInputs: [InputFileItem] {
        router.inputs(for: tool.id)
    }

    private var isContractRedliner: Bool {
        tool.id == "pdf-contract-redliner"
    }

    /// Broad UTTypes passed to Files / Google Drive document pickers.
    private var pickerContentTypes: [UTType] {
        if tool.acceptedMediaKinds.contains(.audio) {
            return [.audio, .movie, .data]
        }
        if tool.acceptedMediaKinds.contains(.wordDocument) {
            return tool.supportedInputUTTypes + [.data]
        }
        return tool.supportedInputUTTypes
    }

    public var body: some View {
        List {
            inputSourcesSection

            queuedFilesSection

            if !tool.configurableFields.isEmpty {
                optionsSection
            }

            if let errorBannerMessage {
                Section {
                    Label(errorBannerMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(tool.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !queuedInputs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomExecutionBar
        }
        .sensoryFeedback(.success, trigger: completionHapticCounter)
        .dropDestination(for: URL.self) { urls, _ in
            stagePickedURLs(urls, origin: .sharedExternal)
            return true
        }
        // 1. File System Picker
        .sheet(isPresented: $showingFilesPicker) {
            DocumentPickerView(contentTypes: pickerContentTypes, originTag: .files) { urls, origin in
                stagePickedURLs(urls, origin: origin)
            }
        }
        // 2. Google Drive Picker (100% local OS FileProvider staging)
        .sheet(isPresented: $showingGoogleDriveSheet) {
            GoogleDriveImportSheet(
                allowedUTTypes: pickerContentTypes,
                acceptedKinds: tool.acceptedMediaKinds
            ) { importedItems in
                router.appendInputs(importedItems, to: tool.id)
            }
        }
        // 3. Built-in iOS Hardware Audio Recorder
        .sheet(isPresented: $showingAudioRecorderSheet) {
            AudioRecorderSheet { recordedClips in
                router.appendInputs(recordedClips, to: tool.id)
            }
        }
        // 4. Photos & Videos from iOS Photos Library
        .sheet(isPresented: $showingPhotosPicker) {
            PhotosMediaPickerView(
                includeImages: tool.supportsPhotosLibraryImages,
                includeVideos: tool.supportsPhotosLibraryVideos,
                onImportStateChange: { importing in
                    isImportingPhotos = importing
                },
                onImportComplete: { importedItems in
                    router.appendInputs(importedItems, to: tool.id)
                }
            )
        }
        // 5. Hardware Document Camera Scanner
        .fullScreenCover(isPresented: $showingCameraScanner) {
            DocumentCameraScannerView { scannedPages in
                router.appendInputs(scannedPages, to: tool.id)
            }
            .ignoresSafeArea()
        }
        // Output Inspector Sheet
        .sheet(isPresented: $showingOutputInspector) {
            if let artifact = latestArtifact {
                OutputResultSheet(artifact: artifact, accentColor: tool.tint.color)
            }
        }
        // Direct Send to Other Apps Sheet (supports multi-file media batches too!)
        .sheet(isPresented: $showingShareSheet) {
            if let artifact = latestArtifact {
                ActivityShareSheet(activityItems: artifact.allFileURLs)
            }
        }
        // Save to Files / iCloud / Google Drive Exporter
        .fileExporter(
            isPresented: $showingFileExporter,
            document: latestArtifact.map { ArtifactExportDocument(fileURL: $0.fileURL) },
            contentType: latestArtifact?.utType ?? tool.outputUTType,
            defaultFilename: latestArtifact?.fileURL.lastPathComponent ?? "Output"
        ) { _ in }
        .onDisappear {
            if isRunning {
                executionTask?.cancel()
            }
        }
    }

    // MARK: - Sections

    private var inputSourcesSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    sourceActionButton(
                        title: "Files",
                        subtitle: "Local & iCloud",
                        systemImage: "folder.fill",
                        tint: .blue
                    ) {
                        showingFilesPicker = true
                    }

                    sourceActionButton(
                        title: "Google Drive",
                        subtitle: "Google Account",
                        systemImage: "externaldrive.fill.badge.icloud",
                        tint: .teal
                    ) {
                        showingGoogleDriveSheet = true
                    }

                    if tool.supportsAudioRecorder {
                        sourceActionButton(
                            title: "iOS Recorder",
                            subtitle: "Record Mic",
                            systemImage: "mic.circle.fill",
                            tint: .red
                        ) {
                            showingAudioRecorderSheet = true
                        }
                    }

                    if tool.supportsPhotosLibraryImages || tool.supportsPhotosLibraryVideos {
                        let photosTitle: String = {
                            switch (tool.supportsPhotosLibraryImages, tool.supportsPhotosLibraryVideos) {
                            case (true, true):  return "Photos & Videos"
                            case (false, true): return "Videos"
                            default:            return "Photos"
                            }
                        }()

                        sourceActionButton(
                            title: photosTitle,
                            subtitle: "Photos Library",
                            systemImage: tool.supportsPhotosLibraryImages ? "photo.on.rectangle.angled" : "video.fill",
                            tint: .purple
                        ) {
                            showingPhotosPicker = true
                        }
                    }

                    if tool.supportsDocumentScanner && DocumentCameraScannerView.isSupported && tool.id != "media-metadata-cleaner" {
                        sourceActionButton(
                            title: "Scan Pages",
                            subtitle: "Camera OCR",
                            systemImage: "doc.viewfinder",
                            tint: .orange
                        ) {
                            showingCameraScanner = true
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
        } header: {
            HStack {
                Text(isContractRedliner ? "Select Baseline & Revised Documents" : "Add Multiple Input Files")
                Spacer()
                Label("Offline Only", systemImage: "lock.shield.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.green)
                    .textCase(nil)
            }
        } footer: {
            if isContractRedliner {
                Text("Select two PDFs, .docx, .doc, or .rtf files (even mixing PDF vs Word). Document #1 is the Original Baseline; Document #2 is the Revised Draft.")
            } else {
                Text("100% on-device execution—zero API calls or network uploads. You can also send files here from other apps via the iOS Share Sheet.")
            }
        }
    }

    private var queuedFilesSection: some View {
        Section {
            if isImportingPhotos {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Staging selected media locally from Photos…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if queuedInputs.isEmpty && !isImportingPhotos {
                VStack(spacing: 8) {
                    Image(systemName: tool.systemImage)
                        .font(.system(size: 28))
                        .foregroundStyle(tool.tint.color.opacity(0.75))
                    Text(isContractRedliner ? "Select 2 Contracts to Redline" : "No Input Files Queued")
                        .font(.subheadline.weight(.semibold))
                    Text(
                        isContractRedliner
                            ? "Pick Baseline (#1) and Revised (#2) PDFs or Word Docs above."
                            : "Select multiple files above or drop files here."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                ForEach(Array(queuedInputs.enumerated()), id: \.element.id) { index, item in
                    InputQueueRow(
                        index: index,
                        item: item,
                        accentColor: tool.tint.color,
                        roleLabel: roleBadge(forIndex: index)
                    )
                }
                .onDelete { offsets in
                    router.removeInputs(at: offsets, for: tool.id)
                }
                .onMove { source, destination in
                    router.moveInputs(from: source, to: destination, for: tool.id)
                }
            }
        } header: {
            HStack {
                Text("Input Queue (\(queuedInputs.count))")
                Spacer()
                if isContractRedliner && queuedInputs.count >= 2 {
                    Button {
                        router.moveInputs(from: IndexSet(integer: 0), to: 2, for: tool.id)
                    } label: {
                        Label("Swap 1↔2", systemImage: "arrow.up.arrow.down")
                            .font(.caption.weight(.semibold))
                    }
                    .textCase(nil)
                    .padding(.trailing, 8)
                }
                if !queuedInputs.isEmpty {
                    Button("Clear All", role: .destructive) {
                        router.clearInputs(for: tool.id)
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                }
            }
        }
    }

    private func roleBadge(forIndex index: Int) -> String? {
        guard isContractRedliner else { return nil }
        switch index {
        case 0: return "BASELINE"
        case 1: return "REVISED"
        default: return "IGNORED"
        }
    }

    private var optionsSection: some View {
        Section("Tool Options") {
            ForEach(tool.configurableFields, id: \.self) { field in
                optionControl(for: field)
            }
        }
    }

    @ViewBuilder
    private func optionControl(for field: ToolOptionField) -> some View {
        switch field {
        case .speechLocale:
            Picker("Speech Language", selection: $options.speechLocaleIdentifier) {
                Text("Auto-Detect Language")
                    .tag("auto")
                Divider()
                Text("Device Default (\(Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? Locale.current.identifier))")
                    .tag("system")
                Divider()
                ForEach(supportedSpeechLocales, id: \.identifier) { locale in
                    Text(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier)
                        .tag(locale.identifier)
                }
            }

        case .includeSectionHeaders:
            Toggle(isContractRedliner ? "Include Summary Header Block" : "Include File & Page Headers", isOn: $options.includeSectionHeaders)

        case .includeTimestamps:
            Toggle("Include Audio Timestamps", isOn: $options.includeTimestamps)

        case .ocrRecognitionSpeed:
            Picker("OCR Engine Mode", selection: $options.ocrSpeed) {
                ForEach(OCRRecognitionSpeed.allCases) { speed in
                    Text(speed.rawValue).tag(speed)
                }
            }

        case .usesLanguageCorrection:
            Toggle("Neural Language Correction", isOn: $options.usesLanguageCorrection)

        case .pdfGenerationStyle:
            Picker("PDF Layout", selection: $options.pdfStyle) {
                ForEach(PDFGenerationStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }

        case .pdfImageQuality:
            if options.pdfStyle == .searchableImageScan {
                Picker("Scan Compression", selection: $options.pdfImageQuality) {
                    ForEach(PDFImageCompressionQuality.allCases) { quality in
                        Text(quality.rawValue).tag(quality)
                    }
                }
            }

        case .pdfExtractionMode:
            Picker("PDF Text / OCR Mode", selection: $options.pdfExtractionMode) {
                ForEach(PDFTextExtractionMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }

        case .redlineMarkupStyle:
            Picker("DOCX Redline Format", selection: $options.redlineMarkupStyle) {
                ForEach(RedlineMarkupStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }

        case .metadataCleanOutputMode:
            Picker("Output Packaging", selection: $options.metadataOutputMode) {
                ForEach(MetadataCleanOutputMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
        }
    }

    // MARK: - Bottom Execution & Output Bar

    private var bottomExecutionBar: some View {
        VStack(spacing: 10) {
            if isRunning, let progress = liveProgress {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(progress.hardwareEngineLabel, systemImage: "cpu.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tool.tint.color)
                        Spacer()
                        Text("\(Int(progress.fractionCompleted * 100))%")
                            .font(.caption.monospacedDigit().weight(.bold))
                    }

                    ProgressView(value: progress.fractionCompleted)
                        .tint(tool.tint.color)

                    HStack {
                        Text(progress.currentStepDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("Cancel", role: .cancel) {
                            executionTask?.cancel()
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                if let artifact = latestArtifact {
                    readyOutputBanner(artifact)
                }

                let needsMoreFiles = queuedInputs.count < tool.minimumRequiredInputs
                Button {
                    runTool()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill")
                        if needsMoreFiles && tool.minimumRequiredInputs == 2 && queuedInputs.count == 1 {
                            Text("Add 1 More Document to Redline")
                                .fontWeight(.semibold)
                        } else {
                            Text("Generate \(tool.outputBadge)")
                                .fontWeight(.semibold)
                            if !queuedInputs.isEmpty {
                                Text("(\(queuedInputs.count) file\(queuedInputs.count == 1 ? "" : "s"))")
                                    .opacity(0.88)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(tool.tint.color)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .disabled(needsMoreFiles || isImportingPhotos)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
    }

    private func readyOutputBanner(_ artifact: ToolOutputArtifact) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                Text(artifact.filename)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text("\(artifact.formattedFileSize) • Processed 100% locally")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Preview") {
                showingOutputInspector = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                showingShareSheet = true
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .tint(tool.tint.color)
            .controlSize(.small)
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func sourceActionButton(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 112, alignment: .leading)
            .padding(10)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func stagePickedURLs(_ urls: [URL], origin: InputSourceOrigin) {
        var added: [InputFileItem] = []
        for url in urls {
            if let staged = try? FileStagingService.stageIncomingURL(url, origin: origin) {
                added.append(staged)
            }
        }
        if added.isEmpty && !urls.isEmpty {
            errorBannerMessage = "Could not access one or more selected files."
        } else {
            errorBannerMessage = nil
            router.appendInputs(added, to: tool.id)
        }
    }

    private func runTool() {
        let inputsSnapshot = queuedInputs
        let optionsSnapshot = options
        let activeTool = tool

        errorBannerMessage = nil
        isRunning = true
        liveProgress = ToolProgress(
            fractionCompleted: 0.01,
            currentStepDescription: "Initializing local Apple Silicon pipeline…",
            processedUnits: 0,
            totalUnits: inputsSnapshot.count,
            hardwareEngineLabel: activeTool.hardwareSummary
        )

        let progressSink: @MainActor @Sendable (ToolProgress) -> Void = { update in
            liveProgress = update
        }

        executionTask = Task {
            do {
                let artifact = try await Task.detached(priority: .userInitiated) {
                    try await activeTool.execute(
                        inputs: inputsSnapshot,
                        options: optionsSnapshot
                    ) { progressUpdate in
                        Task { @MainActor in
                            progressSink(progressUpdate)
                        }
                    }
                }.value

                latestArtifact = artifact
                isRunning = false
                liveProgress = nil
                completionHapticCounter += 1
                showingOutputInspector = true
            } catch is CancellationError {
                isRunning = false
                liveProgress = nil
            } catch {
                isRunning = false
                liveProgress = nil
                errorBannerMessage = error.localizedDescription
            }
        }
    }
}
