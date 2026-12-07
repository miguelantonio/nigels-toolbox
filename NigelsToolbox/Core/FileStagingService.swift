import Foundation

/// Thread-safe staging and output file manager.
/// Uses `NSFileCoordinator` + security-scoped resource access so cloud files from Google Drive, iCloud Drive,
/// OneDrive, or external USB-C drives materialize reliably, and uses APFS copy-on-write cloning locally.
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
    public static func makeOutputFileURL(prefix: String, fileExtension: String) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: Date())
        let cleanPrefix = sanitizeFilename(prefix)
        let filename = "\(cleanPrefix)_\(stamp).\(fileExtension)"
        return outputsDirectory.appendingPathComponent(filename)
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
