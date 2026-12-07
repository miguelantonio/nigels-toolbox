import SwiftUI
import UIKit
import AuthenticationServices
import CryptoKit
import Security
import UniformTypeIdentifiers
import Observation

// MARK: - Google Drive API v3 Models

public struct GoogleDriveRemoteFile: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let mimeType: String
    public let size: String?
    public let modifiedTime: String?

    public var isFolder: Bool {
        mimeType == "application/vnd.google-apps.folder"
    }

    public var isGoogleDoc: Bool {
        mimeType == "application/vnd.google-apps.document"
    }

    public var formattedSize: String {
        if isFolder { return "Folder" }
        if isGoogleDoc { return "Google Doc" }
        guard let size, let bytes = Int64(size) else { return "Cloud File" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    public var iconName: String {
        if isFolder { return "folder.fill" }
        if isGoogleDoc { return "doc.text.fill" }
        if mimeType == "application/pdf" { return "doc.richtext.fill" }
        if mimeType.hasPrefix("audio/") { return "waveform" }
        if mimeType.hasPrefix("video/") { return "film" }
        if mimeType.hasPrefix("image/") { return "photo" }
        return "doc"
    }
}

public struct GoogleDriveFolderCrumb: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
}

private struct GoogleDriveFileListResponse: Codable {
    let nextPageToken: String?
    let files: [GoogleDriveRemoteFile]
}

private struct GoogleDriveAboutResponse: Codable {
    struct DriveUser: Codable {
        let displayName: String?
        let emailAddress: String?
    }
    let user: DriveUser?
}

private struct OAuthTokenResponse: Codable {
    let access_token: String
    let refresh_token: String?
    let expires_in: Int?
}

private struct OAuthErrorResponse: Codable {
    let error: String?
    let error_description: String?
}

private struct StoredGoogleSession: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var emailAddress: String?
    var displayName: String?
}

// MARK: - Native OAuth 2.0 PKCE Google Account & Drive v3 Client

/// Connects directly to a user's Google Account using `ASWebAuthenticationSession` + OAuth 2.0 S256 PKCE
/// and browses/downloads files from Google Drive REST API v3 (read-only `drive.readonly` scope).
@Observable
@MainActor
public final class GoogleDriveClient: NSObject, ASWebAuthenticationPresentationContextProviding {
    public enum DriveScopeTab: String, CaseIterable, Identifiable {
        case myDrive = "My Drive"
        case recentMatching = "Matching"
        case sharedWithMe = "Shared"

        public var id: String { rawValue }
    }

    public var clientID: String {
        didSet {
            let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed, forKey: Self.clientIDDefaultsKey)
        }
    }

    public private(set) var signedInEmail: String?
    public private(set) var signedInName: String?
    public private(set) var remoteFiles: [GoogleDriveRemoteFile] = []
    public private(set) var nextPageToken: String?
    public private(set) var folderStack: [GoogleDriveFolderCrumb] = [
        GoogleDriveFolderCrumb(id: "root", name: "My Drive")
    ]
    public private(set) var isLoading: Bool = false
    public private(set) var isDownloading: Bool = false
    public private(set) var downloadProgressFraction: Double = 0
    public private(set) var statusMessage: String?
    public private(set) var errorMessage: String?

    public var scopeTab: DriveScopeTab = .myDrive
    public var searchQuery: String = ""
    public var showAllFileTypes: Bool = false

    private var session: StoredGoogleSession?
    /// Strongly retain active `ASWebAuthenticationSession` until completion fires so ARC never cancels login mid-flight.
    private var activeAuthSession: ASWebAuthenticationSession?

    private static let clientIDDefaultsKey = "NigelsToolbox.GoogleDriveOAuthClientID"
    private static let keychainAccount = "NigelsToolbox.GoogleDriveSession.v2"

    public override init() {
        let plistID = ((Bundle.main.object(forInfoDictionaryKey: "GoogleDriveOAuthClientID") as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let savedID = (UserDefaults.standard.string(forKey: Self.clientIDDefaultsKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientID = !savedID.isEmpty ? savedID : plistID

        if let restored = Self.readSessionFromKeychain() {
            self.session = restored
            self.signedInEmail = restored.emailAddress
            self.signedInName = restored.displayName
        }
        super.init()
    }

    public var isAuthenticated: Bool {
        guard let session else { return false }
        return !session.accessToken.isEmpty || (session.refreshToken?.isEmpty == false)
    }

    public var appBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.nigel.toolbox"
    }

    /// Reversed Client ID scheme required by Google OAuth 2.0 for installed iOS apps
    /// (e.g. `12345-abc.apps.googleusercontent.com` -> `com.googleusercontent.apps.12345-abc`).
    public var reversedClientIDScheme: String? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(".apps.googleusercontent.com"),
              trimmed.count > ".apps.googleusercontent.com".count else {
            return nil
        }
        return trimmed.split(separator: ".").reversed().joined(separator: ".")
    }

    // MARK: - Sign In / Switch Account / Sign Out

    public func signOut() {
        session = nil
        signedInEmail = nil
        signedInName = nil
        remoteFiles = []
        nextPageToken = nil
        folderStack = [GoogleDriveFolderCrumb(id: "root", name: "My Drive")]
        errorMessage = nil
        statusMessage = nil
        Self.deleteSessionFromKeychain()
    }

    public func signInWithGoogleAccount(acceptedKinds: Set<InputMediaKind>) async {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let callbackScheme = reversedClientIDScheme else {
            errorMessage = "Paste a valid iOS Google OAuth Client ID ending in .apps.googleusercontent.com."
            return
        }

        errorMessage = nil
        statusMessage = "Opening Google Account sign-in…"
        isLoading = true
        defer {
            isLoading = false
            statusMessage = nil
            activeAuthSession = nil
        }

        let verifier = Self.generatePKCECodeVerifier()
        let challenge = Self.s256CodeChallenge(for: verifier)
        let redirectURI = "\(callbackScheme):/oauth2redirect"

        var authComponents = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        authComponents.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedClientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "https://www.googleapis.com/auth/drive.readonly"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "select_account")
        ]

        guard let authURL = authComponents.url else { return }

        do {
            let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
                let webSession = ASWebAuthenticationSession(
                    url: authURL,
                    callbackURLScheme: callbackScheme
                ) { returnedURL, authError in
                    if let returnedURL {
                        continuation.resume(returning: returnedURL)
                    } else {
                        continuation.resume(throwing: authError ?? URLError(.userCancelledAuthentication))
                    }
                }
                webSession.presentationContextProvider = self
                // Keep non-ephemeral so existing Safari Google logins appear in the account chooser immediately
                webSession.prefersEphemeralWebBrowserSession = false
                self.activeAuthSession = webSession
                if !webSession.start() {
                    continuation.resume(throwing: URLError(.cannotOpenFile))
                }
            }

            let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let oauthError = queryItems.first(where: { $0.name == "error" })?.value {
                errorMessage = "Google sign-in declined: \(oauthError)"
                return
            }
            guard let authCode = queryItems.first(where: { $0.name == "code" })?.value else {
                errorMessage = "Authorization code was missing from Google OAuth redirect."
                return
            }

            statusMessage = "Completing secure PKCE token exchange…"
            try await exchangeAuthorizationCode(
                code: authCode,
                clientID: trimmedClientID,
                redirectURI: redirectURI,
                codeVerifier: verifier
            )

            await fetchAccountProfile()
            folderStack = [GoogleDriveFolderCrumb(id: "root", name: "My Drive")]
            await fetchFiles(acceptedKinds: acceptedKinds, resetPagination: true)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            errorMessage = nil
        } catch {
            errorMessage = "Sign-in failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Folder Navigation & Listing

    public func enterFolder(_ folder: GoogleDriveRemoteFile, acceptedKinds: Set<InputMediaKind>) async {
        guard folder.isFolder else { return }
        folderStack.append(GoogleDriveFolderCrumb(id: folder.id, name: folder.name))
        searchQuery = ""
        await fetchFiles(acceptedKinds: acceptedKinds, resetPagination: true)
    }

    public func popToFolder(at index: Int, acceptedKinds: Set<InputMediaKind>) async {
        guard index >= 0 && index < folderStack.count else { return }
        folderStack = Array(folderStack.prefix(index + 1))
        await fetchFiles(acceptedKinds: acceptedKinds, resetPagination: true)
    }

    public func fetchFiles(
        acceptedKinds: Set<InputMediaKind>,
        resetPagination: Bool = true
    ) async {
        guard isAuthenticated else { return }
        if resetPagination {
            nextPageToken = nil
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let token = try await validAccessToken()
            var clauses: [String] = ["trashed = false"]

            let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSearch.isEmpty {
                let escaped = trimmedSearch
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "'", with: "\\'")
                clauses.append("name contains '\(escaped)'")
            } else {
                switch scopeTab {
                case .myDrive:
                    let currentFolderID = folderStack.last?.id ?? "root"
                    clauses.append("'\(currentFolderID)' in parents")
                case .recentMatching:
                    break
                case .sharedWithMe:
                    clauses.append("sharedWithMe = true")
                }
            }

            if !showAllFileTypes {
                var mimeFilters: [String] = []
                if scopeTab == .myDrive && trimmedSearch.isEmpty {
                    // Always show subfolders when browsing My Drive hierarchy
                    mimeFilters.append("mimeType = 'application/vnd.google-apps.folder'")
                }
                if acceptedKinds.contains(.audio) {
                    mimeFilters.append("mimeType contains 'audio/'")
                    mimeFilters.append("mimeType = 'application/ogg'")
                    mimeFilters.append("mimeType = 'application/octet-stream'")
                }
                if acceptedKinds.contains(.video) {
                    mimeFilters.append("mimeType contains 'video/'")
                }
                if acceptedKinds.contains(.image) {
                    mimeFilters.append("mimeType contains 'image/'")
                }
                if acceptedKinds.contains(.pdf) {
                    mimeFilters.append("mimeType = 'application/pdf'")
                    mimeFilters.append("mimeType = 'application/vnd.google-apps.document'")
                }
                if acceptedKinds.contains(.wordDocument) {
                    mimeFilters.append("mimeType = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'")
                    mimeFilters.append("mimeType = 'application/msword'")
                    mimeFilters.append("mimeType = 'application/rtf'")
                    mimeFilters.append("mimeType = 'text/plain'")
                    mimeFilters.append("mimeType = 'application/vnd.oasis.opendocument.text'")
                    mimeFilters.append("mimeType = 'application/vnd.google-apps.document'")
                }
                if !mimeFilters.isEmpty {
                    clauses.append("(" + mimeFilters.joined(separator: " or ") + ")")
                }
            }

            let orderBy = (scopeTab == .myDrive && trimmedSearch.isEmpty)
                ? "folder,modifiedTime desc"
                : "modifiedTime desc"

            var components = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
            var items: [URLQueryItem] = [
                URLQueryItem(name: "q", value: clauses.joined(separator: " and ")),
                URLQueryItem(name: "pageSize", value: "80"),
                URLQueryItem(name: "orderBy", value: orderBy),
                URLQueryItem(name: "supportsAllDrives", value: "true"),
                URLQueryItem(name: "includeItemsFromAllDrives", value: "true"),
                URLQueryItem(name: "fields", value: "nextPageToken,files(id,name,mimeType,size,modifiedTime)")
            ]
            if !resetPagination, let pageToken = nextPageToken {
                items.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            components.queryItems = items

            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 401 {
                signOut()
                errorMessage = "Google session expired. Please sign in again."
                return
            }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let rawBody = String(data: data, encoding: .utf8) ?? "HTTP Error"
                errorMessage = "Google Drive error: \(rawBody.prefix(180))"
                return
            }

            let decoded = try JSONDecoder().decode(GoogleDriveFileListResponse.self, from: data)
            if resetPagination {
                remoteFiles = decoded.files
            } else {
                remoteFiles.append(contentsOf: decoded.files)
            }
            nextPageToken = decoded.nextPageToken
        } catch {
            errorMessage = "Could not load Google Drive files: \(error.localizedDescription)"
        }
    }

    // MARK: - Multi-File Download & Local Staging

    public func downloadAndStageSelectedFiles(
        _ files: [GoogleDriveRemoteFile],
        acceptedKinds: Set<InputMediaKind>
    ) async -> [InputFileItem] {
        guard !files.isEmpty else { return [] }
        isDownloading = true
        downloadProgressFraction = 0
        errorMessage = nil
        defer {
            isDownloading = false
            statusMessage = nil
        }

        var stagedItems: [InputFileItem] = []
        let total = files.count

        do {
            let token = try await validAccessToken()

            for (index, file) in files.enumerated() where !file.isFolder {
                statusMessage = "Downloading \(file.name) (\(index + 1)/\(total))…"
                downloadProgressFraction = Double(index) / Double(max(total, 1))

                let requestURL: URL?
                let targetFilename: String

                if file.isGoogleDoc {
                    // Export Google Docs into .docx for Contract Redliner, or .pdf for PDF tools
                    let preferDOCX = acceptedKinds.contains(.wordDocument)
                    let exportMime = preferDOCX
                        ? "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                        : "application/pdf"
                    let exportExt = preferDOCX ? "docx" : "pdf"

                    var comp = URLComponents(string: "https://www.googleapis.com/drive/v3/files/\(file.id)/export")
                    comp?.queryItems = [URLQueryItem(name: "mimeType", value: exportMime)]
                    requestURL = comp?.url
                    targetFilename = file.name.lowercased().hasSuffix(".\(exportExt)")
                        ? file.name
                        : "\(file.name).\(exportExt)"
                } else {
                    var comp = URLComponents(string: "https://www.googleapis.com/drive/v3/files/\(file.id)")
                    comp?.queryItems = [
                        URLQueryItem(name: "alt", value: "media"),
                        URLQueryItem(name: "supportsAllDrives", value: "true")
                    ]
                    requestURL = comp?.url
                    targetFilename = file.name
                }

                guard let url = requestURL else { continue }
                var req = URLRequest(url: url)
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

                let (tempURL, response) = try await URLSession.shared.download(for: req)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    continue
                }

                if let staged = try? FileStagingService.stageIncomingURL(
                    tempURL,
                    origin: .googleDrive,
                    preferredFilename: targetFilename
                ) {
                    stagedItems.append(staged)
                }
            }
            downloadProgressFraction = 1.0
        } catch {
            errorMessage = "Download failed: \(error.localizedDescription)"
        }

        return stagedItems
    }

    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return keyWindow
        }
        if let firstScene = scenes.first {
            return ASPresentationAnchor(windowScene: firstScene)
        }
        return ASPresentationAnchor()
    }

    // MARK: - Private OAuth2 PKCE, Refresh & Keychain Helpers

    private func validAccessToken() async throws -> String {
        guard var current = session else {
            throw URLError(.userAuthenticationRequired)
        }

        // Return cached access token if still valid for at least 60 seconds
        if !current.accessToken.isEmpty && Date().addingTimeInterval(60) < current.expiresAt {
            return current.accessToken
        }

        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            if !current.accessToken.isEmpty {
                return current.accessToken
            }
            throw URLError(.userAuthenticationRequired)
        }

        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedClientID),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "grant_type", value: "refresh_token")
        ]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.userAuthenticationRequired)
        }

        let refreshed = try JSONDecoder().decode(OAuthTokenResponse.self, from: data)
        current.accessToken = refreshed.access_token
        if let newRefresh = refreshed.refresh_token, !newRefresh.isEmpty {
            current.refreshToken = newRefresh
        }
        current.expiresAt = Date().addingTimeInterval(TimeInterval(refreshed.expires_in ?? 3500))
        self.session = current
        Self.saveSessionToKeychain(current)
        return current.accessToken
    }

    private func exchangeAuthorizationCode(
        code: String,
        clientID: String,
        redirectURI: String,
        codeVerifier: String
    ) async throws {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: codeVerifier),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI)
        ]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if let oauthErr = try? JSONDecoder().decode(OAuthErrorResponse.self, from: data) {
                let msg = oauthErr.error_description ?? oauthErr.error ?? "HTTP \(http.statusCode)"
                throw NSError(domain: "GoogleOAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
            }
        }

        let tokenResponse = try JSONDecoder().decode(OAuthTokenResponse.self, from: data)
        let newSession = StoredGoogleSession(
            accessToken: tokenResponse.access_token,
            refreshToken: tokenResponse.refresh_token,
            expiresAt: Date().addingTimeInterval(TimeInterval(tokenResponse.expires_in ?? 3500)),
            emailAddress: nil,
            displayName: nil
        )
        self.session = newSession
        Self.saveSessionToKeychain(newSession)
    }

    private func fetchAccountProfile() async {
        guard var current = session,
              let token = try? await validAccessToken(),
              let url = URL(string: "https://www.googleapis.com/drive/v3/about?fields=user(displayName,emailAddress)") else {
            return
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        if let (data, _) = try? await URLSession.shared.data(for: req),
           let about = try? JSONDecoder().decode(GoogleDriveAboutResponse.self, from: data) {
            current.emailAddress = about.user?.emailAddress
            current.displayName = about.user?.displayName
            self.session = current
            self.signedInEmail = current.emailAddress
            self.signedInName = current.displayName
            Self.saveSessionToKeychain(current)
        }
    }

    private static func generatePKCECodeVerifier() -> String {
        var randomBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes)
        return Data(randomBytes).base64URLEncoded()
    }

    private static func s256CodeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncoded()
    }

    private static func saveSessionToKeychain(_ session: StoredGoogleSession) {
        guard let encoded = try? JSONEncoder().encode(session) else { return }
        deleteSessionFromKeychain()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: encoded,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func readSessionFromKeychain() -> StoredGoogleSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(StoredGoogleSession.self, from: data)
    }

    private static func deleteSessionFromKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}

private extension Data {
    func base64URLEncoded() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Google Account & Drive Multi-Select Sheet UI

public struct GoogleDriveImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var client = GoogleDriveClient()
    @State private var selectedFileIDs: Set<String> = []
    @State private var showingClientIDEditor: Bool = false
    @State private var showingSystemFilesFallback: Bool = false
    @State private var copiedBundleID: Bool = false

    public let allowedUTTypes: [UTType]
    public let acceptedKinds: Set<InputMediaKind>
    public let onImportItems: ([InputFileItem]) -> Void

    public init(
        allowedUTTypes: [UTType],
        acceptedKinds: Set<InputMediaKind>,
        onImportItems: @escaping ([InputFileItem]) -> Void
    ) {
        self.allowedUTTypes = allowedUTTypes
        self.acceptedKinds = acceptedKinds
        self.onImportItems = onImportItems
    }

    public var body: some View {
        NavigationStack {
            Group {
                if client.isAuthenticated {
                    authenticatedDriveBrowser
                } else {
                    signInAndSetupView
                }
            }
            .navigationTitle("Google Drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(client.isDownloading)
                }

                if client.isAuthenticated {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if let email = client.signedInEmail {
                                Text(email)
                            }
                            Button {
                                Task {
                                    await client.signInWithGoogleAccount(acceptedKinds: acceptedKinds)
                                }
                            } label: {
                                Label("Switch Google Account…", systemImage: "person.2")
                            }
                            Toggle("Show All File Types", isOn: $client.showAllFileTypes)
                                .onChange(of: client.showAllFileTypes) { _, _ in
                                    Task { await client.fetchFiles(acceptedKinds: acceptedKinds) }
                                }
                            Button {
                                showingClientIDEditor = true
                            } label: {
                                Label("OAuth Client ID Settings", systemImage: "gearshape")
                            }
                            Divider()
                            Button(role: .destructive) {
                                selectedFileIDs.removeAll()
                                client.signOut()
                            } label: {
                                Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        } label: {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                        }
                    }

                    if !selectedFileIDs.isEmpty {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Import (\(selectedFileIDs.count))") {
                                importSelectedFiles()
                            }
                            .fontWeight(.semibold)
                            .disabled(client.isDownloading)
                        }
                    }
                }
            }
            .task {
                if client.isAuthenticated && client.remoteFiles.isEmpty {
                    await client.fetchFiles(acceptedKinds: acceptedKinds)
                }
            }
            .sheet(isPresented: $showingClientIDEditor) {
                clientIDConfigurationSheet
            }
            .sheet(isPresented: $showingSystemFilesFallback) {
                DocumentPickerView(contentTypes: allowedUTTypes, originTag: .googleDrive) { urls, origin in
                    var staged: [InputFileItem] = []
                    for url in urls {
                        if let item = try? FileStagingService.stageIncomingURL(url, origin: origin) {
                            staged.append(item)
                        }
                    }
                    onImportItems(staged)
                    dismiss()
                }
            }
        }
    }

    // MARK: - Signed-In Google Drive Browser

    private var authenticatedDriveBrowser: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                if let email = client.signedInEmail {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                        Text(email)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("Read-Only • Local Processing")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                Picker("Drive View", selection: $client.scopeTab) {
                    ForEach(GoogleDriveClient.DriveScopeTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: client.scopeTab) { _, _ in
                    Task { await client.fetchFiles(acceptedKinds: acceptedKinds) }
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search files in Google Drive…", text: $client.searchQuery)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await client.fetchFiles(acceptedKinds: acceptedKinds) }
                        }
                    if !client.searchQuery.isEmpty {
                        Button {
                            client.searchQuery = ""
                            Task { await client.fetchFiles(acceptedKinds: acceptedKinds) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        Task { await client.fetchFiles(acceptedKinds: acceptedKinds) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .padding(9)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))

                if client.scopeTab == .myDrive && client.searchQuery.isEmpty && client.folderStack.count > 1 {
                    folderBreadcrumbStrip
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground))

            if client.isDownloading {
                VStack(spacing: 8) {
                    ProgressView(value: client.downloadProgressFraction)
                        .tint(.teal)
                    Text(client.statusMessage ?? "Downloading selected files…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color(.tertiarySystemGroupedBackground))
            }

            if let err = client.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }

            List {
                if client.isLoading && client.remoteFiles.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading Google Drive…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if client.remoteFiles.isEmpty {
                    ContentUnavailableView(
                        "No Matching Files",
                        systemImage: "folder.badge.questionmark",
                        description: Text("Try searching by filename or enable 'Show All File Types' in the account menu.")
                    )
                } else {
                    ForEach(client.remoteFiles) { file in
                        driveRow(for: file)
                    }

                    if client.nextPageToken != nil {
                        Button {
                            Task {
                                await client.fetchFiles(acceptedKinds: acceptedKinds, resetPagination: false)
                            }
                        } label: {
                            HStack {
                                Spacer()
                                if client.isLoading {
                                    ProgressView()
                                } else {
                                    Text("Load More Files…")
                                        .font(.subheadline.weight(.medium))
                                }
                                Spacer()
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private var folderBreadcrumbStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(client.folderStack.enumerated()), id: \.element.id) { idx, crumb in
                    if idx > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Button(crumb.name) {
                        Task { await client.popToFolder(at: idx, acceptedKinds: acceptedKinds) }
                    }
                    .font(.caption.weight(idx == client.folderStack.count - 1 ? .bold : .regular))
                    .foregroundStyle(idx == client.folderStack.count - 1 ? .primary : .blue)
                }
            }
        }
    }

    private func driveRow(for file: GoogleDriveRemoteFile) -> some View {
        let isSelected = selectedFileIDs.contains(file.id)

        return Button {
            if file.isFolder {
                Task { await client.enterFolder(file, acceptedKinds: acceptedKinds) }
            } else if isSelected {
                selectedFileIDs.remove(file.id)
            } else {
                selectedFileIDs.insert(file.id)
            }
        } label: {
            HStack(spacing: 12) {
                if file.isFolder {
                    Image(systemName: "folder.fill")
                        .font(.title3)
                        .foregroundStyle(.teal)
                        .frame(width: 26)
                } else {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? .teal : .secondary)
                        .frame(width: 26)
                }

                if !file.isFolder {
                    Image(systemName: file.iconName)
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(file.formattedSize)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if file.isFolder {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 3)
        }
        .disabled(client.isDownloading)
    }

    // MARK: - Sign-In & First-Time Google OAuth Setup View

    private var signInAndSetupView: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 32))
                            .foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connect a Google Account")
                                .font(.headline)
                            Text("Sign in with Google OAuth 2.0 (PKCE) to browse folders and select multiple files directly from Google Drive.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("iOS Google OAuth Client ID")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("123456789-abcdef.apps.googleusercontent.com", text: $client.clientID)
                            .font(.caption.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                    }

                    if let err = client.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task {
                            await client.signInWithGoogleAccount(acceptedKinds: acceptedKinds)
                        }
                    } label: {
                        HStack {
                            if client.isLoading {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "person.badge.key.fill")
                            }
                            Text("Sign In with Google Account")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .disabled(client.reversedClientIDScheme == nil || client.isLoading)
                }
                .padding(.vertical, 6)
            } header: {
                Text("Direct Google Account Sign-In")
            }

            Section("1-Minute Free Google Cloud Client ID Setup") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("1. Open **console.cloud.google.com**, select or create a project, and enable the **Google Drive API**.")
                        .font(.caption)
                    Text("2. Under **APIs & Services → OAuth consent screen**, add your Google email as a user (External / Testing is completely free). Then go to **Credentials → Create Credentials → OAuth client ID** and choose **Application type: iOS**.")
                        .font(.caption)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("3. Enter your exact App Bundle ID:")
                                .font(.caption)
                            Text(client.appBundleIdentifier)
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundStyle(.indigo)
                        }
                        Spacer()
                        Button(copiedBundleID ? "Copied" : "Copy ID") {
                            UIPasteboard.general.string = client.appBundleIdentifier
                            copiedBundleID = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Text("4. Paste the generated `*.apps.googleusercontent.com` Client ID above (or set `GoogleDriveOAuthClientID` in `Info.plist` to pre-configure it permanently).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section("Alternative • iOS Files App Provider") {
                Button {
                    showingSystemFilesFallback = true
                } label: {
                    Label("Open iOS Files Picker (If Google Drive App Installed)", systemImage: "folder.badge.person.crop")
                        .font(.subheadline)
                }
            }
        }
    }

    private var clientIDConfigurationSheet: some View {
        NavigationStack {
            Form {
                Section("iOS Google OAuth 2.0 Client ID") {
                    TextField("123456-abc.apps.googleusercontent.com", text: $client.clientID)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("App Bundle ID") {
                    Text(client.appBundleIdentifier)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("OAuth Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingClientIDEditor = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func importSelectedFiles() {
        let chosen = client.remoteFiles.filter { selectedFileIDs.contains($0.id) && !$0.isFolder }
        guard !chosen.isEmpty else { return }
        Task {
            let staged = await client.downloadAndStageSelectedFiles(chosen, acceptedKinds: acceptedKinds)
            if !staged.isEmpty {
                onImportItems(staged)
                dismiss()
            }
        }
    }
}
