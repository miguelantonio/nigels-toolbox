import Foundation
import UniformTypeIdentifiers

/// High-level media classifications supported across Nigel's Toolbox tools and input sources.
public enum InputMediaKind: String, Codable, CaseIterable, Hashable, Sendable {
    case audio
    case video
    case image
    case pdf
    case wordDocument

    public var displayName: String {
        switch self {
        case .audio:        return L10n.tr("Audio")
        case .video:        return L10n.tr("Video")
        case .image:        return L10n.tr("Images")
        case .pdf:          return L10n.tr("PDF")
        case .wordDocument: return L10n.tr("Docs")
        }
    }

    public var systemImage: String {
        switch self {
        case .audio:        return "waveform"
        case .video:        return "film"
        case .image:        return "photo.on.rectangle"
        case .pdf:          return "doc.richtext"
        case .wordDocument: return "doc.text.fill"
        }
    }

    /// Standard UTType for Office Open XML `.docx` documents.
    public static var docxUTType: UTType {
        UTType(filenameExtension: "docx")
            ?? UTType("org.openxmlformats.wordprocessingml.document")
            ?? .data
    }

    /// Broad UTTypes accepted by UIDocumentPickerViewController and NSItemProvider for each media kind.
    public var supportedUTTypes: [UTType] {
        switch self {
        case .audio:
            var types: [UTType] = [
                .audio,
                .mp3,
                .mpeg4Audio,
                .wav,
                .aiff
            ]
            let extraExtensions = [
                "m4a", "aac", "caf", "flac", "alac", "ogg", "oga", "opus",
                "amr", "3gp", "3g2", "wma", "mp2", "au", "snd", "mka", "webm", "qta"
            ]
            for ext in extraExtensions {
                if let dynamicType = UTType(filenameExtension: ext), !types.contains(dynamicType) {
                    types.append(dynamicType)
                }
            }
            return types

        case .video:
            var types: [UTType] = [
                .movie,
                .video,
                .mpeg4Movie,
                .quickTimeMovie,
                .avi
            ]
            for ext in ["mkv", "webm", "m4v", "3gp", "ts", "mts"] {
                if let dynamicType = UTType(filenameExtension: ext), !types.contains(dynamicType) {
                    types.append(dynamicType)
                }
            }
            return types

        case .image:
            var types: [UTType] = [
                .image,
                .jpeg,
                .png,
                .heic,
                .heif,
                .tiff,
                .bmp,
                .gif,
                .webP,
                .rawImage
            ]
            for ext in ["dng", "cr2", "nef", "arw", "avif"] {
                if let dynamicType = UTType(filenameExtension: ext), !types.contains(dynamicType) {
                    types.append(dynamicType)
                }
            }
            return types

        case .pdf:
            return [.pdf]

        case .wordDocument:
            var types: [UTType] = [
                Self.docxUTType,
                .rtf,
                .rtfd,
                .plainText,
                .utf8PlainText
            ]
            for ext in ["docx", "doc", "odt", "rtf", "txt"] {
                if let dynamicType = UTType(filenameExtension: ext), !types.contains(dynamicType) {
                    types.append(dynamicType)
                }
            }
            return types
        }
    }

    /// Classifies a file URL by inspecting both its lowercase path extension and its resolved `UTType`.
    public static func classify(url: URL) -> InputMediaKind? {
        let ext = url.pathExtension.lowercased()

        if ext == "pdf" {
            return .pdf
        }

        let knownWordExtensions: Set<String> = [
            "docx", "doc", "rtf", "rtfd", "txt", "odt"
        ]
        if knownWordExtensions.contains(ext) {
            return .wordDocument
        }

        let knownAudioExtensions: Set<String> = [
            "mp3", "m4a", "wav", "caf", "aac", "flac", "alac", "aiff", "aif", "aifc",
            "ogg", "oga", "opus", "amr", "wma", "mp2", "au", "snd", "mka", "qta"
        ]
        if knownAudioExtensions.contains(ext) {
            return .audio
        }

        let knownImageExtensions: Set<String> = [
            "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff",
            "bmp", "gif", "dng", "raw", "cr2", "nef", "arw", "avif"
        ]
        if knownImageExtensions.contains(ext) {
            return .image
        }

        let knownVideoExtensions: Set<String> = [
            "mov", "mp4", "m4v", "3gp", "3g2", "avi", "mkv", "webm", "ts", "mts"
        ]
        if knownVideoExtensions.contains(ext) {
            return .video
        }

        if let resourceValues = try? url.resourceValues(forKeys: [.contentTypeKey]),
           let utType = resourceValues.contentType {
            if utType.conforms(to: .pdf) { return .pdf }
            if utType == Self.docxUTType || utType.conforms(to: .rtf) || utType.conforms(to: .plainText) {
                return .wordDocument
            }
            if utType.conforms(to: .audio) { return .audio }
            if utType.conforms(to: .image) { return .image }
            if utType.conforms(to: .movie) || utType.conforms(to: .video) { return .video }
        }

        if let inferred = UTType(filenameExtension: ext) {
            if inferred.conforms(to: .pdf) { return .pdf }
            if inferred == Self.docxUTType || inferred.conforms(to: .rtf) || inferred.conforms(to: .plainText) {
                return .wordDocument
            }
            if inferred.conforms(to: .audio) { return .audio }
            if inferred.conforms(to: .image) { return .image }
            if inferred.conforms(to: .movie) || inferred.conforms(to: .video) { return .video }
        }

        return nil
    }
}
