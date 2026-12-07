import Foundation

/// Identifies where an input file originated so the UI can display clear provenance badges.
public enum InputSourceOrigin: String, Codable, Sendable {
    case files = "Files"
    case googleDrive = "Google Drive"
    case photos = "Photos"
    case audioRecorder = "Recorder"
    case cameraScanner = "Scanner"
    case sharedExternal = "Shared App"

    public var systemImage: String {
        switch self {
        case .files:          return "folder"
        case .googleDrive:    return "externaldrive.badge.icloud"
        case .photos:         return "photo.stack"
        case .audioRecorder:  return "mic.fill"
        case .cameraScanner:  return "doc.viewfinder"
        case .sharedExternal: return "square.and.arrow.down"
        }
    }
}

/// An immutable, staged local file queued for processing inside a Nigel's Toolbox tool.
public struct InputFileItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let stagedURL: URL
    public let originalFilename: String
    public let mediaKind: InputMediaKind
    public let sourceOrigin: InputSourceOrigin
    public let byteSize: Int64
    public let addedAt: Date

    public init(
        id: UUID = UUID(),
        stagedURL: URL,
        originalFilename: String,
        mediaKind: InputMediaKind,
        sourceOrigin: InputSourceOrigin,
        byteSize: Int64,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.stagedURL = stagedURL
        self.originalFilename = originalFilename
        self.mediaKind = mediaKind
        self.sourceOrigin = sourceOrigin
        self.byteSize = byteSize
        self.addedAt = addedAt
    }

    public var fileExtensionBadge: String {
        let ext = (originalFilename as NSString).pathExtension.uppercased()
        return ext.isEmpty ? mediaKind.displayName.uppercased() : ext
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }
}
