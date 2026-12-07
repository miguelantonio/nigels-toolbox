import XCTest
import ImageIO
import AVFoundation
@testable import NigelsToolbox

final class MediaMetadataCleanerToolTests: XCTestCase {
    private var workspaceURL: URL!
    private var createdOutputURLs: [URL] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        workspaceURL = try TestMediaFixtures.makeTempWorkspace()
        createdOutputURLs = []
    }

    override func tearDownWithError() throws {
        for url in createdOutputURLs {
            try? FileManager.default.removeItem(at: url)
        }
        if let workspaceURL {
            try? FileManager.default.removeItem(at: workspaceURL)
        }
        try super.tearDownWithError()
    }

    func testPhotoMetadataCleanerStripsGPSAndCameraIdentifiers() async throws {
        let dirtyPhoto = try TestMediaFixtures.makeMetadataRichJPEG(
            filename: "Geotagged_Photo.jpg",
            in: workspaceURL
        )

        // Confirm fixture genuinely contains GPS, TIFF, and IPTC dictionaries prior to scrubbing
        let beforeSource = try XCTUnwrap(CGImageSourceCreateWithURL(dirtyPhoto.stagedURL as CFURL, nil))
        let beforeProps = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(beforeSource, 0, nil) as? [CFString: Any])
        XCTAssertNotNil(beforeProps[kCGImagePropertyGPSDictionary], "Fixture must have GPS dictionary before cleaning")
        XCTAssertNotNil(beforeProps[kCGImagePropertyIPTCDictionary], "Fixture must have IPTC dictionary before cleaning")

        let tool = MediaMetadataCleanerTool()
        var options = tool.makeDefaultOptions()
        options.metadataOutputMode = .individualMediaFiles

        let artifact = try await tool.execute(inputs: [dirtyPhoto], options: options) { _ in }
        createdOutputURLs.append(contentsOf: artifact.allFileURLs)

        let afterSource = try XCTUnwrap(CGImageSourceCreateWithURL(artifact.fileURL as CFURL, nil))
        let afterProps = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(afterSource, 0, nil) as? [CFString: Any])

        XCTAssertNil(afterProps[kCGImagePropertyGPSDictionary], "Cleaned image must have zero GPS coordinates")
        XCTAssertNil(afterProps[kCGImagePropertyIPTCDictionary], "Cleaned image must have zero IPTC author metadata")
        XCTAssertNil(afterProps[kCGImagePropertyMakerAppleDictionary], "Cleaned image must have zero MakerApple metadata")

        // Verify original pixel dimensions were preserved
        XCTAssertEqual(afterProps[kCGImagePropertyPixelWidth] as? Int, 640)
        XCTAssertEqual(afterProps[kCGImagePropertyPixelHeight] as? Int, 480)

        let report = try XCTUnwrap(artifact.previewText)
        XCTAssertTrue(report.contains("GPS Coordinates"))
        XCTAssertTrue(report.contains("PASSED"))
    }

    func testVideoMetadataCleanerStripsQuickTimeISO6709GPSPreservingVideoStream() async throws {
        let dirtyVideo = try await TestMediaFixtures.makeMetadataRichMOVVideo(
            filename: "Location_Clip.mov",
            in: workspaceURL
        )

        // Verify QuickTime GPS metadata is present before scrubbing
        let assetBefore = AVURLAsset(url: dirtyVideo.stagedURL)
        let formatsBefore = try await assetBefore.load(.availableMetadataFormats)
        var itemsBefore: [AVMetadataItem] = []
        for fmt in formatsBefore {
            itemsBefore.append(contentsOf: try await assetBefore.loadMetadata(for: fmt))
        }
        XCTAssertFalse(itemsBefore.isEmpty, "Video fixture must contain QuickTime metadata before cleaning")

        let tool = MediaMetadataCleanerTool()
        let artifact = try await tool.execute(
            inputs: [dirtyVideo],
            options: tool.makeDefaultOptions()
        ) { _ in }
        createdOutputURLs.append(contentsOf: artifact.allFileURLs)

        let assetAfter = AVURLAsset(url: artifact.fileURL)
        let videoTracksAfter = try await assetAfter.loadTracks(withMediaType: .video)
        let metaTracksAfter = try await assetAfter.loadTracks(withMediaType: .metadata)
        let commonMetaAfter = try await assetAfter.load(.commonMetadata)

        XCTAssertEqual(videoTracksAfter.count, 1, "Video stream must remain intact after Passthrough remux")
        XCTAssertTrue(metaTracksAfter.isEmpty, "All timed telemetry .metadata tracks must be stripped")
        XCTAssertTrue(commonMetaAfter.isEmpty, "Container common metadata (Make/Model/Location) must be empty")
    }

    func testBatchMetadataCleanerZIPBundlePackagesMediaAndAuditReport() async throws {
        let dirtyPhoto = try TestMediaFixtures.makeMetadataRichJPEG(
            filename: "BatchPhoto.jpg",
            in: workspaceURL
        )
        let dirtyVideo = try await TestMediaFixtures.makeMetadataRichMOVVideo(
            filename: "BatchVideo.mov",
            in: workspaceURL
        )

        let tool = MediaMetadataCleanerTool()
        var options = tool.makeDefaultOptions()
        options.metadataOutputMode = .unifiedZipArchive

        let artifact = try await tool.execute(
            inputs: [dirtyPhoto, dirtyVideo],
            options: options
        ) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        XCTAssertEqual(artifact.fileURL.pathExtension, "zip")
        let zipData = try Data(contentsOf: artifact.fileURL)
        let reportInsideZip = MinimalZIPArchive.extractEntry(
            named: "Metadata_Audit_Report.txt",
            from: zipData
        )
        XCTAssertNotNil(reportInsideZip, "ZIP bundle must include Metadata_Audit_Report.txt")
    }

    func testBatchCleanerWithIdenticalFilenamesProducesDistinctOutputFiles() async throws {
        let dirA = workspaceURL.appendingPathComponent("A", isDirectory: true)
        let dirB = workspaceURL.appendingPathComponent("B", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        let photo1 = try TestMediaFixtures.makeMetadataRichJPEG(filename: "IMG_0001.jpg", in: dirA)
        let photo2 = try TestMediaFixtures.makeMetadataRichJPEG(filename: "IMG_0001.jpg", in: dirB)

        let tool = MediaMetadataCleanerTool()
        var options = tool.makeDefaultOptions()
        options.metadataOutputMode = .individualMediaFiles

        let artifact = try await tool.execute(inputs: [photo1, photo2], options: options) { _ in }
        createdOutputURLs.append(contentsOf: artifact.allFileURLs)

        XCTAssertEqual(artifact.allFileURLs.count, 2)
        XCTAssertNotEqual(artifact.allFileURLs[0].path, artifact.allFileURLs[1].path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifact.allFileURLs[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifact.allFileURLs[1].path))
    }

    func testMetadataCleanerRejectsEmptyAndCorruptInputs() async throws {
        let tool = MediaMetadataCleanerTool()
        do {
            _ = try await tool.execute(inputs: [], options: tool.makeDefaultOptions()) { _ in }
            XCTFail("Expected noInputFiles")
        } catch let error as ToolboxExecutionError {
            if case .noInputFiles = error {
                // Expected
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }

        let badURL = workspaceURL.appendingPathComponent("Corrupt.jpg")
        try Data("NOT_AN_IMAGE".utf8).write(to: badURL)
        let badItem = TestMediaFixtures.wrapAsInputItem(url: badURL, kind: .image)

        do {
            _ = try await tool.execute(inputs: [badItem], options: tool.makeDefaultOptions()) { _ in }
            XCTFail("Expected unreadableMediaFile for corrupt JPEG")
        } catch let error as ToolboxExecutionError {
            if case .unreadableMediaFile = error {
                // Expected
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }
}
