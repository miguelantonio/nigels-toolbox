import XCTest
@testable import NigelsToolbox

/// Unit tests covering core infrastructure: Share Extension inbox manifest handoff,
/// AppRouter multi-tool routing & queue mutations, FileStagingService staging/history/sanitization,
/// MinimalZIPArchive CRC-32 & malformed-archive resilience, and 11-language bundle localization integrity.
final class CoreInfrastructureTests: XCTestCase {
    private var workspaceURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        workspaceURL = try TestMediaFixtures.makeTempWorkspace()
    }

    override func tearDownWithError() throws {
        if let workspaceURL {
            try? FileManager.default.removeItem(at: workspaceURL)
        }
        try super.tearDownWithError()
    }

    // MARK: - 1. SharedInboxManifest Round-Trip & Single-Consumption Guarantee

    func testSharedInboxManifestSaveAndConsumeOnce() throws {
        // Clear any leftover manifest before testing
        _ = SharedInboxManifest.consumePending()

        let entries = [
            SharedInboxManifest.StagedEntry(
                relativeFilename: "abc12345_Memo.m4a",
                originalFilename: "Memo.m4a",
                mediaKind: .audio
            ),
            SharedInboxManifest.StagedEntry(
                relativeFilename: "def67890_Clip.mov",
                originalFilename: "Clip.mov",
                mediaKind: .video
            )
        ]
        let manifest = SharedInboxManifest(preferredToolID: "audio-transcriber", entries: entries)
        try manifest.save()

        let consumed = try XCTUnwrap(SharedInboxManifest.consumePending())
        XCTAssertEqual(consumed.batchID, manifest.batchID)
        XCTAssertEqual(consumed.preferredToolID, "audio-transcriber")
        XCTAssertEqual(consumed.entries.count, 2)
        XCTAssertEqual(consumed.entries[0].originalFilename, "Memo.m4a")
        XCTAssertEqual(consumed.entries[1].mediaKind, .video)

        // Second call must return nil so shared batches are never imported twice
        XCTAssertNil(SharedInboxManifest.consumePending())
    }

    func testInboxDeepLinkURLConstruction() {
        let genericURL = AppGroupConfig.inboxDeepLinkURL()
        XCTAssertEqual(genericURL.scheme, "nigelstoolbox")
        XCTAssertEqual(genericURL.host, "inbox")

        let targetedURL = AppGroupConfig.inboxDeepLinkURL(preferredToolID: "pdf-contract-redliner")
        let comps = URLComponents(url: targetedURL, resolvingAgainstBaseURL: false)
        XCTAssertEqual(comps?.queryItems?.first(where: { $0.name == "tool" })?.value, "pdf-contract-redliner")
    }

    // MARK: - 2. AppRouter Routing & Queue Lifecycle

    @MainActor
    func testAppRouterAutoRoutesSingleMatchAndPromptsOnMultipleMatches() {
        let registry = ToolRegistry(includeBuiltInTools: true)
        let router = AppRouter()

        // Audio matches ONLY Audio Transcriber -> direct navigation without picker modal
        let audioItem = InputFileItem(
            stagedURL: workspaceURL.appendingPathComponent("clip.mp3"),
            originalFilename: "clip.mp3",
            mediaKind: .audio,
            sourceOrigin: .sharedExternal,
            byteSize: 4096
        )
        router.routeStagedIncomingItems([audioItem], preferredToolID: nil, registry: registry)
        XCTAssertNil(router.pendingIncomingBatch)
        XCTAssertEqual(router.navigationPath.last, "audio-transcriber")
        XCTAssertEqual(router.inputs(for: "audio-transcriber").count, 1)

        // Images match 3 tools (OCR, Text PDF, Metadata Cleaner) -> triggers tool picker sheet
        let imageItem = InputFileItem(
            stagedURL: workspaceURL.appendingPathComponent("scan.jpg"),
            originalFilename: "scan.jpg",
            mediaKind: .image,
            sourceOrigin: .photos,
            byteSize: 8192
        )
        router.routeStagedIncomingItems([imageItem], preferredToolID: nil, registry: registry)
        XCTAssertNotNil(router.pendingIncomingBatch)
        XCTAssertEqual(router.pendingIncomingBatch?.compatibleTools.count, 3)

        // Explicit preferredToolID overrides ambiguity and routes directly
        router.pendingIncomingBatch = nil
        router.routeStagedIncomingItems([imageItem], preferredToolID: "images-to-text-pdf", registry: registry)
        XCTAssertNil(router.pendingIncomingBatch)
        XCTAssertEqual(router.navigationPath.last, "images-to-text-pdf")
    }

    @MainActor
    func testAppRouterMoveRemoveAndClearQueueOperations() throws {
        let router = AppRouter()
        let toolID = "images-ocr-txt"

        var items: [InputFileItem] = []
        for idx in 1...3 {
            let url = workspaceURL.appendingPathComponent("Page_\(idx).png")
            try Data("img\(idx)".utf8).write(to: url)
            items.append(
                InputFileItem(
                    stagedURL: url,
                    originalFilename: "Page_\(idx).png",
                    mediaKind: .image,
                    sourceOrigin: .files,
                    byteSize: 4
                )
            )
        }

        router.appendInputs(items, to: toolID)
        router.moveInputs(from: IndexSet(integer: 2), to: 0, for: toolID)
        XCTAssertEqual(router.inputs(for: toolID).map(\.originalFilename), ["Page_3.png", "Page_1.png", "Page_2.png"])

        router.removeInputs(at: IndexSet(integer: 1), for: toolID)
        XCTAssertEqual(router.inputs(for: toolID).map(\.originalFilename), ["Page_3.png", "Page_2.png"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: items[0].stagedURL.path))

        router.clearInputs(for: toolID)
        XCTAssertTrue(router.inputs(for: toolID).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: items[2].stagedURL.path))
    }

    // MARK: - 3. FileStagingService Sanitization, Staging & Saved Outputs History

    func testFileStagingSanitizeFilenameAndStageLocalURL() throws {
        XCTAssertEqual(FileStagingService.sanitizeFilename("My:Bad/File*Name?.pdf"), "My_Bad_File_Name_.pdf")
        XCTAssertEqual(FileStagingService.sanitizeFilename("   "), "File")

        let srcURL = workspaceURL.appendingPathComponent("Contract Draft.txt")
        try Data("Hello contract".utf8).write(to: srcURL)

        let staged = try FileStagingService.stageIncomingURL(srcURL, origin: .files)
        defer { FileStagingService.removeStagedFile(staged) }

        XCTAssertEqual(staged.mediaKind, .wordDocument)
        XCTAssertEqual(staged.originalFilename, "Contract Draft.txt")
        XCTAssertEqual(staged.byteSize, Int64("Hello contract".utf8.count))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.stagedURL.path))
    }

    func testSavedOutputsListAndDeleteLifecycle() throws {
        let outURL = FileStagingService.makeOutputFileURL(prefix: "UnitTest_HistoryCheck", fileExtension: "txt")
        try Data("Saved output payload".utf8).write(to: outURL)
        defer { try? FileManager.default.removeItem(at: outURL) }

        let listed = FileStagingService.listSavedOutputs()
        let match = try XCTUnwrap(listed.first(where: { $0.fileURL.lastPathComponent == outURL.lastPathComponent }))
        XCTAssertEqual(match.fileExtensionBadge, "TXT")
        XCTAssertGreaterThan(match.byteSize, 0)

        FileStagingService.deleteSavedOutput(match)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outURL.path))
    }

    // MARK: - 4. MinimalZIPArchive IEEE CRC-32 & Edge-Case Resilience

    func testMinimalZIPArchiveStandardCRC32VectorAndCorruptResilience() {
        // Official IEEE 802.3 CRC-32 check vector for ASCII "123456789" is 0xCBF43926
        XCTAssertEqual(MinimalZIPArchive.crc32IEEE(Data("123456789".utf8)), 0xCBF4_3926)

        // Corrupt / truncated payloads must return nil cleanly without crashing
        XCTAssertNil(MinimalZIPArchive.extractEntry(named: "word/document.xml", from: Data()))
        XCTAssertNil(MinimalZIPArchive.extractEntry(named: "word/document.xml", from: Data("too short".utf8)))
        XCTAssertNil(MinimalZIPArchive.extractEntry(named: "word/document.xml", from: Data(repeating: 0xAB, count: 128)))

        // Multi-entry archive mixing Stored, Deflated, and 0-byte entries
        let archive = MinimalZIPArchive.createArchive(entries: [
            .init(path: "empty.txt", data: Data(), preferStored: false),
            .init(path: "stored.bin", data: Data([0x01, 0x02, 0x03, 0x04]), preferStored: true),
            .init(path: "compressed.xml", data: Data(String(repeating: "<clause>OK</clause>", count: 40).utf8), preferStored: false)
        ])

        XCTAssertEqual(MinimalZIPArchive.extractEntry(named: "empty.txt", from: archive), Data())
        XCTAssertEqual(MinimalZIPArchive.extractEntry(named: "stored.bin", from: archive), Data([0x01, 0x02, 0x03, 0x04]))
        XCTAssertEqual(
            MinimalZIPArchive.extractEntry(named: "compressed.xml", from: archive).flatMap { String(data: $0, encoding: .utf8) },
            String(repeating: "<clause>OK</clause>", count: 40)
        )
        XCTAssertNil(MinimalZIPArchive.extractEntry(named: "does/not/exist.xml", from: archive))
    }

    // MARK: - 5. Multi-Language Bundle Localization Integrity (All 11 Languages)

    func testAllElevenLanguagesAreBundledAndTranslated() throws {
        let expectedLanguages = ["en", "es", "pt-BR", "fr", "de", "it", "zh-Hans", "ja", "ko", "ar", "ru"]
        let appBundle = Bundle.main
        let probeKeys = [
            "Audio Transcriber",
            "Contract Redliner",
            "Auto-Detect Language",
            "Recent Outputs",
            "100% Offline • Free Forever"
        ]

        for lang in expectedLanguages {
            let lprojPath = try XCTUnwrap(
                appBundle.path(forResource: lang, ofType: "lproj")
                    ?? appBundle.path(forResource: lang.lowercased(), ofType: "lproj"),
                "Missing bundled localization directory \(lang).lproj"
            )
            let langBundle = try XCTUnwrap(Bundle(path: lprojPath))

            for key in probeKeys {
                let translated = langBundle.localizedString(forKey: key, value: "__MISSING__", table: "Localizable")
                XCTAssertNotEqual(translated, "__MISSING__", "Missing key '\(key)' in \(lang).lproj")
                XCTAssertFalse(translated.isEmpty)
                if lang != "en" {
                    XCTAssertNotEqual(translated, key, "Key '\(key)' was left untranslated in \(lang).lproj")
                }
            }
        }
    }
}
