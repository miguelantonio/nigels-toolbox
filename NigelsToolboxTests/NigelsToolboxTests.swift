import XCTest
import UniformTypeIdentifiers
@testable import NigelsToolbox

final class NigelsToolboxTests: XCTestCase {

    @MainActor
    func testAllSixBuiltInToolsSearchability() {
        let registry = ToolRegistry(includeBuiltInTools: true)
        XCTAssertEqual(registry.tools.count, 6)

        let audioMatches = registry.filteredTools(searchQuery: "flac mp3", category: nil)
        XCTAssertEqual(audioMatches.map { $0.id }, ["audio-transcriber"])

        let pdfSearchableMatches = registry.filteredTools(searchQuery: "searchable pdf", category: nil)
        XCTAssertEqual(pdfSearchableMatches.map { $0.id }, ["images-to-text-pdf"])

        let redlineMatches = registry.filteredTools(searchQuery: "contract redline docx", category: nil)
        XCTAssertEqual(redlineMatches.map { $0.id }, ["pdf-contract-redliner"])

        let metadataMatches = registry.filteredTools(searchQuery: "gps exif video", category: nil)
        XCTAssertEqual(metadataMatches.map { $0.id }, ["media-metadata-cleaner"])
    }

    @MainActor
    func testDynamicToolExtensionRegistration() {
        struct MockWordCounterTool: ToolboxTool {
            let id = "word-counter-extension"
            let title = "Document Statistics"
            let subtitle = "Count words, lines, and reading time across PDFs"
            let systemImage = "number.square"
            let tint: ToolTint = .emerald
            let category: ToolCategory = .utilities
            let searchKeywords = ["statistics", "word count", "reading time"]
            let acceptedMediaKinds: Set<InputMediaKind> = [.pdf]
            let configurableFields: [ToolOptionField] = []
            let outputBadge = "Unified .TXT"
            let outputUTType: UTType = .utf8PlainText
            let hardwareSummary = "CPU SIMD Scanner"

            func execute(
                inputs: [InputFileItem],
                options: ToolExecutionOptions,
                onProgress: @escaping @Sendable (ToolProgress) -> Void
            ) async throws -> ToolOutputArtifact {
                throw ToolboxExecutionError.noInputFiles
            }
        }

        let registry = ToolRegistry(includeBuiltInTools: true)
        registry.register(MockWordCounterTool())

        XCTAssertEqual(registry.tools.count, 7)
        let matches = registry.filteredTools(searchQuery: "reading time", category: .utilities)
        XCTAssertEqual(matches.first?.id, "word-counter-extension")
    }

    func testMinimalZIPArchiveRoundTrip() {
        let sampleXML = String(repeating: "<w:p><w:r><w:t>Confidential Clause 4.2 Indemnity</w:t></w:r></w:p>", count: 25)
        let archive = MinimalZIPArchive.createArchive(entries: [
            .init(path: "word/document.xml", data: Data(sampleXML.utf8))
        ])
        let extracted = MinimalZIPArchive.extractEntry(named: "word/document.xml", from: archive)
        XCTAssertNotNil(extracted)
        XCTAssertEqual(extracted.flatMap { String(data: $0, encoding: .utf8) }, sampleXML)
    }

    func testMediaExtensionClassification() {
        XCTAssertEqual(InputMediaKind.classify(url: URL(fileURLWithPath: "/tmp/interview.opus")), .audio)
        XCTAssertEqual(InputMediaKind.classify(url: URL(fileURLWithPath: "/tmp/memo.caf")), .audio)
        XCTAssertEqual(InputMediaKind.classify(url: URL(fileURLWithPath: "/tmp/clip.mov")), .video)
        XCTAssertEqual(InputMediaKind.classify(url: URL(fileURLWithPath: "/tmp/scan.heic")), .image)
        XCTAssertEqual(InputMediaKind.classify(url: URL(fileURLWithPath: "/tmp/contract.pdf")), .pdf)
        XCTAssertEqual(InputMediaKind.classify(url: URL(fileURLWithPath: "/tmp/draft_v2.docx")), .wordDocument)
        XCTAssertEqual(InputMediaKind.classify(url: URL(fileURLWithPath: "/tmp/legacy_agreement.doc")), .wordDocument)
    }

    func testTimestampFormatting() {
        XCTAssertEqual(SpeechTranscriptionEngine.formatTimestamp(0), "00:00")
        XCTAssertEqual(SpeechTranscriptionEngine.formatTimestamp(75.8), "01:15")
        XCTAssertEqual(SpeechTranscriptionEngine.formatTimestamp(3661.2), "01:01:01")
    }

    @MainActor
    func testAppGroupAndTwoSlotContractRouterHelpers() {
        XCTAssertEqual(AppGroupConfig.appGroupIdentifier, "group.cl.miguel.nigelstoolbox")

        let router = AppRouter()
        let first = InputFileItem(
            stagedURL: URL(fileURLWithPath: "/tmp/Original_v1.pdf"),
            originalFilename: "Original_v1.pdf",
            mediaKind: .pdf,
            sourceOrigin: .files,
            byteSize: 1024
        )
        let second = InputFileItem(
            stagedURL: URL(fileURLWithPath: "/tmp/Revised_v2.docx"),
            originalFilename: "Revised_v2.docx",
            mediaKind: .wordDocument,
            sourceOrigin: .files,
            byteSize: 2048
        )

        router.setSlotInputs([first], startingAt: 0, for: "pdf-contract-redliner")
        router.setSlotInputs([second], startingAt: 1, for: "pdf-contract-redliner")
        XCTAssertEqual(router.inputs(for: "pdf-contract-redliner").map(\.originalFilename), ["Original_v1.pdf", "Revised_v2.docx"])

        // Attempting to add a 3rd file to slot 1 must cap cleanly at 2 slots without orphaned items
        let third = InputFileItem(
            stagedURL: URL(fileURLWithPath: "/tmp/Stray_v3.pdf"),
            originalFilename: "Stray_v3.pdf",
            mediaKind: .pdf,
            sourceOrigin: .files,
            byteSize: 512
        )
        router.setSlotInputs([second, third], startingAt: 1, maxSlots: 2, for: "pdf-contract-redliner")
        XCTAssertEqual(router.inputs(for: "pdf-contract-redliner").count, 2)

        router.swapFirstTwoInputs(for: "pdf-contract-redliner")
        XCTAssertEqual(router.inputs(for: "pdf-contract-redliner").map(\.originalFilename), ["Revised_v2.docx", "Original_v1.pdf"])
    }

    func testOutputFileURLDisambiguatesSameSecondCollisions() throws {
        let firstURL = FileStagingService.makeOutputFileURL(prefix: "CollisionTest", fileExtension: "txt")
        try Data("one".utf8).write(to: firstURL)
        defer { try? FileManager.default.removeItem(at: firstURL) }

        let secondURL = FileStagingService.makeOutputFileURL(prefix: "CollisionTest", fileExtension: "txt")
        XCTAssertNotEqual(firstURL.lastPathComponent, secondURL.lastPathComponent)
        XCTAssertTrue(secondURL.lastPathComponent.hasSuffix("_2.txt"))
    }

    func testZIPArchiveCaseInsensitiveAndBackslashLookup() {
        let archive = MinimalZIPArchive.createArchive(entries: [
            .init(path: "Word\\Document.xml", data: Data("<w:document/>".utf8))
        ])
        let extracted = MinimalZIPArchive.extractEntry(named: "word/document.xml", from: archive)
        XCTAssertEqual(extracted.flatMap { String(data: $0, encoding: .utf8) }, "<w:document/>")
    }
}
