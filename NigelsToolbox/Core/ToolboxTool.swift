import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// High-level categories used for browsing and filtering tools in Nigel's Toolbox.
public enum ToolCategory: String, CaseIterable, Identifiable, Sendable {
    case audioAndSpeech = "Audio & Speech"
    case visionAndOCR = "Vision & OCR"
    case pdfAndDocuments = "PDF & Documents"
    case contractsAndLegal = "Contracts & Redline"
    case privacyAndSecurity = "Privacy & Metadata"
    case utilities = "Utilities"

    public var id: String { rawValue }

    public var localizedName: String {
        L10n.tr(rawValue)
    }

    public var systemImage: String {
        switch self {
        case .audioAndSpeech:     return "waveform.badge.mic"
        case .visionAndOCR:       return "text.viewfinder"
        case .pdfAndDocuments:    return "doc.text.magnifyingglass"
        case .contractsAndLegal:  return "doc.on.doc.fill"
        case .privacyAndSecurity: return "lock.shield.fill"
        case .utilities:          return "wrench.and.screwdriver"
        }
    }
}

/// Semantic accent palette for tools.
public enum ToolTint: String, Codable, Sendable {
    case indigo
    case teal
    case orange
    case blue
    case emerald
    case crimson

    public var color: Color {
        switch self {
        case .indigo:  return .indigo
        case .teal:    return .teal
        case .orange:  return .orange
        case .blue:    return .blue
        case .emerald: return .green
        case .crimson: return .pink
        }
    }
}

/// Output layout mode when converting images into a unified text PDF.
public enum PDFGenerationStyle: String, CaseIterable, Identifiable, Sendable {
    case searchableImageScan = "Searchable Scan PDF (Image + OCR Layer)"
    case cleanReflowedText = "Clean Typography Text PDF"

    public var id: String { rawValue }

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }

    public var shortLabel: String {
        switch self {
        case .searchableImageScan: return L10n.tr("Searchable Scan")
        case .cleanReflowedText:   return L10n.tr("Clean Text")
        }
    }
}

/// Image compression level when embedding pages inside a PDF.
public enum PDFImageCompressionQuality: String, CaseIterable, Identifiable, Sendable {
    case archival = "Archival (92%)"
    case balanced = "Balanced (82%)"
    case compact = "Compact (65%)"

    public var id: String { rawValue }

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }

    public var jpegQuality: CGFloat {
        switch self {
        case .archival: return 0.92
        case .balanced: return 0.82
        case .compact:  return 0.65
        }
    }
}

/// Strategy when extracting unified text from PDF documents.
public enum PDFTextExtractionMode: String, CaseIterable, Identifiable, Sendable {
    case smartHybrid = "Smart Hybrid (Digital + Auto-OCR)"
    case forceFullOCR = "Force Neural Engine OCR (All Pages)"
    case digitalTextOnly = "Embedded Digital Text Only"

    public var id: String { rawValue }

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }
}

/// Vision text recognition accuracy level.
public enum OCRRecognitionSpeed: String, CaseIterable, Identifiable, Sendable {
    case accurate = "Accurate (Neural Engine)"
    case fast = "Fast (Real-Time)"

    public var id: String { rawValue }

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }
}

/// OOXML formatting mode for generated Contract Redline `.docx` documents.
public enum RedlineMarkupStyle: String, CaseIterable, Identifiable, Sendable {
    case legalBlackline = "Legal Blackline (Universal Strike + Underline)"
    case wordTrackChanges = "Word Track Changes (Native Accept/Reject)"

    public var id: String { rawValue }

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }

    public var shortLabel: String {
        switch self {
        case .legalBlackline:   return L10n.tr("Blackline")
        case .wordTrackChanges: return L10n.tr("Track Changes")
        }
    }
}

/// Packaging preference when scrubbing metadata from multiple photos and videos.
public enum MetadataCleanOutputMode: String, CaseIterable, Identifiable, Sendable {
    case individualMediaFiles = "Cleaned Media Files (Direct Share / Photos)"
    case unifiedZipArchive = "Single Unified .ZIP Archive"

    public var id: String { rawValue }

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }
}

/// Declarative controls a `ToolboxTool` can expose in the workspace options section.
public enum ToolOptionField: Hashable, Sendable {
    case speechLocale
    case includeSectionHeaders
    case includeTimestamps
    case ocrRecognitionSpeed
    case usesLanguageCorrection
    case pdfGenerationStyle
    case pdfImageQuality
    case pdfExtractionMode
    case redlineMarkupStyle
    case metadataCleanOutputMode
}

/// User-configurable execution parameters passed into `ToolboxTool.execute(...)`.
public struct ToolExecutionOptions: Equatable, Sendable {
    public var speechLocaleIdentifier: String = "auto"
    public var includeSectionHeaders: Bool = true
    public var includeTimestamps: Bool = true
    public var ocrSpeed: OCRRecognitionSpeed = .accurate
    public var usesLanguageCorrection: Bool = true
    public var pdfStyle: PDFGenerationStyle = .searchableImageScan
    public var pdfImageQuality: PDFImageCompressionQuality = .balanced
    public var pdfExtractionMode: PDFTextExtractionMode = .smartHybrid
    public var redlineMarkupStyle: RedlineMarkupStyle = .legalBlackline
    public var metadataOutputMode: MetadataCleanOutputMode = .individualMediaFiles
    public var customValues: [String: String] = [:]

    public init() {}

    /// True when the user selected "Auto-Detect Spoken Language" inside the language selector.
    public var isAutoDetectSpeechLanguage: Bool {
        speechLocaleIdentifier == "auto" || speechLocaleIdentifier.isEmpty
    }

    /// Returns `nil` when Auto-Detect Language is selected, `Locale.current` when `"system"` is selected,
    /// or the specific chosen `Locale`.
    public var resolvedExplicitLocale: Locale? {
        if isAutoDetectSpeechLanguage {
            return nil
        }
        if speechLocaleIdentifier == "system" {
            return .current
        }
        return Locale(identifier: speechLocaleIdentifier)
    }
}

/// Live telemetry reported while a tool processes files on Apple Silicon hardware.
public struct ToolProgress: Sendable {
    public let fractionCompleted: Double
    public let currentStepDescription: String
    public let processedUnits: Int
    public let totalUnits: Int
    public let hardwareEngineLabel: String

    public init(
        fractionCompleted: Double,
        currentStepDescription: String,
        processedUnits: Int,
        totalUnits: Int,
        hardwareEngineLabel: String
    ) {
        self.fractionCompleted = min(max(fractionCompleted, 0.0), 1.0)
        self.currentStepDescription = currentStepDescription
        self.processedUnits = processedUnits
        self.totalUnits = totalUnits
        self.hardwareEngineLabel = hardwareEngineLabel
    }
}

/// Metric key-value pair displayed in the output summary card.
public struct OutputMetric: Identifiable, Hashable, Sendable {
    public var id: String { label }
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Represents a styled paragraph or inline diff span for rich in-app Contract Redline inspection.
public struct RedlineParagraphPreview: Identifiable, Hashable, Sendable {
    public enum SpanKind: String, Hashable, Sendable {
        case equal
        case deleted
        case inserted
    }

    public struct Span: Hashable, Sendable {
        public let kind: SpanKind
        public let text: String

        public init(kind: SpanKind, text: String) {
            self.kind = kind
            self.text = text
        }
    }

    public let id: Int
    public let spans: [Span]
    public let hasChanges: Bool

    public init(id: Int, spans: [Span], hasChanges: Bool) {
        self.id = id
        self.spans = spans
        self.hasChanges = hasChanges
    }
}

/// Output produced by running a `ToolboxTool` strictly locally on-device.
public struct ToolOutputArtifact: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let additionalFileURLs: [URL]
    public let filename: String
    public let utType: UTType
    public let previewText: String?
    public let redlinePreview: [RedlineParagraphPreview]?
    public let metrics: [OutputMetric]
    public let generatedAt: Date
    public let elapsedSeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        fileURL: URL,
        additionalFileURLs: [URL] = [],
        filename: String,
        utType: UTType,
        previewText: String?,
        redlinePreview: [RedlineParagraphPreview]? = nil,
        metrics: [OutputMetric],
        generatedAt: Date = Date(),
        elapsedSeconds: TimeInterval
    ) {
        self.id = id
        self.fileURL = fileURL
        self.additionalFileURLs = additionalFileURLs
        self.filename = filename
        self.utType = utType
        self.previewText = previewText
        self.redlinePreview = redlinePreview
        self.metrics = metrics
        self.generatedAt = generatedAt
        self.elapsedSeconds = elapsedSeconds
    }

    /// All output file URLs produced by the run (1 unified file for TXT/PDF/DOCX/ZIP tools, or N cleaned media files).
    public var allFileURLs: [URL] {
        [fileURL] + additionalFileURLs
    }

    public var formattedFileSize: String {
        let totalBytes = allFileURLs.reduce(Int64(0)) { partial, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return partial + size
        }
        return ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }
}

/// Errors surfaced cleanly to the user during local tool execution.
public enum ToolboxExecutionError: LocalizedError, Sendable {
    case noInputFiles
    case insufficientInputFiles(minimum: Int, context: String)
    case speechAuthorizationDenied
    case speechRecognizerUnavailable(String)
    case unreadableMediaFile(String)
    case emptyExtractionResult(String)
    case outputWriteFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .noInputFiles:
            return L10n.tr("Add at least one input file before running this tool.")
        case .insufficientInputFiles(let minimum, let context):
            return L10n.format("Select at least %lld files (%@).", minimum, context)
        case .speechAuthorizationDenied:
            return L10n.tr("Speech Recognition permission is disabled. Enable it in Settings > Privacy & Security > Speech Recognition.")
        case .speechRecognizerUnavailable(let detail):
            return detail
        case .unreadableMediaFile(let filename):
            return L10n.format("Could not decode local file \"%@\".", filename)
        case .emptyExtractionResult(let detail):
            return detail
        case .outputWriteFailed(let detail):
            return L10n.format("Failed to write local output file: %@", detail)
        case .cancelled:
            return L10n.tr("Processing was cancelled.")
        }
    }
}

// MARK: - Extensible Local-Only Tool Contract

/// Conform to `ToolboxTool` and register an instance in `ToolRegistry` to extend Nigel's Toolbox.
/// All `ToolboxTool` implementations must execute 100% locally on-device with zero external network or API calls.
public protocol ToolboxTool: Identifiable, Sendable where ID == String {
    var id: String { get }
    var title: String { get }
    var subtitle: String { get }
    var systemImage: String { get }
    var tint: ToolTint { get }
    var category: ToolCategory { get }
    var searchKeywords: [String] { get }
    var acceptedMediaKinds: Set<InputMediaKind> { get }
    var configurableFields: [ToolOptionField] { get }
    var outputBadge: String { get }
    var outputUTType: UTType { get }
    var hardwareSummary: String { get }
    /// Minimum number of queued files required before enabling the execute button (defaults to `1`, `2` for Contract Redliner).
    var minimumRequiredInputs: Int { get }

    func makeDefaultOptions() -> ToolExecutionOptions

    func execute(
        inputs: [InputFileItem],
        options: ToolExecutionOptions,
        onProgress: @escaping @Sendable (ToolProgress) -> Void
    ) async throws -> ToolOutputArtifact
}

public extension ToolboxTool {
    var minimumRequiredInputs: Int { 1 }

    var supportedInputUTTypes: [UTType] {
        var result: [UTType] = []
        for kind in acceptedMediaKinds {
            for utType in kind.supportedUTTypes where !result.contains(utType) {
                result.append(utType)
            }
        }
        return result
    }

    var supportsAudioRecorder: Bool {
        acceptedMediaKinds.contains(.audio)
    }

    var supportsPhotosLibraryImages: Bool {
        acceptedMediaKinds.contains(.image)
    }

    var supportsPhotosLibraryVideos: Bool {
        acceptedMediaKinds.contains(.video)
    }

    var supportsDocumentScanner: Bool {
        acceptedMediaKinds.contains(.image)
    }

    func makeDefaultOptions() -> ToolExecutionOptions {
        ToolExecutionOptions()
    }

    func matches(searchQuery: String) -> Bool {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .map(String.init)

        let haystack = (
            [title, subtitle, category.rawValue, category.localizedName, outputBadge, hardwareSummary] + searchKeywords
        )
        .joined(separator: " ")
        .lowercased()

        return tokens.allSatisfy { haystack.contains($0) }
    }
}
