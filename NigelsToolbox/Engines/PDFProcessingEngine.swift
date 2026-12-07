import Foundation
import UIKit
import PDFKit
import CoreGraphics
import CoreText

/// High-efficiency CoreGraphics / PDFKit / CoreText document engine.
/// 1. Renders unified Searchable Scan PDFs (compressed image page + invisible 1:1 aligned CoreText OCR selection layer)
///    or Clean Reflowed Typography PDFs directly to disk via streaming `UIGraphicsPDFRenderer.writePDF(to:)`.
/// 2. Extracts unified `.txt` from multiple PDFs using a fast hybrid pipeline (digital vector text fast-path + Neural Engine OCR on scanned pages).
public enum PDFProcessingEngine {

    // MARK: - 1. Images -> Unified Searchable / Text PDF

    public struct UnifiedPDFBuildResult: Sendable {
        public let outputURL: URL
        public let combinedPlainText: String
        public let pageCount: Int
        public let wordCount: Int
    }

    public static func buildUnifiedTextPDF(
        from items: [InputFileItem],
        options: ToolExecutionOptions,
        onProgress: @escaping @Sendable (ToolProgress) -> Void
    ) async throws -> UnifiedPDFBuildResult {
        guard !items.isEmpty else {
            throw ToolboxExecutionError.noInputFiles
        }

        let totalImages = items.count
        let engineBadge = "Vision ANE + CoreGraphics PDF"

        onProgress(
            ToolProgress(
                fractionCompleted: 0.03,
                currentStepDescription: "Running Neural Engine OCR across \(totalImages) image(s)…",
                processedUnits: 0,
                totalUnits: totalImages,
                hardwareEngineLabel: engineBadge
            )
        )

        // Phase 1: Parallel bounded Vision OCR across all images
        let ocrResults = try await VisionOCREngine.recognizeImages(
            items: items,
            speed: options.ocrSpeed,
            usesLanguageCorrection: options.usesLanguageCorrection
        ) { completed, total, latestName in
            let fraction = 0.05 + (0.65 * Double(completed) / Double(max(total, 1)))
            onProgress(
                ToolProgress(
                    fractionCompleted: fraction,
                    currentStepDescription: "Recognized text in \(latestName) (\(completed)/\(total))",
                    processedUnits: completed,
                    totalUnits: total,
                    hardwareEngineLabel: engineBadge
                )
            )
        }

        try Task.checkCancellation()

        // Assemble unified plain text for preview, word count, and Clean Typography mode
        let combinedSections: [String] = ocrResults.map { res in
            let body = res.assembledText.trimmingCharacters(in: .whitespacesAndNewlines)
            if options.includeSectionHeaders && ocrResults.count > 1 {
                return "=== \(res.filename) ===\n\(body.isEmpty ? "[No text detected]" : body)"
            }
            return body
        }
        let combinedText = combinedSections
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        let outputURL = FileStagingService.makeOutputFileURL(
            prefix: options.pdfStyle == .searchableImageScan ? "Unified_Searchable_Scan" : "Unified_Text_PDF",
            fileExtension: "pdf"
        )

        let pageCount: Int
        switch options.pdfStyle {
        case .searchableImageScan:
            pageCount = try writeSearchableImagePDF(
                items: items,
                ocrResults: ocrResults,
                jpegQuality: options.pdfImageQuality.jpegQuality,
                outputURL: outputURL,
                onRenderPage: { pageIdx in
                    let fraction = 0.72 + (0.28 * Double(pageIdx) / Double(max(totalImages, 1)))
                    onProgress(
                        ToolProgress(
                            fractionCompleted: fraction,
                            currentStepDescription: "Embedding OCR text layer on page \(pageIdx)/\(totalImages)…",
                            processedUnits: pageIdx,
                            totalUnits: totalImages,
                            hardwareEngineLabel: "CoreGraphics + CoreText Layer"
                        )
                    )
                }
            )

        case .cleanReflowedText:
            let textToTypeset = combinedText.isEmpty
                ? "[No recognizable text was found in the selected images.]"
                : combinedText

            onProgress(
                ToolProgress(
                    fractionCompleted: 0.85,
                    currentStepDescription: "Typesetting unified text PDF…",
                    processedUnits: totalImages,
                    totalUnits: totalImages,
                    hardwareEngineLabel: "TextKit CoreText Paginator"
                )
            )
            pageCount = try writeCleanTypographyPDF(
                text: textToTypeset,
                documentTitle: "Nigel's Toolbox — Unified OCR Document",
                outputURL: outputURL
            )
        }

        let words = combinedText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        return UnifiedPDFBuildResult(
            outputURL: outputURL,
            combinedPlainText: combinedText,
            pageCount: pageCount,
            wordCount: words
        )
    }

    /// Streams each image page to disk with hardware JPEG compression and overlays an invisible,
    /// accurately scaled CoreText glyph layer so every recognized word is selectable and searchable in any PDF viewer.
    private static func writeSearchableImagePDF(
        items: [InputFileItem],
        ocrResults: [ImageOCRResult],
        jpegQuality: CGFloat,
        outputURL: URL,
        onRenderPage: (Int) -> Void
    ) throws -> Int {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextCreator as String: "Nigel's Toolbox for iOS",
            kCGPDFContextTitle as String: "Unified Searchable Document"
        ]

        let defaultBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: defaultBounds, format: format)

        var renderedPages = 0
        var renderFailure: Error?

        try renderer.writePDF(to: outputURL) { pdfContext in
            for (idx, item) in items.enumerated() {
                if renderFailure != nil { break }

                autoreleasepool {
                    guard let cgImage = VisionOCREngine.loadDownsampledCGImage(
                        from: item.stagedURL,
                        maxPixelDimension: 2600
                    ) else {
                        renderFailure = ToolboxExecutionError.unreadableMediaFile(item.originalFilename)
                        return
                    }

                    let imgW = CGFloat(max(cgImage.width, 1))
                    let imgH = CGFloat(max(cgImage.height, 1))
                    let pageWidth: CGFloat = 612.0
                    let pageHeight: CGFloat = max(180.0, (pageWidth * imgH) / imgW)
                    let pageRect = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)

                    pdfContext.beginPage(withBounds: pageRect, pageInfo: [:])

                    // Compress bitmap via hardware JPEG encoder so multi-page PDFs stay compact
                    let baseUIImage = UIImage(cgImage: cgImage)
                    if let compressedData = baseUIImage.jpegData(compressionQuality: jpegQuality),
                       let compactImage = UIImage(data: compressedData) {
                        compactImage.draw(in: pageRect)
                    } else {
                        baseUIImage.draw(in: pageRect)
                    }

                    // Overlay invisible selectable CoreText layer in standard bottom-left PDF coordinates
                    let blocks = (idx < ocrResults.count) ? ocrResults[idx].blocks : []
                    if !blocks.isEmpty {
                        drawInvisibleOCRTextLayer(
                            blocks: blocks,
                            in: pdfContext.cgContext,
                            pageRect: pageRect
                        )
                    }

                    renderedPages += 1
                    onRenderPage(renderedPages)
                }
            }
        }

        if let renderFailure {
            throw renderFailure
        }
        return renderedPages
    }

    private static func drawInvisibleOCRTextLayer(
        blocks: [RecognizedTextBlock],
        in cgContext: CGContext,
        pageRect: CGRect
    ) {
        cgContext.saveGState()
        defer { cgContext.restoreGState() }

        // Flip UIKit top-left CTM back to native PDF bottom-left CTM (matching Vision normalized coordinates!)
        cgContext.translateBy(x: 0, y: pageRect.height)
        cgContext.scaleBy(x: 1.0, y: -1.0)
        cgContext.setTextDrawingMode(.invisible)

        for block in blocks where !block.text.isEmpty {
            let box = block.normalizedBoundingBox
            let targetX = box.minX * pageRect.width
            let targetY = box.minY * pageRect.height
            let targetW = max(box.width * pageRect.width, 2.0)
            let targetH = max(box.height * pageRect.height, 4.0)

            let fontSize = max(targetH * 0.86, 4.0)
            let ctFont = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): ctFont
            ]
            let attrString = NSAttributedString(string: block.text, attributes: attributes)
            let ctLine = CTLineCreateWithAttributedString(attrString)

            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let naturalWidth = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil))
            let horizontalScale = (naturalWidth > 0.5) ? (targetW / naturalWidth) : 1.0

            cgContext.textMatrix = CGAffineTransform(scaleX: horizontalScale, y: 1.0)
            cgContext.textPosition = CGPoint(x: targetX, y: targetY + descent * 0.5)
            CTLineDraw(ctLine, cgContext)
        }
    }

    /// Paginates clean reflowed OCR text across standard US Letter pages using 100% thread-safe CoreText (`CTFramesetter`).
    private static func writeCleanTypographyPDF(
        text: String,
        documentTitle: String,
        outputURL: URL
    ) throws -> Int {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792) // 8.5 x 11 inches @ 72 DPI
        let margin: CGFloat = 54.0
        let contentRect = pageRect.insetBy(dx: margin, dy: margin)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 4.0
        paragraphStyle.paragraphSpacing = 8.0

        let bodyFont = CTFontCreateUIFontForLanguage(.system, 11.5, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, 11.5, nil)
        let bodyAttributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): bodyFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.08, alpha: 1.0),
            .paragraphStyle: paragraphStyle
        ]

        let attrString = NSAttributedString(string: text, attributes: bodyAttributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString)
        let totalLength = attrString.length

        // Pre-compute page frame ranges so we can render accurate "Page X of Y" footers
        let framePath = CGPath(rect: contentRect, transform: nil)
        var pageFrames: [CTFrame] = []
        var currentIndex = 0
        let maxSafetyPages = 2_000

        while currentIndex < totalLength && pageFrames.count < maxSafetyPages {
            let range = CFRange(location: currentIndex, length: 0)
            let frame = CTFramesetterCreateFrame(framesetter, range, framePath, nil)
            let visibleRange = CTFrameGetVisibleStringRange(frame)
            pageFrames.append(frame)
            if visibleRange.length <= 0 {
                break
            }
            currentIndex += visibleRange.length
        }

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextCreator as String: "Nigel's Toolbox for iOS",
            kCGPDFContextTitle as String: documentTitle
        ]

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)
        let footerFont = CTFontCreateWithName("Helvetica" as CFString, 9.0, nil)
        let footerAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): footerFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.42, alpha: 1.0)
        ]

        let totalPages = max(pageFrames.count, 1)
        try renderer.writePDF(to: outputURL) { context in
            if pageFrames.isEmpty {
                context.beginPage()
                return
            }
            for (index, frame) in pageFrames.enumerated() {
                context.beginPage()
                let cg = context.cgContext
                cg.saveGState()
                // Flip UIKit top-left CTM to CoreText bottom-left PDF coordinates
                cg.translateBy(x: 0, y: pageRect.height)
                cg.scaleBy(x: 1.0, y: -1.0)
                cg.textMatrix = .identity
                CTFrameDraw(frame, cg)

                let footerLine = CTLineCreateWithAttributedString(
                    NSAttributedString(string: "\(index + 1) / \(totalPages)", attributes: footerAttrs)
                )
                let footerWidth = CGFloat(CTLineGetTypographicBounds(footerLine, nil, nil, nil))
                cg.textPosition = CGPoint(x: pageRect.midX - (footerWidth * 0.5), y: 26.0)
                CTLineDraw(footerLine, cg)
                cg.restoreGState()
            }
        }

        return totalPages
    }

    // MARK: - 2. Multiple PDFs -> Unified .TXT (Digital Text + Vision OCR Hybrid)

    public struct PDFBatchTextResult: Sendable {
        public let unifiedText: String
        public let totalPagesProcessed: Int
        public let digitalPagesCount: Int
        public let ocrPagesCount: Int
    }

    public static func extractUnifiedTextFromPDFs(
        items: [InputFileItem],
        options: ToolExecutionOptions,
        onProgress: @escaping @Sendable (ToolProgress) -> Void
    ) async throws -> PDFBatchTextResult {
        guard !items.isEmpty else {
            throw ToolboxExecutionError.noInputFiles
        }

        // First count total pages across all queued PDFs for accurate progress reporting
        var documentPageCounts: [Int] = []
        documentPageCounts.reserveCapacity(items.count)
        for item in items {
            guard let doc = PDFDocument(url: item.stagedURL) else {
                throw ToolboxExecutionError.unreadableMediaFile(item.originalFilename)
            }
            documentPageCounts.append(doc.pageCount)
        }

        let grandTotalPages = max(documentPageCounts.reduce(0, +), 1)
        let rasterScale = HardwareExecutionMonitor.optimalPDFRasterScale

        var processedPages = 0
        var digitalCount = 0
        var ocrCount = 0
        var documentSections: [String] = []
        documentSections.reserveCapacity(items.count)

        for (docIndex, item) in items.enumerated() {
            try Task.checkCancellation()
            guard let document = PDFDocument(url: item.stagedURL) else {
                throw ToolboxExecutionError.unreadableMediaFile(item.originalFilename)
            }

            let pageCount = document.pageCount
            var pageStrings: [String] = []
            pageStrings.reserveCapacity(pageCount)

            for pageIndex in 0..<pageCount {
                try Task.checkCancellation()
                guard let page = document.page(at: pageIndex) else { continue }

                var extractedPageText = ""
                var usedOCR = false

                switch options.pdfExtractionMode {
                case .digitalTextOnly:
                    extractedPageText = cleanDigitalPDFText(page.string)
                    digitalCount += 1

                case .forceFullOCR:
                    extractedPageText = try ocrSinglePDFPage(
                        page,
                        scale: rasterScale,
                        speed: options.ocrSpeed,
                        usesLanguageCorrection: options.usesLanguageCorrection
                    )
                    usedOCR = true
                    ocrCount += 1

                case .smartHybrid:
                    let digitalCandidate = cleanDigitalPDFText(page.string)
                    if hasMeaningfulDigitalText(digitalCandidate) {
                        extractedPageText = digitalCandidate
                        digitalCount += 1
                    } else {
                        extractedPageText = try ocrSinglePDFPage(
                            page,
                            scale: rasterScale,
                            speed: options.ocrSpeed,
                            usesLanguageCorrection: options.usesLanguageCorrection
                        )
                        usedOCR = true
                        ocrCount += 1
                    }
                }

                processedPages += 1
                let engineLabel = usedOCR
                    ? "Vision Neural Engine OCR (\(Int(rasterScale * 72)) DPI)"
                    : "PDFKit Vector Text Fast-Path"

                onProgress(
                    ToolProgress(
                        fractionCompleted: Double(processedPages) / Double(grandTotalPages),
                        currentStepDescription: "\(item.originalFilename) — Page \(pageIndex + 1)/\(pageCount)",
                        processedUnits: processedPages,
                        totalUnits: grandTotalPages,
                        hardwareEngineLabel: engineLabel
                    )
                )

                let trimmed = extractedPageText.trimmingCharacters(in: .whitespacesAndNewlines)
                if options.includeSectionHeaders {
                    let header = "--- Page \(pageIndex + 1) ---"
                    pageStrings.append(trimmed.isEmpty ? "\(header)\n[Blank or non-text page]" : "\(header)\n\(trimmed)")
                } else if !trimmed.isEmpty {
                    pageStrings.append(trimmed)
                }
            }

            let joinedPages = pageStrings.joined(separator: "\n\n")
            if options.includeSectionHeaders && (items.count > 1 || docIndex == 0) {
                let docBanner = "========================================\nDOCUMENT: \(item.originalFilename) (\(pageCount) page\(pageCount == 1 ? "" : "s"))\n========================================"
                documentSections.append("\(docBanner)\n\n\(joinedPages)")
            } else if !joinedPages.isEmpty {
                documentSections.append(joinedPages)
            }
        }

        let unified = documentSections.joined(separator: "\n\n\n")
        return PDFBatchTextResult(
            unifiedText: unified,
            totalPagesProcessed: processedPages,
            digitalPagesCount: digitalCount,
            ocrPagesCount: ocrCount
        )
    }

    private static func cleanDigitalPDFText(_ raw: String?) -> String {
        guard let raw else { return "" }
        return raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Distinguishes genuine digital PDF text from scanned pages or broken-glyph font encodings.
    private static func hasMeaningfulDigitalText(_ candidate: String) -> Bool {
        let nonWhitespace = candidate.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        guard nonWhitespace.count >= 24 else {
            return false
        }
        let replacementCount = nonWhitespace.filter { $0.value == 0xFFFD }.count
        if Double(replacementCount) / Double(nonWhitespace.count) > 0.15 {
            return false
        }
        return true
    }

    /// Rasterizes a `PDFPage` (respecting `/Rotate` orientation and `cropBox`) into an opaque white `CGContext`
    /// inside `autoreleasepool` and executes Vision OCR.
    private static func ocrSinglePDFPage(
        _ page: PDFPage,
        scale: CGFloat,
        speed: OCRRecognitionSpeed,
        usesLanguageCorrection: Bool
    ) throws -> String {
        var cgImage: CGImage?

        autoreleasepool {
            let cropBounds = page.bounds(for: .cropBox)
            let normalizedRotation = ((page.rotation % 360) + 360) % 360
            let isRotated90or270 = (normalizedRotation == 90 || normalizedRotation == 270)
            let orientedW = isRotated90or270 ? cropBounds.height : cropBounds.width
            let orientedH = isRotated90or270 ? cropBounds.width : cropBounds.height

            let rawPixelW = max(orientedW * scale, 1.0)
            let rawPixelH = max(orientedH * scale, 1.0)

            // Cap extreme architectural blueprint page dimensions to 4096px to protect memory budget
            let maxEdge = max(rawPixelW, rawPixelH)
            let clampedScale = maxEdge > 4096.0 ? (scale * (4096.0 / maxEdge)) : scale
            let finalW = max(Int((orientedW * clampedScale).rounded(.up)), 1)
            let finalH = max(Int((orientedH * clampedScale).rounded(.up)), 1)

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(
                data: nil,
                width: finalW,
                height: finalH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) {
                ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: finalW, height: finalH))
                ctx.interpolationQuality = .high
                ctx.scaleBy(x: clampedScale, y: clampedScale)
                ctx.concatenate(page.transform(for: .cropBox))
                page.draw(with: .cropBox, to: ctx)
                cgImage = ctx.makeImage()
            }
        }

        guard let renderedImage = cgImage else {
            return ""
        }

        let ocr = try VisionOCREngine.performOCROnCGImage(
            renderedImage,
            speed: speed,
            usesLanguageCorrection: usesLanguageCorrection
        )
        return ocr.assembledText
    }
}
