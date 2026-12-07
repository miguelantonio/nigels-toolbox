import XCTest
import PDFKit
@testable import NigelsToolbox

final class ImagesOCRAndPDFToolsTests: XCTestCase {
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

    // MARK: - Tool 2: Images OCR -> Unified .TXT

    func testImagesOCRToTextToolUnifiesMultipleImagesInOrder() async throws {
        let img1 = try TestMediaFixtures.makeCrispTextImage(
            lines: ["ALPHA CONTRACT HEADER", "FIRST PAGE CONTENT 1024"],
            filename: "Page1.png",
            in: workspaceURL
        )
        let img2 = try TestMediaFixtures.makeCrispTextImage(
            lines: ["OMEGA APPENDIX SUMMARY", "SECOND PAGE TOTAL 2048"],
            filename: "Page2.png",
            in: workspaceURL
        )

        let tool = ImagesOCRToTextTool()
        var options = tool.makeDefaultOptions()
        options.includeSectionHeaders = true

        let artifact = try await tool.execute(inputs: [img1, img2], options: options) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: artifact.fileURL.path))
        XCTAssertEqual(artifact.fileURL.pathExtension, "txt")

        let diskText = try String(contentsOf: artifact.fileURL, encoding: .utf8)
        XCTAssertTrue(diskText.localizedCaseInsensitiveContains("ALPHA"))
        XCTAssertTrue(diskText.localizedCaseInsensitiveContains("1024"))
        XCTAssertTrue(diskText.localizedCaseInsensitiveContains("OMEGA"))
        XCTAssertTrue(diskText.localizedCaseInsensitiveContains("2048"))

        // Verify strict input queue order (Page1 appears before Page2)
        let alphaRange = try XCTUnwrap(diskText.range(of: "Page1.png"))
        let omegaRange = try XCTUnwrap(diskText.range(of: "Page2.png"))
        XCTAssertLessThan(alphaRange.lowerBound, omegaRange.lowerBound)
    }

    // MARK: - Tool 3: Images -> Unified Searchable / Reflowed Text PDF

    func testImagesToSearchableScanPDFEmbedsSelectableTextLayer() async throws {
        let img1 = try TestMediaFixtures.makeCrispTextImage(
            lines: ["SEARCHABLE SCAN LAYER", "SERIAL CODE 774411"],
            filename: "Scan1.png",
            in: workspaceURL
        )
        let img2 = try TestMediaFixtures.makeCrispTextImage(
            lines: ["SECOND SCAN EXHIBIT", "VERIFIED LOCAL OCR"],
            filename: "Scan2.png",
            in: workspaceURL
        )

        let tool = ImagesToTextPDFTool()
        var options = tool.makeDefaultOptions()
        options.pdfStyle = .searchableImageScan

        let artifact = try await tool.execute(inputs: [img1, img2], options: options) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let pdfDoc = try XCTUnwrap(PDFDocument(url: artifact.fileURL))
        XCTAssertEqual(pdfDoc.pageCount, 2)

        // Verify PDFKit can select/search the invisible CoreText OCR glyph layer overlaid on the image pages!
        let embeddedPDFText = try XCTUnwrap(pdfDoc.string)
        XCTAssertTrue(embeddedPDFText.localizedCaseInsensitiveContains("774411"))
        XCTAssertTrue(embeddedPDFText.localizedCaseInsensitiveContains("EXHIBIT"))
    }

    func testImagesToCleanReflowedTextPDFGeneratesPaginatedDocument() async throws {
        let img = try TestMediaFixtures.makeCrispTextImage(
            lines: ["CLEAN TYPOGRAPHY PDF MODE", "REFLOWED PARAGRAPH OUTPUT"],
            filename: "Reflow.png",
            in: workspaceURL
        )

        let tool = ImagesToTextPDFTool()
        var options = tool.makeDefaultOptions()
        options.pdfStyle = .cleanReflowedText

        let artifact = try await tool.execute(inputs: [img], options: options) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let pdfDoc = try XCTUnwrap(PDFDocument(url: artifact.fileURL))
        XCTAssertGreaterThanOrEqual(pdfDoc.pageCount, 1)
        let extracted = try XCTUnwrap(pdfDoc.string)
        XCTAssertTrue(extracted.localizedCaseInsensitiveContains("TYPOGRAPHY"))
    }

    // MARK: - Tool 4: PDFs Text & OCR -> Unified .TXT

    func testPDFTextAndOCRToolHybridExtractsBothVectorAndScannedPDFs() async throws {
        let digitalPDF = try TestMediaFixtures.makeDigitalVectorPDF(
            pages: ["DIGITAL VECTOR CLAUSE 501 WITH EMBEDDED GLYPHS FOR INSTANT EXTRACTION."],
            filename: "Digital.pdf",
            in: workspaceURL
        )
        let scannedPDF = try TestMediaFixtures.makeScannedBitmapOnlyPDF(
            pageLines: ["SCANNED BITMAP CLAUSE 909", "RASTER OCR FALLBACK"],
            filename: "Scanned.pdf",
            in: workspaceURL
        )

        // Confirm our scanned fixture genuinely has zero embedded PDF text before running the tool
        let rawScannedDoc = try XCTUnwrap(PDFDocument(url: scannedPDF.stagedURL))
        let rawScannedString = (rawScannedDoc.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(rawScannedString.isEmpty, "Scanned PDF fixture should contain zero vector text")

        let tool = PDFTextAndOCRTool()
        var options = tool.makeDefaultOptions()
        options.pdfExtractionMode = .smartHybrid

        let artifact = try await tool.execute(inputs: [digitalPDF, scannedPDF], options: options) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let unifiedText = try String(contentsOf: artifact.fileURL, encoding: .utf8)
        XCTAssertTrue(unifiedText.localizedCaseInsensitiveContains("501"), "Should include digital vector page text")
        XCTAssertTrue(unifiedText.localizedCaseInsensitiveContains("909"), "Should OCR scanned bitmap page text")

        // Verify hybrid telemetry recorded 1 digital fast-path page and 1 Neural Engine OCR page ("1/1")
        let pagesMetric = artifact.metrics.first(where: { $0.label == "Pages (Dig/OCR)" })
        XCTAssertEqual(pagesMetric?.value, "1/1")
    }

    func testPDFTextAndOCRHandlesRotatedScannedPage() async throws {
        let rotatedPDF = try TestMediaFixtures.makeRotatedScannedPDF(
            pageLines: ["ROTATED SCAN PAGE 8844", "UPRIGHT OCR CHECK"],
            rotationDegrees: 90,
            filename: "Rotated90.pdf",
            in: workspaceURL
        )

        let tool = PDFTextAndOCRTool()
        var options = tool.makeDefaultOptions()
        options.pdfExtractionMode = .forceFullOCR

        let artifact = try await tool.execute(inputs: [rotatedPDF], options: options) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let text = try String(contentsOf: artifact.fileURL, encoding: .utf8)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("8844") || text.localizedCaseInsensitiveContains("ROTATED"))
    }

    func testCorruptPDFThrowsUnreadableMediaFile() async throws {
        let badURL = workspaceURL.appendingPathComponent("Broken.pdf")
        try Data("NOT_A_PDF".utf8).write(to: badURL)
        let badItem = TestMediaFixtures.wrapAsInputItem(url: badURL, kind: .pdf)

        let tool = PDFTextAndOCRTool()
        do {
            _ = try await tool.execute(inputs: [badItem], options: tool.makeDefaultOptions()) { _ in }
            XCTFail("Expected unreadableMediaFile for corrupt PDF")
        } catch let error as ToolboxExecutionError {
            if case .unreadableMediaFile = error {
                // Expected
            } else {
                XCTFail("Unexpected error case: \(error)")
            }
        }
    }

    func testImageAndPDFToolsRejectEmptyInputs() async {
        let tools: [any ToolboxTool] = [
            ImagesOCRToTextTool(),
            ImagesToTextPDFTool(),
            PDFTextAndOCRTool()
        ]
        for tool in tools {
            do {
                _ = try await tool.execute(inputs: [], options: tool.makeDefaultOptions()) { _ in }
                XCTFail("Expected noInputFiles for \(tool.id)")
            } catch let error as ToolboxExecutionError {
                if case .noInputFiles = error {
                    // Expected
                } else {
                    XCTFail("Unexpected error for \(tool.id): \(error)")
                }
            } catch {
                XCTFail("Unexpected non-toolbox error for \(tool.id): \(error)")
            }
        }
    }
}
