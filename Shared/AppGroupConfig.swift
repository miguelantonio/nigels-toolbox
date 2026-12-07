import Foundation

/// Shared constants and container directories used by both the main app and the Share Extension.
public enum AppGroupConfig {
    /// Update this identifier in Signing & Capabilities if using a custom Apple Developer team prefix.
    public static let appGroupIdentifier = "group.cl.miguel.nigelstoolbox"
    public static let urlScheme = "nigelstoolbox"
    public static let inboxHost = "inbox"
    public static let sharedManifestFilename = "pending_inbox_manifest.json"

    /// Returns the shared App Group container URL if configured in entitlements,
    /// gracefully falling back to the process temporary directory during local simulator testing without provisioning.
    public static var sharedContainerURL: URL {
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            return container
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("NigelsToolboxFallbackGroup", isDirectory: true)
    }

    /// Directory where incoming files from the Share Extension or external "Open In" handoffs are staged.
    public static var sharedInboxDirectoryURL: URL {
        let dir = sharedContainerURL.appendingPathComponent("SharedInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var manifestFileURL: URL {
        sharedInboxDirectoryURL.appendingPathComponent(sharedManifestFilename)
    }

    /// Deep-link URL to wake the host app onto a specific tool (or automatic tool selection).
    public static func inboxDeepLinkURL(preferredToolID: String? = nil) -> URL {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = inboxHost
        if let preferredToolID, !preferredToolID.isEmpty {
            components.queryItems = [URLQueryItem(name: "tool", value: preferredToolID)]
        }
        return components.url ?? URL(string: "\(urlScheme)://\(inboxHost)")!
    }
}
