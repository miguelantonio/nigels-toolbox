import SwiftUI
import UniformTypeIdentifiers

/// Unified, thumb-friendly workspace for any `ToolboxTool`:
/// Adaptive multi-source input grid (Files, iOS Audio Recorder, Photos/Videos, Document Camera Scanner),
/// dedicated 2-slot Original vs Revised picker for Contract Redliner, reorderable queue, clean progressive options,
/// and strictly 100% local Apple Silicon execution bar.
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
    @State private var swapHapticCounter: Int = 0
    @State private var showingAdvancedOptions: Bool = false

    // Source sheets
    @State private var showingFilesPicker: Bool = false
    @State private var targetSlotIndexForFilesPicker: Int? = nil
    @State private var showingAudioRecorderSheet: Bool = false
    @State private var showingPhotosPicker: Bool = false
    @State private var showingCameraScanner: Bool = false

    // Output presentation & sharing
    @State private var showingOutputInspector: Bool = false
    @State private var showingShareSheet: Bool = false
    @State private var showingFileExporter: Bool = false

    private let supportedSpeechLocales = SpeechTranscriptionEngine.supportedLocales()

    private struct SourceButtonDescriptor: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let systemImage: String
        let tint: Color
        let action: () -> Void
    }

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

    /// Broad UTTypes passed to the local Files document picker.
    private var pickerContentTypes: [UTType] {
        if tool.acceptedMediaKinds.contains(.audio) {
            return [.audio, .movie, .data]
        }
        if tool.acceptedMediaKinds.contains(.wordDocument) {
            return tool.supportedInputUTTypes + [.data]
        }
        return tool.supportedInputUTTypes
    }

    private var primaryOptionFields: [ToolOptionField] {
        tool.configurableFields.filter { field in
            switch field {
            case .speechLocale, .pdfGenerationStyle, .pdfExtractionMode, .redlineMarkupStyle, .metadataCleanOutputMode:
                return true
            case .includeTimestamps, .includeSectionHeaders, .ocrRecognitionSpeed, .usesLanguageCorrection, .pdfImageQuality:
                return false
            }
        }
    }

    private var secondaryOptionFields: [ToolOptionField] {
        tool.configurableFields.filter { field in
            !primaryOptionFields.contains(field)
        }
    }

    public var body: some View {
        List {
            toolSummaryBannerSection

            if isContractRedliner {
                contractComparisonSlotsSection
            } else {
                inputSourcesGridSection
                queuedFilesSection
            }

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
            if !isContractRedliner && queuedInputs.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomExecutionBar
        }
        .sensoryFeedback(.success, trigger: completionHapticCounter)
        .sensoryFeedback(.impact(weight: .light), trigger: swapHapticCounter)
        .dropDestination(for: URL.self) { urls, _ in
            stagePickedURLs(urls, origin: .sharedExternal, targetSlot: nil)
            return true
        }
        // 1. Local & iCloud Files Picker
        .sheet(isPresented: $showingFilesPicker) {
            let targetSlot = targetSlotIndexForFilesPicker
            DocumentPickerView(contentTypes: pickerContentTypes, originTag: .files) { urls, origin in
                stagePickedURLs(urls, origin: origin, targetSlot: targetSlot)
            }
        }
        // 2. Built-in iOS Hardware Audio Recorder
        .sheet(isPresented: $showingAudioRecorderSheet) {
            AudioRecorderSheet { recordedClips in
                router.appendInputs(recordedClips, to: tool.id)
            }
        }
        // 3. Photos & Videos from iOS Photos Library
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
        // 4. Hardware Document Camera Scanner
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
        // Direct Send to Other Apps Sheet
        .sheet(isPresented: $showingShareSheet) {
            if let artifact = latestArtifact {
                ActivityShareSheet(activityItems: artifact.allFileURLs)
            }
        }
        // Save to Files Exporter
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

    // MARK: - Tool Summary Banner

    private var toolSummaryBannerSection: some View {
        Section {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tool.tint.color.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: tool.systemImage)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(tool.tint.color)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Label(L10n.tr("100% On-Device"), systemImage: "lock.shield.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)

                        Text("•")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)

                        Text(tool.outputBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tool.tint.color)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Dedicated 2-Slot Contract Redliner UI

    private var contractComparisonSlotsSection: some View {
        Section {
            VStack(spacing: 12) {
                contractSlotCard(
                    slotIndex: 0,
                    roleTitle: L10n.tr("1. Original Document"),
                    placeholderSubtitle: L10n.tr("Tap to choose baseline PDF or Word file"),
                    badgeColor: .secondary,
                    item: queuedInputs.indices.contains(0) ? queuedInputs[0] : nil
                )

                HStack(spacing: 12) {
                    Button {
                        router.swapFirstTwoInputs(for: tool.id)
                        swapHapticCounter += 1
                    } label: {
                        Label(L10n.tr("Swap Original ↔ Revised"), systemImage: "arrow.up.arrow.down")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(queuedInputs.count < 2)
                    .opacity(queuedInputs.count < 2 ? 0.45 : 1.0)

                    Spacer()

                    Button {
                        targetSlotIndexForFilesPicker = 0
                        showingFilesPicker = true
                    } label: {
                        Label(L10n.tr("Pick Both"), systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tool.tint.color)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)

                contractSlotCard(
                    slotIndex: 1,
                    roleTitle: L10n.tr("2. Revised Document"),
                    placeholderSubtitle: L10n.tr("Tap to choose updated PDF or Word file"),
                    badgeColor: tool.tint.color,
                    item: queuedInputs.indices.contains(1) ? queuedInputs[1] : nil
                )
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text(L10n.tr("Documents to Compare"))
                Spacer()
                if !queuedInputs.isEmpty {
                    Button(L10n.tr("Clear All"), role: .destructive) {
                        router.clearInputs(for: tool.id)
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                }
            }
        } footer: {
            Text(L10n.tr("Supports .pdf (digital or scanned), .docx, .doc, .rtf, .odt, and .txt—even comparing a PDF against a Word document."))
        }
    }

    private func contractSlotCard(
        slotIndex: Int,
        roleTitle: String,
        placeholderSubtitle: String,
        badgeColor: Color,
        item: InputFileItem?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(roleTitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(badgeColor)
                Spacer()
                if item != nil {
                    Button {
                        targetSlotIndexForFilesPicker = slotIndex
                        showingFilesPicker = true
                    } label: {
                        Text(L10n.tr("Replace"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tool.tint.color)
                    }
                    .buttonStyle(.plain)

                    Text("•")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Button(role: .destructive) {
                        if queuedInputs.indices.contains(slotIndex) {
                            router.removeInputs(at: IndexSet(integer: slotIndex), for: tool.id)
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                targetSlotIndexForFilesPicker = slotIndex
                showingFilesPicker = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: item?.mediaKind.systemImage ?? "plus.circle.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(item != nil ? tool.tint.color : .accentColor)
                        .frame(width: 34, height: 34)
                        .background(
                            (item != nil ? tool.tint.color : Color.accentColor).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        if let item {
                            Text(item.originalFilename)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(item.fileExtensionBadge) • \(item.formattedSize)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(L10n.tr("Choose File…"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(placeholderSubtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    Image(systemName: "folder")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Adaptive Multi-Source Grid (Zero Horizontal Scroll)

    private var availableSourceButtons: [SourceButtonDescriptor] {
        var buttons: [SourceButtonDescriptor] = []

        if tool.supportsAudioRecorder {
            buttons.append(
                SourceButtonDescriptor(
                    id: "recorder",
                    title: L10n.tr("Record Audio"),
                    subtitle: L10n.tr("Built-in Mic"),
                    systemImage: "mic.circle.fill",
                    tint: .red
                ) {
                    showingAudioRecorderSheet = true
                }
            )
        }

        if tool.supportsPhotosLibraryImages || tool.supportsPhotosLibraryVideos {
            let photosTitle: String = {
                switch (tool.supportsPhotosLibraryImages, tool.supportsPhotosLibraryVideos) {
                case (true, true):  return L10n.tr("Photos & Videos")
                case (false, true): return L10n.tr("Videos")
                default:            return L10n.tr("Photos")
                }
            }()

            buttons.append(
                SourceButtonDescriptor(
                    id: "photos",
                    title: photosTitle,
                    subtitle: L10n.tr("Photo Library"),
                    systemImage: tool.supportsPhotosLibraryImages ? "photo.on.rectangle.angled" : "video.fill",
                    tint: .purple
                ) {
                    showingPhotosPicker = true
                }
            )
        }

        if tool.supportsDocumentScanner && DocumentCameraScannerView.isSupported && tool.id != "media-metadata-cleaner" {
            buttons.append(
                SourceButtonDescriptor(
                    id: "scanner",
                    title: L10n.tr("Scan Pages"),
                    subtitle: L10n.tr("Camera Scanner"),
                    systemImage: "doc.viewfinder",
                    tint: .orange
                ) {
                    showingCameraScanner = true
                }
            )
        }

        buttons.append(
            SourceButtonDescriptor(
                id: "files",
                title: L10n.tr("Browse Files"),
                subtitle: L10n.tr("iPhone & iCloud"),
                systemImage: "folder.fill",
                tint: .blue
            ) {
                targetSlotIndexForFilesPicker = nil
                showingFilesPicker = true
            }
        )

        return buttons
    }

    private var inputSourcesGridSection: some View {
        let descriptors = availableSourceButtons
        let columns: [GridItem] = descriptors.count == 1
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        return Section {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(descriptors) { descriptor in
                    Button(action: descriptor.action) {
                        HStack(spacing: 10) {
                            Image(systemName: descriptor.systemImage)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(descriptor.tint)
                                .frame(width: 34, height: 34)
                                .background(descriptor.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(descriptor.title)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(descriptor.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Color(.tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
        } header: {
            Text(L10n.tr("1. Add Files"))
        } footer: {
            Text(L10n.tr("Everything runs locally on your iPhone—no uploads, no accounts, and no APIs. You can also send files here from any app using the iOS Share Sheet."))
        }
    }

    // MARK: - Queued Files List

    private var queuedFilesSection: some View {
        Section {
            if isImportingPhotos {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(L10n.tr("Importing selected media locally from Photos…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if queuedInputs.isEmpty && !isImportingPhotos {
                HStack(spacing: 12) {
                    Image(systemName: "tray")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("No Files Selected Yet"))
                            .font(.subheadline.weight(.medium))
                        Text(L10n.tr("Tap a source button above to add one or more files."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
            } else {
                ForEach(Array(queuedInputs.enumerated()), id: \.element.id) { index, item in
                    InputQueueRow(
                        index: index,
                        item: item,
                        accentColor: tool.tint.color,
                        roleLabel: nil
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
                Text(L10n.format("Selected Files (%lld)", queuedInputs.count))
                Spacer()
                if !queuedInputs.isEmpty {
                    Button(L10n.tr("Clear All"), role: .destructive) {
                        router.clearInputs(for: tool.id)
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                }
            }
        } footer: {
            if queuedInputs.count > 1 {
                Text(L10n.tr("Swipe left on a file to remove it, or tap Edit to reorder how files are merged."))
            }
        }
    }

    // MARK: - Progressive Options Section

    private var optionsSection: some View {
        Section(L10n.tr("2. Options")) {
            ForEach(primaryOptionFields, id: \.self) { field in
                optionControl(for: field)
            }

            if !secondaryOptionFields.isEmpty {
                if primaryOptionFields.isEmpty {
                    ForEach(secondaryOptionFields, id: \.self) { field in
                        optionControl(for: field)
                    }
                } else {
                    DisclosureGroup(L10n.tr("More Settings"), isExpanded: $showingAdvancedOptions) {
                        ForEach(secondaryOptionFields, id: \.self) { field in
                            optionControl(for: field)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func optionControl(for field: ToolOptionField) -> some View {
        switch field {
        case .speechLocale:
            Picker(L10n.tr("Speech Language"), selection: $options.speechLocaleIdentifier) {
                Text(L10n.tr("Auto-Detect Language"))
                    .tag("auto")
                Divider()
                Text(
                    L10n.format(
                        "Device Default (%@)",
                        Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? Locale.current.identifier
                    )
                )
                .tag("system")
                Divider()
                ForEach(supportedSpeechLocales, id: \.identifier) { locale in
                    Text(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier)
                        .tag(locale.identifier)
                }
            }

        case .includeSectionHeaders:
            Toggle(
                isContractRedliner
                    ? L10n.tr("Include Summary Header Block")
                    : L10n.tr("Include File & Page Headers"),
                isOn: $options.includeSectionHeaders
            )

        case .includeTimestamps:
            Toggle(L10n.tr("Include Audio Timestamps"), isOn: $options.includeTimestamps)

        case .ocrRecognitionSpeed:
            Picker(L10n.tr("OCR Accuracy"), selection: $options.ocrSpeed) {
                ForEach(OCRRecognitionSpeed.allCases) { speed in
                    Text(speed.localizedLabel).tag(speed)
                }
            }

        case .usesLanguageCorrection:
            Toggle(L10n.tr("Language Correction"), isOn: $options.usesLanguageCorrection)

        case .pdfGenerationStyle:
            Picker(L10n.tr("PDF Layout"), selection: $options.pdfStyle) {
                ForEach(PDFGenerationStyle.allCases) { style in
                    Text(style.localizedLabel).tag(style)
                }
            }

        case .pdfImageQuality:
            if options.pdfStyle == .searchableImageScan {
                Picker(L10n.tr("Scan Quality"), selection: $options.pdfImageQuality) {
                    ForEach(PDFImageCompressionQuality.allCases) { quality in
                        Text(quality.localizedLabel).tag(quality)
                    }
                }
            }

        case .pdfExtractionMode:
            Picker(L10n.tr("PDF Extraction Mode"), selection: $options.pdfExtractionMode) {
                ForEach(PDFTextExtractionMode.allCases) { mode in
                    Text(mode.localizedLabel).tag(mode)
                }
            }

        case .redlineMarkupStyle:
            Picker(L10n.tr("DOCX Redline Style"), selection: $options.redlineMarkupStyle) {
                ForEach(RedlineMarkupStyle.allCases) { style in
                    Text(style.localizedLabel).tag(style)
                }
            }

        case .metadataCleanOutputMode:
            Picker(L10n.tr("Output Format"), selection: $options.metadataOutputMode) {
                ForEach(MetadataCleanOutputMode.allCases) { mode in
                    Text(mode.localizedLabel).tag(mode)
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
                        Button(L10n.tr("Cancel"), role: .cancel) {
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
                        Image(systemName: needsMoreFiles ? "arrow.up.circle" : "bolt.fill")
                        Text(primaryButtonTitle(needsMoreFiles: needsMoreFiles))
                            .fontWeight(.semibold)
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

    private func primaryButtonTitle(needsMoreFiles: Bool) -> String {
        if isContractRedliner {
            if queuedInputs.isEmpty {
                return L10n.tr("Select Original & Revised Documents")
            } else if queuedInputs.count == 1 {
                return L10n.tr("Select Revised Document to Compare")
            } else {
                return L10n.tr("Compare & Generate Redlined .DOCX")
            }
        }

        if needsMoreFiles {
            return L10n.format("Add Files to Generate %@", tool.outputBadge)
        }
        return L10n.format("Generate %@ (%lld)", tool.outputBadge, queuedInputs.count)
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
                Text(L10n.format("%@ • Processed locally", artifact.formattedFileSize))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(L10n.tr("Open")) {
                showingOutputInspector = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                showingShareSheet = true
            } label: {
                Label(L10n.tr("Share"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .tint(tool.tint.color)
            .controlSize(.small)
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Actions

    private func stagePickedURLs(_ urls: [URL], origin: InputSourceOrigin, targetSlot: Int?) {
        var added: [InputFileItem] = []
        for url in urls {
            if let staged = try? FileStagingService.stageIncomingURL(url, origin: origin) {
                added.append(staged)
            }
        }
        if added.isEmpty && !urls.isEmpty {
            errorBannerMessage = L10n.tr("Could not access one or more selected files.")
        } else {
            errorBannerMessage = nil
            if isContractRedliner, let slot = targetSlot {
                router.setSlotInputs(added, startingAt: slot, for: tool.id)
            } else {
                router.appendInputs(added, to: tool.id)
            }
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
            currentStepDescription: L10n.tr("Initializing local Apple Silicon pipeline…"),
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
