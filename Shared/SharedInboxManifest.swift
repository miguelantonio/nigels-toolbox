import Foundation

/// Represents a batch of files shared from another app via the Share Extension into Nigel's Toolbox.
public struct SharedInboxManifest: Codable, Sendable {
    public struct StagedEntry: Codable, Sendable, Identifiable {
        public let id: UUID
        public let relativeFilename: String
        public let originalFilename: String
        public let mediaKind: InputMediaKind?

        public init(
            id: UUID = UUID(),
            relativeFilename: String,
            originalFilename: String,
            mediaKind: InputMediaKind?
        ) {
            self.id = id
            self.relativeFilename = relativeFilename
            self.originalFilename = originalFilename
            self.mediaKind = mediaKind
        }
    }

    public let batchID: UUID
    public let createdAt: Date
    public let preferredToolID: String?
    public let entries: [StagedEntry]

    public init(
        batchID: UUID = UUID(),
        createdAt: Date = Date(),
        preferredToolID: String? = nil,
        entries: [StagedEntry]
    ) {
        self.batchID = batchID
        self.createdAt = createdAt
        self.preferredToolID = preferredToolID
        self.entries = entries
    }

    public func save() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try data.write(to: AppGroupConfig.manifestFileURL, options: .atomic)
    }

    public static func consumePending() -> SharedInboxManifest? {
        let url = AppGroupConfig.manifestFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        try? FileManager.default.removeItem(at: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SharedInboxManifest.self, from: data)
    }
}
