import Foundation
import UIKit
import PDFKit

/// 100% Local iPhone-Native Contract Extraction, Clause Alignment, Word-Level Diff, and ECMA-376 `.docx` Redline Generator.
/// Compares any combination of `.pdf` (digital or scanned via Vision OCR), `.docx`, `.doc`, `.rtf`, `.odt`, or `.txt`
/// strictly offline on Apple Silicon and writes a ready-to-open `.docx` redline file.
public enum ContractRedlineEngine {

    public struct RedlineRunSummary: Sendable {
        public let docxURL: URL
        public let plainTextSummary: String
        public let previewParagraphs: [RedlineParagraphPreview]
        public let unchangedClauses: Int
        public let modifiedClauses: Int
        public let insertedWords: Int
        public let deletedWords: Int
    }

    // MARK: - Public Entry Point

    public static func generateContractRedlineDOCX(
        baselineItem: InputFileItem,
        revisedItem: InputFileItem,
        options: ToolExecutionOptions,
        onProgress: @escaping @Sendable (ToolProgress) -> Void
    ) async throws -> RedlineRunSummary {
        let engineLabel = "Local Clause Diff + OOXML Writer"

        onProgress(
            ToolProgress(
                fractionCompleted: 0.08,
                currentStepDescription: "Extracting baseline contract (\(baselineItem.originalFilename))…",
                processedUnits: 0,
                totalUnits: 3,
                hardwareEngineLabel: engineLabel
            )
        )

        let baselineParagraphs = try await extractNormalizedParagraphs(
            from: baselineItem,
            options: options
        )

        try Task.checkCancellation()

        onProgress(
            ToolProgress(
                fractionCompleted: 0.42,
                currentStepDescription: "Extracting revised contract (\(revisedItem.originalFilename))…",
                processedUnits: 1,
                totalUnits: 3,
                hardwareEngineLabel: engineLabel
            )
        )

        let revisedParagraphs = try await extractNormalizedParagraphs(
            from: revisedItem,
            options: options
        )

        guard !baselineParagraphs.isEmpty || !revisedParagraphs.isEmpty else {
            throw ToolboxExecutionError.emptyExtractionResult(
                "Both selected documents appeared empty after local text and OCR extraction."
            )
        }

        try Task.checkCancellation()

        onProgress(
            ToolProgress(
                fractionCompleted: 0.72,
                currentStepDescription: "Computing clause alignment & word-level legal redline…",
                processedUnits: 2,
                totalUnits: 3,
                hardwareEngineLabel: "Apple Silicon Myers/LCS Diff"
            )
        )

        let diffResult = computeHierarchicalRedline(
            baselineParagraphs: baselineParagraphs,
            revisedParagraphs: revisedParagraphs
        )

        onProgress(
            ToolProgress(
                fractionCompleted: 0.90,
                currentStepDescription: "Packaging ECMA-376 redlined .docx locally…",
                processedUnits: 3,
                totalUnits: 3,
                hardwareEngineLabel: "Local OOXML + DEFLATE Writer"
            )
        )

        let outputURL = FileStagingService.makeOutputFileURL(
            prefix: "Contract_Redline",
            fileExtension: "docx"
        )

        let docxData = buildOOXMLPackage(
            baselineName: baselineItem.originalFilename,
            revisedName: revisedItem.originalFilename,
            paragraphs: diffResult.paragraphs,
            unchangedClauses: diffResult.unchangedClauses,
            modifiedClauses: diffResult.modifiedClauses,
            insertedWords: diffResult.insertedWords,
            deletedWords: diffResult.deletedWords,
            includeSummaryBanner: options.includeSectionHeaders,
            markupStyle: options.redlineMarkupStyle
        )

        do {
            try docxData.write(to: outputURL, options: .atomic)
        } catch {
            throw ToolboxExecutionError.outputWriteFailed(error.localizedDescription)
        }

        let plainSummary = renderPlainTextRedlinePreview(
            baselineName: baselineItem.originalFilename,
            revisedName: revisedItem.originalFilename,
            paragraphs: diffResult.paragraphs
        )

        return RedlineRunSummary(
            docxURL: outputURL,
            plainTextSummary: plainSummary,
            previewParagraphs: diffResult.paragraphs,
            unchangedClauses: diffResult.unchangedClauses,
            modifiedClauses: diffResult.modifiedClauses,
            insertedWords: diffResult.insertedWords,
            deletedWords: diffResult.deletedWords
        )
    }

    // MARK: - 1. Multi-Format Local Contract Text Extraction (.PDF, .DOCX, .DOC, .RTF, .TXT, .ODT)

    public static func extractNormalizedParagraphs(
        from item: InputFileItem,
        options: ToolExecutionOptions
    ) async throws -> [String] {
        let ext = item.stagedURL.pathExtension.lowercased()

        if ext == "pdf" || item.mediaKind == .pdf {
            var pdfOptions = options
            pdfOptions.includeSectionHeaders = false
            let extracted = try await PDFProcessingEngine.extractUnifiedTextFromPDFs(
                items: [item],
                options: pdfOptions,
                onProgress: { _ in }
            )
            return normalizePDFContractParagraphs(extracted.unifiedText)
        }

        let fileData = try Data(contentsOf: item.stagedURL)

        // Office Open XML .docx (ZIP archive containing word/document.xml)
        if ext == "docx" || isDOCXArchive(fileData) {
            if let docXML = MinimalZIPArchive.extractEntry(named: "word/document.xml", from: fileData) {
                let paragraphs = OOXMLParagraphExtractor.parse(xmlData: docXML)
                if !paragraphs.isEmpty {
                    return paragraphs
                }
            }
        }

        // OpenDocument Text .odt (ZIP archive containing content.xml)
        if ext == "odt",
           let contentXML = MinimalZIPArchive.extractEntry(named: "content.xml", from: fileData) {
            let paragraphs = ODTParagraphExtractor.parse(xmlData: contentXML)
            if !paragraphs.isEmpty {
                return paragraphs
            }
        }

        // Rich Text (.rtf) via UIFoundation NSAttributedString (must run on MainActor on iOS for thread safety)
        if ext == "rtf" || ext == "rtfd" {
            if !isOLE2CompoundBinary(fileData) {
                let rtfText: String? = await MainActor.run {
                    (try? NSAttributedString(
                        data: fileData,
                        options: [.documentType: NSAttributedString.DocumentType.rtf],
                        documentAttributes: nil
                    ))?.string
                }
                if let rtfText {
                    let cleaned = splitIntoCleanParagraphs(rtfText)
                    if !cleaned.isEmpty {
                        return cleaned
                    }
                }
            }
        }

        // Legacy binary Microsoft Word 97-2003 OLE2 .doc local text stream recovery (or RTF-disguised .doc)
        if ext == "doc" {
            if isOLE2CompoundBinary(fileData) {
                let recovered = extractLegacyBinaryDOCParagraphs(from: fileData)
                if !recovered.isEmpty {
                    return recovered
                }
            } else if fileData.starts(with: Data("{\\rtf".utf8)) {
                let rtfText: String? = await MainActor.run {
                    (try? NSAttributedString(
                        data: fileData,
                        options: [.documentType: NSAttributedString.DocumentType.rtf],
                        documentAttributes: nil
                    ))?.string
                }
                if let rtfText {
                    let cleaned = splitIntoCleanParagraphs(rtfText)
                    if !cleaned.isEmpty {
                        return cleaned
                    }
                }
            }
        }

        // Plain text fallback (UTF-8, UTF-16, Windows-1252, MacOSRoman)
        for encoding: String.Encoding in [.utf8, .utf16, .windowsCP1252, .isoLatin1] {
            if let decoded = String(data: fileData, encoding: encoding) {
                let paragraphs = splitIntoCleanParagraphs(decoded)
                if !paragraphs.isEmpty {
                    return paragraphs
                }
            }
        }

        throw ToolboxExecutionError.unreadableMediaFile(item.originalFilename)
    }

    private static func isDOCXArchive(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        return data[0] == 0x50 && data[1] == 0x4B && data[2] == 0x03 && data[3] == 0x04
    }

    private static func isOLE2CompoundBinary(_ data: Data) -> Bool {
        let oleMagic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        guard data.count >= oleMagic.count else { return false }
        return Array(data.prefix(oleMagic.count)) == oleMagic
    }

    /// Unwraps visual single-line breaks inside PDF paragraphs while preserving numbered legal clauses,
    /// section headers, bullet lists, and double-newline paragraph boundaries.
    private static func normalizePDFContractParagraphs(_ rawText: String) -> [String] {
        let rawBlocks = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")

        var paragraphs: [String] = []
        let clauseStartPattern = try? NSRegularExpression(
            pattern: #"^(\d+(\.\d+)*[\.\)]?|\([a-zA-Z0-9ivxIVX]+\)|ARTICLE\s+|SECTION\s+|Section\s+|WHEREAS\b|NOW,\s*THEREFORE|•|-|\*)\s*"#
        )

        for block in rawBlocks {
            let lines = block
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }

            guard !lines.isEmpty else { continue }
            var current = ""

            for line in lines {
                let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
                let startsNewClause = clauseStartPattern?.firstMatch(in: line, range: nsRange) != nil
                let looksLikeAllCapsHeading = line.count < 90 && line == line.uppercased() && line.rangeOfCharacter(from: .letters) != nil

                if current.isEmpty {
                    current = line
                } else if startsNewClause || looksLikeAllCapsHeading {
                    paragraphs.append(collapseInternalSpaces(current))
                    current = line
                } else if current.count >= 2,
                          current.hasSuffix("-"),
                          current.dropLast().last?.isLetter == true,
                          line.first?.isLowercase == true {
                    current.removeLast()
                    current += line
                } else {
                    current += " " + line
                }
            }

            if !current.isEmpty {
                paragraphs.append(collapseInternalSpaces(current))
            }
        }

        return paragraphs.filter { !$0.isEmpty }
    }

    private static func splitIntoCleanParagraphs(_ text: String) -> [String] {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: .newlines)
            .map { collapseInternalSpaces($0) }
            .filter { !$0.isEmpty }
    }

    private static func collapseInternalSpaces(_ s: String) -> String {
        s.split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Scans legacy binary OLE2 Word 97–2003 `.doc` streams locally for contiguous UTF-16LE and CP1252 prose blocks.
    private static func extractLegacyBinaryDOCParagraphs(from data: Data) -> [String] {
        var collected: [String] = []

        // 1. Scan UTF-16LE text runs (Word 97+ Unicode piece table storage)
        var utf16Chars: [UInt16] = []
        let bytes = [UInt8](data)
        var i = 0
        while i + 1 < bytes.count {
            let codeUnit = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
            if codeUnit == 0x000D || codeUnit == 0x000A || (codeUnit >= 0x0020 && codeUnit <= 0x007E) || (codeUnit >= 0x00A0 && codeUnit <= 0x024F) || (codeUnit >= 0x2010 && codeUnit <= 0x2026) {
                utf16Chars.append(codeUnit)
            } else {
                if utf16Chars.count >= 24 {
                    let text = String(utf16CodeUnits: utf16Chars, count: utf16Chars.count)
                    collected.append(contentsOf: splitIntoCleanParagraphs(text))
                }
                utf16Chars.removeAll(keepingCapacity: true)
            }
            i += 2
        }
        if utf16Chars.count >= 24 {
            let text = String(utf16CodeUnits: utf16Chars, count: utf16Chars.count)
            collected.append(contentsOf: splitIntoCleanParagraphs(text))
        }

        // 2. Scan 8-bit CP1252 compressed Word piece runs if UTF-16 yielded little prose
        if collected.joined().count < 80 {
            var asciiRun: [UInt8] = []
            for b in bytes {
                if b == 0x0D || b == 0x0A || b == 0x09 || (b >= 0x20 && b <= 0x7E) {
                    asciiRun.append(b)
                } else {
                    if asciiRun.count >= 32,
                       let str = String(bytes: asciiRun, encoding: .windowsCP1252) {
                        let filtered = splitIntoCleanParagraphs(str).filter { line in
                            !line.contains("Microsoft Word") && !line.contains("Normal.dot") && !line.contains("Root Entry")
                        }
                        collected.append(contentsOf: filtered)
                    }
                    asciiRun.removeAll(keepingCapacity: true)
                }
            }
        }

        return collected
    }

    // MARK: - 2. Two-Tier Hierarchical Legal Diff (Clause Pairing + Word-Level LCS/Myers)

    private struct ComputedRedline {
        let paragraphs: [RedlineParagraphPreview]
        let unchangedClauses: Int
        let modifiedClauses: Int
        let insertedWords: Int
        let deletedWords: Int
    }

    private static func computeHierarchicalRedline(
        baselineParagraphs: [String],
        revisedParagraphs: [String]
    ) -> ComputedRedline {
        // Align exact matching paragraphs first using hashed LCS anchors
        let anchors = lcsAnchors(lhs: baselineParagraphs, rhs: revisedParagraphs)

        var outputParagraphs: [RedlineParagraphPreview] = []
        var unchangedCount = 0
        var modifiedCount = 0
        var insertedWordsCount = 0
        var deletedWordsCount = 0
        var nextID = 1

        var baseIdx = 0
        var revIdx = 0

        let allAnchors = anchors + [(baselineParagraphs.count, revisedParagraphs.count)]

        for (anchorBase, anchorRev) in allAnchors {
            let removedBlock = Array(baselineParagraphs[baseIdx..<anchorBase])
            let addedBlock = Array(revisedParagraphs[revIdx..<anchorRev])

            if !removedBlock.isEmpty || !addedBlock.isEmpty {
                let paired = pairAndDiffClauseBlock(
                    removed: removedBlock,
                    added: addedBlock,
                    startingID: &nextID,
                    modifiedClauses: &modifiedCount,
                    insertedWords: &insertedWordsCount,
                    deletedWords: &deletedWordsCount
                )
                outputParagraphs.append(contentsOf: paired)
            }

            if anchorBase < baselineParagraphs.count && anchorRev < revisedParagraphs.count {
                outputParagraphs.append(
                    RedlineParagraphPreview(
                        id: nextID,
                        spans: [.init(kind: .equal, text: revisedParagraphs[anchorRev])],
                        hasChanges: false
                    )
                )
                nextID += 1
                unchangedCount += 1
            }

            baseIdx = anchorBase + 1
            revIdx = anchorRev + 1
        }

        return ComputedRedline(
            paragraphs: outputParagraphs,
            unchangedClauses: unchangedCount,
            modifiedClauses: modifiedCount,
            insertedWords: insertedWordsCount,
            deletedWords: deletedWordsCount
        )
    }

    /// Pairs modified clauses within a changed region using Jaccard word similarity,
    /// running fine-grained word-and-punctuation diff on matched clause pairs.
    private static func pairAndDiffClauseBlock(
        removed: [String],
        added: [String],
        startingID: inout Int,
        modifiedClauses: inout Int,
        insertedWords: inout Int,
        deletedWords: inout Int
    ) -> [RedlineParagraphPreview] {
        var results: [RedlineParagraphPreview] = []
        var rCursor = 0
        var aCursor = 0

        while rCursor < removed.count && aCursor < added.count {
            let remText = removed[rCursor]
            let addText = added[aCursor]
            let sim = jaccardWordSimilarity(remText, addText)

            if sim >= 0.22 {
                // Modified version of the same clause -> inline word-level diff!
                let spans = diffWordsInline(oldClause: remText, newClause: addText)
                for span in spans {
                    let wc = countWords(in: span.text)
                    if span.kind == .inserted { insertedWords += wc }
                    if span.kind == .deleted { deletedWords += wc }
                }
                results.append(RedlineParagraphPreview(id: startingID, spans: spans, hasChanges: true))
                startingID += 1
                modifiedClauses += 1
                rCursor += 1
                aCursor += 1
            } else if rCursor + 1 < removed.count && jaccardWordSimilarity(removed[rCursor + 1], addText) >= 0.30 {
                // `removed[rCursor]` was deleted outright before a matching clause
                deletedWords += countWords(in: remText)
                results.append(
                    RedlineParagraphPreview(
                        id: startingID,
                        spans: [.init(kind: .deleted, text: remText)],
                        hasChanges: true
                    )
                )
                startingID += 1
                modifiedClauses += 1
                rCursor += 1
            } else if aCursor + 1 < added.count && jaccardWordSimilarity(remText, added[aCursor + 1]) >= 0.30 {
                // `added[aCursor]` was inserted outright before a matching clause
                insertedWords += countWords(in: addText)
                results.append(
                    RedlineParagraphPreview(
                        id: startingID,
                        spans: [.init(kind: .inserted, text: addText)],
                        hasChanges: true
                    )
                )
                startingID += 1
                modifiedClauses += 1
                aCursor += 1
            } else {
                // Replaced clause: show deleted clause followed by inserted replacement inline
                let spans = diffWordsInline(oldClause: remText, newClause: addText)
                for span in spans {
                    let wc = countWords(in: span.text)
                    if span.kind == .inserted { insertedWords += wc }
                    if span.kind == .deleted { deletedWords += wc }
                }
                results.append(RedlineParagraphPreview(id: startingID, spans: spans, hasChanges: true))
                startingID += 1
                modifiedClauses += 1
                rCursor += 1
                aCursor += 1
            }
        }

        while rCursor < removed.count {
            let remText = removed[rCursor]
            deletedWords += countWords(in: remText)
            results.append(
                RedlineParagraphPreview(
                    id: startingID,
                    spans: [.init(kind: .deleted, text: remText)],
                    hasChanges: true
                )
            )
            startingID += 1
            modifiedClauses += 1
            rCursor += 1
        }

        while aCursor < added.count {
            let addText = added[aCursor]
            insertedWords += countWords(in: addText)
            results.append(
                RedlineParagraphPreview(
                    id: startingID,
                    spans: [.init(kind: .inserted, text: addText)],
                    hasChanges: true
                )
            )
            startingID += 1
            modifiedClauses += 1
            aCursor += 1
        }

        return results
    }

    private static func diffWordsInline(
        oldClause: String,
        newClause: String
    ) -> [RedlineParagraphPreview.Span] {
        let oldTokens = tokenizePreservingWhitespace(oldClause)
        let newTokens = tokenizePreservingWhitespace(newClause)

        // Guard extreme megaparagraphs (> 2,500 tokens) to keep quadratic DP sub-millisecond
        if oldTokens.count * newTokens.count > 4_000_000 {
            return [
                .init(kind: .deleted, text: oldClause + " "),
                .init(kind: .inserted, text: newClause)
            ]
        }

        let matches = lcsAnchors(lhs: oldTokens, rhs: newTokens)
        var rawSpans: [RedlineParagraphPreview.Span] = []

        var oIdx = 0
        var nIdx = 0
        for (anchorO, anchorN) in matches + [(oldTokens.count, newTokens.count)] {
            if oIdx < anchorO {
                let delStr = oldTokens[oIdx..<anchorO].joined()
                if !delStr.isEmpty {
                    rawSpans.append(.init(kind: .deleted, text: delStr))
                }
            }
            if nIdx < anchorN {
                let insStr = newTokens[nIdx..<anchorN].joined()
                if !insStr.isEmpty {
                    rawSpans.append(.init(kind: .inserted, text: insStr))
                }
            }
            if anchorO < oldTokens.count {
                rawSpans.append(.init(kind: .equal, text: oldTokens[anchorO]))
            }
            oIdx = anchorO + 1
            nIdx = anchorN + 1
        }

        // Coalesce adjacent spans of identical kind
        var merged: [RedlineParagraphPreview.Span] = []
        for span in rawSpans where !span.text.isEmpty {
            if let last = merged.last, last.kind == span.kind {
                merged[merged.count - 1] = .init(kind: last.kind, text: last.text + span.text)
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    /// Tokenizes a clause into words with trailing spaces attached so inline redlines maintain natural spacing.
    private static func tokenizePreservingWhitespace(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inWhitespace = false

        for ch in text {
            if ch.isWhitespace {
                current.append(ch)
                inWhitespace = true
            } else {
                if inWhitespace {
                    tokens.append(current)
                    current = String(ch)
                    inWhitespace = false
                } else {
                    current.append(ch)
                }
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func jaccardWordSimilarity(_ a: String, _ b: String) -> Double {
        let setA = Set(a.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }))
        let setB = Set(b.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }))
        guard !setA.isEmpty || !setB.isEmpty else { return 1.0 }
        let intersection = setA.intersection(setB).count
        let union = setA.union(setB).count
        return union > 0 ? Double(intersection) / Double(union) : 0.0
    }

    private static func countWords(in text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    /// Computes Longest Common Subsequence index pairs `(lhsIndex, rhsIndex)`.
    /// Uses a flat contiguous `[Int32]` DP table and automatically switches to an `O(N)` unique-anchor matcher
    /// on very large documents (`midM * midN > 2_500_000`) to protect iOS memory budgets.
    private static func lcsAnchors<T: Hashable>(lhs: [T], rhs: [T]) -> [(Int, Int)] {
        let m = lhs.count
        let n = rhs.count
        guard m > 0, n > 0 else { return [] }

        // Trim identical prefix & suffix in O(N) before running DP on the interior
        var prefixLen = 0
        while prefixLen < m && prefixLen < n && lhs[prefixLen] == rhs[prefixLen] {
            prefixLen += 1
        }

        var suffixLen = 0
        while (prefixLen + suffixLen) < m &&
              (prefixLen + suffixLen) < n &&
              lhs[m - 1 - suffixLen] == rhs[n - 1 - suffixLen] {
            suffixLen += 1
        }

        var result: [(Int, Int)] = (0..<prefixLen).map { ($0, $0) }

        let midM = m - prefixLen - suffixLen
        let midN = n - prefixLen - suffixLen

        if midM > 0 && midN > 0 {
            if midM * midN <= 2_500_000 {
                let strideN = midN + 1
                var dp = [Int32](repeating: 0, count: (midM + 1) * strideN)
                for i in stride(from: midM - 1, through: 0, by: -1) {
                    let lhsVal = lhs[prefixLen + i]
                    let rowOffset = i * strideN
                    let nextRowOffset = (i + 1) * strideN
                    for j in stride(from: midN - 1, through: 0, by: -1) {
                        if lhsVal == rhs[prefixLen + j] {
                            dp[rowOffset + j] = dp[nextRowOffset + j + 1] + 1
                        } else {
                            let down = dp[nextRowOffset + j]
                            let right = dp[rowOffset + j + 1]
                            dp[rowOffset + j] = down >= right ? down : right
                        }
                    }
                }

                var i = 0
                var j = 0
                while i < midM && j < midN {
                    if lhs[prefixLen + i] == rhs[prefixLen + j] {
                        result.append((prefixLen + i, prefixLen + j))
                        i += 1
                        j += 1
                    } else if dp[(i + 1) * strideN + j] >= dp[i * strideN + j + 1] {
                        i += 1
                    } else {
                        j += 1
                    }
                }
            } else {
                // O(N) monotonic greedy hash matching for gigantic multi-hundred-page contracts
                var rhsPositions: [T: [Int]] = [:]
                for j in 0..<midN {
                    rhsPositions[rhs[prefixLen + j], default: []].append(j)
                }
                var minRhs = 0
                for i in 0..<midM {
                    let val = lhs[prefixLen + i]
                    if let candidates = rhsPositions[val],
                       let matchedJ = candidates.first(where: { $0 >= minRhs }) {
                        result.append((prefixLen + i, prefixLen + matchedJ))
                        minRhs = matchedJ + 1
                    }
                }
            }
        }

        for s in 0..<suffixLen {
            result.append((m - suffixLen + s, n - suffixLen + s))
        }
        return result
    }

    // MARK: - 3. ECMA-376 Office Open XML (.docx) Redline Package Builder

    private static func buildOOXMLPackage(
        baselineName: String,
        revisedName: String,
        paragraphs: [RedlineParagraphPreview],
        unchangedClauses: Int,
        modifiedClauses: Int,
        insertedWords: Int,
        deletedWords: Int,
        includeSummaryBanner: Bool,
        markupStyle: RedlineMarkupStyle
    ) -> Data {
        let nsPkg = "schemas.openxmlformats.org"

        let contentTypesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://\(nsPkg)/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
          <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
        </Types>
        """

        let rootRelsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://\(nsPkg)/package/2006/relationships">
          <Relationship Id="rId1" Type="http://\(nsPkg)/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """

        let docRelsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://\(nsPkg)/package/2006/relationships">
          <Relationship Id="rIdStyles" Type="http://\(nsPkg)/officeDocument/2006/relationships/styles" Target="styles.xml"/>
        </Relationships>
        """

        let stylesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://\(nsPkg)/wordprocessingml/2006/main">
          <w:docDefaults>
            <w:rPrDefault>
              <w:rPr>
                <w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/>
                <w:sz w:val="22"/>
                <w:szCs w:val="22"/>
              </w:rPr>
            </w:rPrDefault>
            <w:pPrDefault>
              <w:pPr>
                <w:spacing w:after="140" w:line="276" w:lineRule="auto"/>
              </w:pPr>
            </w:pPrDefault>
          </w:docDefaults>
        </w:styles>
        """

        let isoTimestamp = ISO8601DateFormatter().string(from: Date())
        var revisionID = 1

        var bodyXML = ""
        bodyXML.reserveCapacity(paragraphs.count * 256)

        if includeSummaryBanner {
            bodyXML += """
            <w:p>
              <w:pPr><w:spacing w:after="80"/></w:pPr>
              <w:r><w:rPr><w:b/><w:sz w:val="30"/><w:color w:val="1E293B"/></w:rPr><w:t>CONTRACT REDLINE COMPARISON</w:t></w:r>
            </w:p>
            <w:p>
              <w:pPr><w:spacing w:after="40"/></w:pPr>
              <w:r><w:rPr><w:b/><w:sz w:val="20"/><w:color w:val="475569"/></w:rPr><w:t xml:space="preserve">Baseline (Original): </w:t></w:r>
              <w:r><w:rPr><w:sz w:val="20"/><w:color w:val="0F172A"/></w:rPr><w:t>\(escapeXML(baselineName))</w:t></w:r>
            </w:p>
            <w:p>
              <w:pPr><w:spacing w:after="60"/></w:pPr>
              <w:r><w:rPr><w:b/><w:sz w:val="20"/><w:color w:val="475569"/></w:rPr><w:t xml:space="preserve">Revised (Compared): </w:t></w:r>
              <w:r><w:rPr><w:sz w:val="20"/><w:color w:val="0F172A"/></w:rPr><w:t>\(escapeXML(revisedName))</w:t></w:r>
            </w:p>
            <w:p>
              <w:pPr>
                <w:pBdr><w:bottom w:val="single" w:sz="8" w:space="6" w:color="CBD5E1"/></w:pBdr>
                <w:spacing w:after="200"/>
              </w:pPr>
              <w:r><w:rPr><w:sz w:val="19"/><w:color w:val="475569"/></w:rPr><w:t xml:space="preserve">Summary: \(modifiedClauses) modified clause(s), \(unchangedClauses) unchanged  |  </w:t></w:r>
              <w:r><w:rPr><w:b/><w:u w:val="single"/><w:sz w:val="19"/><w:color w:val="1864AB"/></w:rPr><w:t xml:space="preserve">+\(insertedWords) inserted words</w:t></w:r>
              <w:r><w:rPr><w:sz w:val="19"/><w:color w:val="475569"/></w:rPr><w:t xml:space="preserve">  |  </w:t></w:r>
              <w:r><w:rPr><w:strike/><w:sz w:val="19"/><w:color w:val="C92A2A"/></w:rPr><w:t>-\(deletedWords) deleted words</w:t></w:r>
            </w:p>
            """
        }

        for para in paragraphs {
            if para.hasChanges {
                // Left change-bar border in margin (classic legal blackline margin bar!)
                bodyXML += "<w:p><w:pPr><w:pBdr><w:left w:val=\"single\" w:sz=\"12\" w:space=\"8\" w:color=\"1864AB\"/></w:pBdr></w:pPr>"
            } else {
                bodyXML += "<w:p>"
            }

            for span in para.spans {
                let escaped = escapeXML(span.text)
                switch (span.kind, markupStyle) {
                case (.equal, _):
                    bodyXML += "<w:r><w:t xml:space=\"preserve\">\(escaped)</w:t></w:r>"

                case (.deleted, .legalBlackline):
                    bodyXML += "<w:r><w:rPr><w:strike/><w:color w:val=\"C92A2A\"/></w:rPr><w:t xml:space=\"preserve\">\(escaped)</w:t></w:r>"

                case (.inserted, .legalBlackline):
                    bodyXML += "<w:r><w:rPr><w:b/><w:u w:val=\"single\"/><w:color w:val=\"1864AB\"/></w:rPr><w:t xml:space=\"preserve\">\(escaped)</w:t></w:r>"

                case (.deleted, .wordTrackChanges):
                    bodyXML += "<w:del w:id=\"\(revisionID)\" w:author=\"Nigel&#39;s Toolbox\" w:date=\"\(isoTimestamp)\"><w:r><w:rPr><w:strike/><w:color w:val=\"C92A2A\"/></w:rPr><w:delText xml:space=\"preserve\">\(escaped)</w:delText></w:r></w:del>"
                    revisionID += 1

                case (.inserted, .wordTrackChanges):
                    bodyXML += "<w:ins w:id=\"\(revisionID)\" w:author=\"Nigel&#39;s Toolbox\" w:date=\"\(isoTimestamp)\"><w:r><w:rPr><w:u w:val=\"single\"/><w:color w:val=\"1864AB\"/></w:rPr><w:t xml:space=\"preserve\">\(escaped)</w:t></w:r></w:ins>"
                    revisionID += 1
                }
            }

            bodyXML += "</w:p>\n"
        }

        let documentXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://\(nsPkg)/wordprocessingml/2006/main">
          <w:body>
            \(bodyXML)
            <w:sectPr>
              <w:pgSz w:w="12240" w:h="15840"/>
              <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/>
            </w:sectPr>
          </w:body>
        </w:document>
        """

        return MinimalZIPArchive.createArchive(entries: [
            .init(path: "[Content_Types].xml", data: Data(contentTypesXML.utf8)),
            .init(path: "_rels/.rels", data: Data(rootRelsXML.utf8)),
            .init(path: "word/_rels/document.xml.rels", data: Data(docRelsXML.utf8)),
            .init(path: "word/styles.xml", data: Data(stylesXML.utf8)),
            .init(path: "word/document.xml", data: Data(documentXML.utf8))
        ])
    }

    private static func renderPlainTextRedlinePreview(
        baselineName: String,
        revisedName: String,
        paragraphs: [RedlineParagraphPreview]
    ) -> String {
        var lines: [String] = [
            "BASELINE: \(baselineName)",
            "REVISED:  \(revisedName)",
            "LEGEND:   [-deleted-]  {+inserted+}",
            "----------------------------------------"
        ]
        for p in paragraphs {
            var line = ""
            for span in p.spans {
                switch span.kind {
                case .equal:    line += span.text
                case .deleted:  line += "[-\(span.text)-]"
                case .inserted: line += "{+\(span.text)+}"
                }
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n\n")
    }

    private static func escapeXML(_ raw: String) -> String {
        // Strip XML 1.0 illegal control characters (< 0x20 except \t, \n, \r) so Word never rejects the XML stream
        let sanitizedScalars = raw.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v == 0x09 || v == 0x0A || v == 0x0D || (v >= 0x20 && v <= 0xD7FF) || (v >= 0xE000 && v <= 0xFFFD) || v >= 0x10000
        }
        let clean = String(String.UnicodeScalarView(sanitizedScalars))
        return clean
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Native Foundation XMLParsers for .DOCX and .ODT

private final class OOXMLParagraphExtractor: NSObject, XMLParserDelegate {
    private var paragraphs: [String] = []
    private var currentParagraph = ""
    private var insideTextTag = false
    private var deletedDepth = 0

    static func parse(xmlData: Data) -> [String] {
        let extractor = OOXMLParagraphExtractor()
        let parser = XMLParser(data: xmlData)
        parser.shouldProcessNamespaces = false
        parser.delegate = extractor
        _ = parser.parse()
        return extractor.paragraphs
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch local {
        case "del":
            deletedDepth += 1
        case "p":
            currentParagraph = ""
        case "t":
            if deletedDepth == 0 {
                insideTextTag = true
            }
        case "tab":
            if deletedDepth == 0 {
                currentParagraph += " "
            }
        case "br", "cr":
            if deletedDepth == 0 {
                currentParagraph += " "
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if insideTextTag && deletedDepth == 0 {
            currentParagraph += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch local {
        case "del":
            deletedDepth = max(0, deletedDepth - 1)
        case "t":
            insideTextTag = false
        case "p":
            let trimmed = currentParagraph
                .split(whereSeparator: { $0 == " " || $0 == "\t" })
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                paragraphs.append(trimmed)
            }
            currentParagraph = ""
        default:
            break
        }
    }
}

private final class ODTParagraphExtractor: NSObject, XMLParserDelegate {
    private var paragraphs: [String] = []
    private var currentParagraph = ""
    private var paragraphDepth = 0

    static func parse(xmlData: Data) -> [String] {
        let extractor = ODTParagraphExtractor()
        let parser = XMLParser(data: xmlData)
        parser.shouldProcessNamespaces = false
        parser.delegate = extractor
        _ = parser.parse()
        return extractor.paragraphs
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "p" || local == "h" {
            if paragraphDepth == 0 {
                currentParagraph = ""
            }
            paragraphDepth += 1
        } else if local == "s" && paragraphDepth > 0 {
            currentParagraph += " "
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if paragraphDepth > 0 {
            currentParagraph += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "p" || local == "h" {
            paragraphDepth = max(0, paragraphDepth - 1)
            if paragraphDepth == 0 {
                let trimmed = currentParagraph
                    .split(whereSeparator: { $0.isWhitespace })
                    .joined(separator: " ")
                if !trimmed.isEmpty {
                    paragraphs.append(trimmed)
                }
                currentParagraph = ""
            }
        }
    }
}
