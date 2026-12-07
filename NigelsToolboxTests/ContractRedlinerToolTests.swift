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

    func testRTFvsODTContractExtractionAndRedline() async throws {
        let rtfBaseline = try TestMediaFixtures.makeRTFContract(
            paragraphs: [
                "1. Fees. Client shall pay monthly fee of $1,000.",
                "2. Notice. Written notice requires 15 days."
            ],
            filename: "Agreement_v1.rtf",
            in: workspaceURL
        )
        let odtRevised = try TestMediaFixtures.makeODTContract(
            paragraphs: [
                "1. Fees. Client shall pay monthly fee of $1,500.",
                "2. Notice. Written notice requires 30 days."
            ],
            filename: "Agreement_v2.odt",
            in: workspaceURL
        )

        let tool = PDFContractRedlinerTool()
        let artifact = try await tool.execute(
            inputs: [rtfBaseline, odtRevised],
            options: tool.makeDefaultOptions()
        ) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let preview = try XCTUnwrap(artifact.redlinePreview)
        XCTAssertEqual(preview.count, 2)
        XCTAssertTrue(preview.allSatisfy(\.hasChanges))
        let plain = try XCTUnwrap(artifact.previewText)
        XCTAssertTrue(plain.contains("$1,000"))
        XCTAssertTrue(plain.contains("$1,500"))
    }

    func testXMLSpecialCharactersAndControlCharsProduceValidOOXML() async throws {
        let baseline = try TestMediaFixtures.makeDOCXContract(
            paragraphs: ["Clause A: \"Alpha & Beta\" <Party 1> pays $500."],
            filename: "Chars_v1.docx",
            in: workspaceURL
        )
        let revised = try TestMediaFixtures.makeDOCXContract(
            paragraphs: ["Clause A: \"Alpha & Gamma\" <Party 1> pays $750."],
            filename: "Chars_v2.docx",
            in: workspaceURL
        )

        let tool = PDFContractRedlinerTool()
        let artifact = try await tool.execute(
            inputs: [baseline, revised],
            options: tool.makeDefaultOptions()
        ) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let docxData = try Data(contentsOf: artifact.fileURL)
        let docXML = try XCTUnwrap(MinimalZIPArchive.extractEntry(named: "word/document.xml", from: docxData))
        XCTAssertTrue(XMLParser(data: docXML).parse(), "XML special characters must be safely escaped")
    }

    func testIdenticalContractsProduceZeroChanges() async throws {
        let clauses = [
            "1. Confidentiality. All information remains confidential.",
            "2. Term. This agreement runs for twelve months."
        ]
        let doc1 = try TestMediaFixtures.makeDOCXContract(paragraphs: clauses, filename: "Same_1.docx", in: workspaceURL)
        let doc2 = try TestMediaFixtures.makeDOCXContract(paragraphs: clauses, filename: "Same_2.docx", in: workspaceURL)

        let tool = PDFContractRedlinerTool()
        let artifact = try await tool.execute(inputs: [doc1, doc2], options: tool.makeDefaultOptions()) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let preview = try XCTUnwrap(artifact.redlinePreview)
        XCTAssertEqual(preview.count, 2)
        XCTAssertTrue(preview.allSatisfy { !$0.hasChanges })
        XCTAssertEqual(artifact.metrics.first(where: { $0.label == "Changed Clauses" })?.value, "0")
    }

    func testLargeContractFallsBackToLinearAnchorMatcherWithoutOOM() async throws {
        // 1,650 paragraphs each -> midM * midN > 2,500,000 triggers the O(N) anchor fallback safely
        let baseClauses = (1...1_650).map { "Section \($0). Standard covenant number \($0) remains binding." }
        var revClauses = baseClauses
        revClauses[0] = "Section 1. Modified opening covenant number 1 remains binding."
        revClauses[800] = "Section 801. Updated mid-contract clause number 801 with revised liability."
        revClauses[1_649] = "Section 1650. Updated closing covenant number 1650."

        let doc1 = try TestMediaFixtures.makeDOCXContract(paragraphs: baseClauses, filename: "Huge_v1.docx", in: workspaceURL)
        let doc2 = try TestMediaFixtures.makeDOCXContract(paragraphs: revClauses, filename: "Huge_v2.docx", in: workspaceURL)

        let tool = PDFContractRedlinerTool()
        let artifact = try await tool.execute(inputs: [doc1, doc2], options: tool.makeDefaultOptions()) { _ in }
        createdOutputURLs.append(artifact.fileURL)

        let preview = try XCTUnwrap(artifact.redlinePreview)
        let changedCount = preview.filter(\.hasChanges).count
        XCTAssertEqual(changedCount, 3, "Only the 3 modified clauses out of 1,650 should be flagged")
    }
}
