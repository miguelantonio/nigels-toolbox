import Foundation
import UniformTypeIdentifiers

/// Represents a previously generated local output file stored in `Documents/GeneratedOutputs`.
public struct SavedOutputItem: Identifiable, Hashable, Sendable {
    public var id: String { fileURL.path }
    public let fileURL: URL
    public let filename: String
    public let byteSize: Int64
    public let createdAt: Date

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }

    public var fileExtensionBadge: String {
        let ext = fileURL.pathExtension.uppercased()
        return ext.isEmpty ? "FILE" : ext
    }

    public var systemImage: String {
        switch fileURL.pathExtension.lowercased() {
        case "pdf":
            return "doc.richtext.fill"
        case "docx", "doc":
            return "doc.on.doc.fill"
        case "txt":
            return "doc.plaintext.fill"
        case "zip":
            return "doc.zipper"
        case "jpg", "jpeg", "png", "heic", "webp":
            return "photo.fill"
        case "mov", "mp4", "m4v":
            return "film.fill"
        default:
            return "doc.fill"
        }
    }
}

/// Thread-safe local staging and output file manager.
/// Uses `NSFileCoordinator` + security-scoped resource access so files from On My iPhone, iCloud Drive,
/// or external USB-C drives materialize reliably, and uses APFS copy-on-write cloning locally.
public enum FileStagingService {

    public static var inputsStagingDirectory: URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NigelsToolboxWorkspace", isDirectory: true)
            .appendingPathComponent("StagedInputs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var outputsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("GeneratedOutputs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Stages an external or security-scoped URL into the app's local fast workspace and classifies its media kind.
    public static func stageIncomingURL(
        _ sourceURL: URL,
        origin: InputSourceOrigin,
        preferredFilename: String? = nil,
        fallbackKind: InputMediaKind? = nil
    ) throws -> InputFileItem {
        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let rawName = preferredFilename ?? sourceURL.lastPathComponent
        let sanitizedName = sanitizeFilename(rawName.isEmpty ? "Imported_Item" : rawName)
        let uniquePrefix = UUID().uuidString.prefix(8)
        let destinationURL = inputsStagingDirectory.appendingPathComponent("\(uniquePrefix)_\(sanitizedName)")

        var coordinationError: NSError?
        var copyError: Error?

        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: sourceURL, options: .withoutChanges, error: &coordinationError) { coordinatedURL in
            do {
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try FileManager.default.removeItem(at: destinationURL)
                }
                try FileManager.default.copyItem(at: coordinatedURL, to: destinationURL)
            } catch {
                copyError = error
            }
        }

        if let copyError {
            throw copyError
        }
        if let coordinationError {
            throw coordinationError
        }

        let resolvedKind = InputMediaKind.classify(url: destinationURL)
            ?? InputMediaKind.classify(url: sourceURL)
            ?? fallbackKind
            ?? .audio // Allow UniversalAudioDecoder to probe uncommon audio extensions!

        let size = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0

        return InputFileItem(
            stagedURL: destinationURL,
            originalFilename: sanitizedName,
            mediaKind: resolvedKind,
            sourceOrigin: origin,
            byteSize: size
        )
    }

    /// Creates a uniquely named output file URL in the user-accessible `Documents/GeneratedOutputs` directory
    /// (which is also exposed to the iOS Files app via `UIFileSharingEnabled`).
    /// Automatically disambiguates collisions within the same second (e.g., batch metadata cleaning).
    public static func makeOutputFileURL(prefix: String, fileExtension: String) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: Date())
        let cleanPrefix = sanitizeFilename(prefix)
        let dir = outputsDirectory

        var candidate = dir.appendingPathComponent("\(cleanPrefix)_\(stamp).\(fileExtension)")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(cleanPrefix)_\(stamp)_\(suffix).\(fileExtension)")
            suffix += 1
        }
        return candidate
    }

    /// Lists all previously generated output files stored locally in `Documents/GeneratedOutputs`, newest first.
    public static func listSavedOutputs() -> [SavedOutputItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: outputsDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [SavedOutputItem] = []
        items.reserveCapacity(urls.count)
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }
            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? .distantPast
            items.append(
                SavedOutputItem(
                    fileURL: url,
                    filename: url.lastPathComponent,
                    byteSize: size,
                    createdAt: modified
                )
            )
        }
        return items.sorted { $0.createdAt > $1.createdAt }
    }

    public static func deleteSavedOutput(_ item: SavedOutputItem) {
        try? FileManager.default.removeItem(at: item.fileURL)
    }

    public static func clearAllSavedOutputs() {
        for item in listSavedOutputs() {
            try? FileManager.default.removeItem(at: item.fileURL)
        }
    }

    /// Removes a staged file when the user clears it from a queue.
    public static func removeStagedFile(_ item: InputFileItem) {
        try? FileManager.default.removeItem(at: item.stagedURL)
    }

    /// Purges stale temporary input files older than 24 hours on launch.
    public static func pruneStaleStagedFiles(olderThan ageSeconds: TimeInterval = 86_400) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: inputsStagingDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let cutoff = Date().addingTimeInterval(-ageSeconds)
        for url in urls {
            if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               modified < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

    public static func sanitizeFilename(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let components = name.components(separatedBy: illegal)
        let cleaned = components.joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "File" : cleaned
    }
}
