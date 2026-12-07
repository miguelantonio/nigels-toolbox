import XCTest
@testable import NigelsToolbox

final class ContractRedlinerToolTests: XCTestCase {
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

    func testDOCXvsDOCXLegalBlacklineGeneratesValidOOXMLAndInlineDiffs() async throws {
        let baseline = try TestMediaFixtures.makeDOCXContract(
            paragraphs: [
                "1. Confidentiality Term. Recipient shall hold Confidential Information in strict confidence for three (3) years.",
                "2. Governing Law. This Agreement is governed by the laws of the State of New York.",
                "3. Legacy Reporting. Vendor shall mail physical quarterly binders."
            ],
            filename: "NDA_v1.docx",
            in: workspaceURL
        )

        let revised = try TestMediaFixtures.makeDOCXContract(
            paragraphs: [
                "1. Confidentiality Term. Recipient shall hold Confidential Information in strict confidence for five (5) years.",
                "2. Governing Law. This Agreement is governed by the laws of the State of New York.",
                "3. Security Audit. Vendor shall maintain SOC2 Type II compliance annually."
            ],
            filename: "NDA_v2.docx",
            in: workspaceURL
        )

        let tool = PDFContractRedlinerTool()
        var options = tool.makeDefaultOptions()
        options.redlineMarkupStyle = .legalBlackline

        let artifact = try await tool.execute(inputs: [baseline, revised], options: options) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        XCTAssertEqual(artifact.fileURL.pathExtension, "docx")
        let docxArchiveData = try Data(contentsOf: artifact.fileURL)

        // Verify required ECMA-376 OOXML package entries exist and decompress cleanly
        XCTAssertNotNil(MinimalZIPArchive.extractEntry(named: "[Content_Types].xml", from: docxArchiveData))
        XCTAssertNotNil(MinimalZIPArchive.extractEntry(named: "_rels/.rels", from: docxArchiveData))
        XCTAssertNotNil(MinimalZIPArchive.extractEntry(named: "word/styles.xml", from: docxArchiveData))

        let documentXMLData = try XCTUnwrap(
            MinimalZIPArchive.extractEntry(named: "word/document.xml", from: docxArchiveData)
        )

        // Validate well-formed XML via Foundation XMLParser
        let xmlParser = XMLParser(data: documentXMLData)
        XCTAssertTrue(xmlParser.parse(), "Generated word/document.xml must be 100% well-formed XML")

        let xmlString = try XCTUnwrap(String(data: documentXMLData, encoding: .utf8))
        XCTAssertTrue(xmlString.contains("<w:strike/>"), "Legal blackline must include strikethrough runs")
        XCTAssertTrue(xmlString.contains("<w:u w:val=\"single\"/>"), "Legal blackline must include underlined insertion runs")
        XCTAssertTrue(xmlString.contains("three (3)"))
        XCTAssertTrue(xmlString.contains("five (5)"))

        // Verify rich in-app preview spans
        let preview = try XCTUnwrap(artifact.redlinePreview)
        XCTAssertEqual(preview.count, 3)
        XCTAssertTrue(preview[0].hasChanges, "Clause 1 was modified")
        XCTAssertFalse(preview[1].hasChanges, "Clause 2 was unchanged")
        XCTAssertTrue(preview[2].hasChanges, "Clause 3 was replaced")
    }

    func testWordTrackChangesMarkupEmitsNativeInsAndDelElements() async throws {
        let baseline = try TestMediaFixtures.makeDOCXContract(
            paragraphs: ["Payment is due within thirty (30) calendar days."],
            filename: "Draft_A.docx",
            in: workspaceURL
        )
        let revised = try TestMediaFixtures.makeDOCXContract(
            paragraphs: ["Payment is due within forty-five (45) business days."],
            filename: "Draft_B.docx",
            in: workspaceURL
        )

        let tool = PDFContractRedlinerTool()
        var options = tool.makeDefaultOptions()
        options.redlineMarkupStyle = .wordTrackChanges

        let artifact = try await tool.execute(inputs: [baseline, revised], options: options) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let docxData = try Data(contentsOf: artifact.fileURL)
        let docXML = try XCTUnwrap(MinimalZIPArchive.extractEntry(named: "word/document.xml", from: docxData))
        XCTAssertTrue(XMLParser(data: docXML).parse())

        let xmlText = try XCTUnwrap(String(data: docXML, encoding: .utf8))
        XCTAssertTrue(xmlText.contains("<w:del "), "Track Changes mode must emit <w:del>")
        XCTAssertTrue(xmlText.contains("<w:delText"), "Track Changes mode must emit <w:delText>")
        XCTAssertTrue(xmlText.contains("<w:ins "), "Track Changes mode must emit <w:ins>")
    }

    func testCrossFormatPDFvsDOCXRedlining() async throws {
        let pdfBaseline = try TestMediaFixtures.makeDigitalVectorPDF(
            pages: [
                "1. License Grant. Licensor grants Licensee a non-exclusive license in North America.\n\n2. Support. Standard email support is included."
            ],
            filename: "Signed_Baseline.pdf",
            in: workspaceURL
        )
        let docxRevised = try TestMediaFixtures.makeDOCXContract(
            paragraphs: [
                "1. License Grant. Licensor grants Licensee a worldwide perpetual license.",
                "2. Support. Standard email support is included."
            ],
            filename: "Counterparty_Markup.docx",
            in: workspaceURL
        )

        let tool = PDFContractRedlinerTool()
        let artifact = try await tool.execute(
            inputs: [pdfBaseline, docxRevised],
            options: tool.makeDefaultOptions()
        ) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let preview = try XCTUnwrap(artifact.redlinePreview)
        XCTAssertTrue(preview.contains(where: \.hasChanges))
        let plain = try XCTUnwrap(artifact.previewText)
        XCTAssertTrue(plain.contains("[-non-exclusive") || plain.contains("North America"))
        XCTAssertTrue(plain.contains("{+worldwide") || plain.contains("perpetual"))
    }

    func testContractRedlinerRequiresAtLeastTwoDocuments() async throws {
        let singleDoc = try TestMediaFixtures.makeDOCXContract(
            paragraphs: ["Sole document."],
            filename: "OnlyOne.docx",
            in: workspaceURL
        )

        let tool = PDFContractRedlinerTool()
        do {
            _ = try await tool.execute(inputs: [singleDoc], options: tool.makeDefaultOptions()) { _ in }
            XCTFail("Expected insufficientInputFiles error when only 1 document is supplied")
        } catch let error as ToolboxExecutionError {
            if case .insufficientInputFiles(let minCount, _) = error {
                XCTAssertEqual(minCount, 2)
            } else {
                XCTFail("Unexpected ToolboxExecutionError: \(error)")
            }
        }
    }
}
