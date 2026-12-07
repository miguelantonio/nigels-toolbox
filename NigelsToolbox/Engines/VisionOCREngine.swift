import Foundation
import Vision
import ImageIO
import CoreGraphics

/// Single recognized line/phrase with normalized Vision coordinates (origin at bottom-left, 0...1).
public struct RecognizedTextBlock: Sendable, Hashable {
    public let text: String
    public let normalizedBoundingBox: CGRect
    public let confidence: Float
}

/// Complete OCR output for one image or rasterized page.
public struct ImageOCRResult: Sendable {
    public let index: Int
    public let filename: String
    public let blocks: [RecognizedTextBlock]
    public let assembledText: String
    public let pixelWidth: Int
    public let pixelHeight: Int
}

/// Apple Neural Engine Vision OCR pipeline with ImageIO hardware downsampling,
/// EXIF orientation normalization, `autoreleasepool` memory pressure discipline,
/// and natural multi-line reading-order layout reconstruction.
public enum VisionOCREngine {

    /// Processes multiple images with bounded Apple Silicon concurrency while strictly preserving input order.
    public static func recognizeImages(
        items: [InputFileItem],
        speed: OCRRecognitionSpeed,
        usesLanguageCorrection: Bool,
        onProgress: @escaping @Sendable (_ completedCount: Int, _ totalCount: Int, _ latestFilename: String) -> Void
    ) async throws -> [ImageOCRResult] {
        guard !items.isEmpty else { return [] }

        let concurrencyLimit = HardwareExecutionMonitor.optimalVisionConcurrency
        let maxDimension = HardwareExecutionMonitor.optimalOCRMaxPixelDimension
        let total = items.count

        var orderedResults = Array<ImageOCRResult?>(repeating: nil, count: total)
        var completed = 0

        try await withThrowingTaskGroup(of: ImageOCRResult.self) { group in
            var nextIndex = 0

            // Seed initial worker lanes
            while nextIndex < min(concurrencyLimit, total) {
                let currentIndex = nextIndex
                let item = items[currentIndex]
                nextIndex += 1

                group.addTask(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try recognizeSingleImageItem(
                        item: item,
                        index: currentIndex,
                        maxPixelDimension: maxDimension,
                        speed: speed,
                        usesLanguageCorrection: usesLanguageCorrection
                    )
                }
            }

            // Sliding window: launch next image as soon as a Neural Engine lane finishes
            for try await result in group {
                try Task.checkCancellation()
                orderedResults[result.index] = result
                completed += 1
                onProgress(completed, total, result.filename)

                if nextIndex < total {
                    let currentIndex = nextIndex
                    let item = items[currentIndex]
                    nextIndex += 1

                    group.addTask(priority: .userInitiated) {
                        try Task.checkCancellation()
                        return try recognizeSingleImageItem(
                            item: item,
                            index: currentIndex,
                            maxPixelDimension: maxDimension,
                            speed: speed,
                            usesLanguageCorrection: usesLanguageCorrection
                        )
                    }
                }
            }
        }

        return orderedResults.compactMap { $0 }
    }

    /// Hardware-accelerated ImageIO decode & EXIF-oriented downsample without inflating full 48MP uncompressed bitmaps.
    public static func loadDownsampledCGImage(from url: URL, maxPixelDimension: Int) -> CGImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension
        ]

        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }

    /// Synchronous OCR execution wrapped in `autoreleasepool` for deterministic CoreGraphics/Vision buffer reclamation.
    public static func performOCROnCGImage(
        _ cgImage: CGImage,
        speed: OCRRecognitionSpeed,
        usesLanguageCorrection: Bool
    ) throws -> (blocks: [RecognizedTextBlock], assembledText: String) {
        var extractedBlocks: [RecognizedTextBlock] = []
        var performError: Error?

        autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = (speed == .accurate) ? .accurate : .fast
            request.usesLanguageCorrection = usesLanguageCorrection
            request.automaticallyDetectsLanguage = true

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            do {
                try handler.perform([request])
                let observations = request.results ?? []
                extractedBlocks.reserveCapacity(observations.count)

                for observation in observations {
                    guard let candidate = observation.topCandidates(1).first else { continue }
                    let cleaned = candidate.string.trimmingCharacters(in: .newlines)
                    guard !cleaned.isEmpty else { continue }
                    extractedBlocks.append(
                        RecognizedTextBlock(
                            text: cleaned,
                            normalizedBoundingBox: observation.boundingBox,
                            confidence: candidate.confidence
                        )
                    )
                }
            } catch {
                performError = error
            }
        }

        if let performError {
            throw performError
        }

        let sortedBlocks = sortBlocksInReadingOrder(extractedBlocks)
        let assembled = assembleReadableParagraphs(from: sortedBlocks)
        return (sortedBlocks, assembled)
    }

    // MARK: - Private Helpers

    private static func recognizeSingleImageItem(
        item: InputFileItem,
        index: Int,
        maxPixelDimension: Int,
        speed: OCRRecognitionSpeed,
        usesLanguageCorrection: Bool
    ) throws -> ImageOCRResult {
        guard let cgImage = loadDownsampledCGImage(from: item.stagedURL, maxPixelDimension: maxPixelDimension) else {
            throw ToolboxExecutionError.unreadableMediaFile(item.originalFilename)
        }

        let width = cgImage.width
        let height = cgImage.height
        let ocr = try performOCROnCGImage(
            cgImage,
            speed: speed,
            usesLanguageCorrection: usesLanguageCorrection
        )

        return ImageOCRResult(
            index: index,
            filename: item.originalFilename,
            blocks: ocr.blocks,
            assembledText: ocr.assembledText,
            pixelWidth: width,
            pixelHeight: height
        )
    }

    /// Groups blocks that share vertical overlap into horizontal visual lines (left-to-right),
    /// ordered from top of page (`maxY` near 1.0) to bottom of page (`minY` near 0.0).
    private static func sortBlocksInReadingOrder(_ blocks: [RecognizedTextBlock]) -> [RecognizedTextBlock] {
        guard blocks.count > 1 else { return blocks }

        // Initial sort top-to-bottom by vertical midpoint
        let prelim = blocks.sorted { lhs, rhs in
            let lMidY = lhs.normalizedBoundingBox.midY
            let rMidY = rhs.normalizedBoundingBox.midY
            if abs(lMidY - rMidY) > 0.008 {
                return lMidY > rMidY
            }
            return lhs.normalizedBoundingBox.minX < rhs.normalizedBoundingBox.minX
        }

        var visualLines: [[RecognizedTextBlock]] = []
        for block in prelim {
            let bBox = block.normalizedBoundingBox
            if let lastLineIndex = visualLines.indices.last {
                let anchorBox = visualLines[lastLineIndex][0].normalizedBoundingBox
                let tolerance = max(min(anchorBox.height, bBox.height) * 0.55, 0.008)
                if abs(anchorBox.midY - bBox.midY) <= tolerance {
                    visualLines[lastLineIndex].append(block)
                    continue
                }
            }
            visualLines.append([block])
        }

        var flattened: [RecognizedTextBlock] = []
        flattened.reserveCapacity(blocks.count)
        for line in visualLines {
            let leftToRight = line.sorted { $0.normalizedBoundingBox.minX < $1.normalizedBoundingBox.minX }
            flattened.append(contentsOf: leftToRight)
        }
        return flattened
    }

    /// Reconstructs clean lines and paragraph breaks based on vertical line spacing.
    private static func assembleReadableParagraphs(from sortedBlocks: [RecognizedTextBlock]) -> String {
        guard !sortedBlocks.isEmpty else { return "" }

        // Group into lines again after sorting
        var lines: [(text: String, minY: CGFloat, maxY: CGFloat, height: CGFloat)] = []
        for block in sortedBlocks {
            let box = block.normalizedBoundingBox
            if let idx = lines.indices.last {
                let prev = lines[idx]
                let prevMidY = (prev.minY + prev.maxY) * 0.5
                let tolerance = max(min(prev.height, box.height) * 0.55, 0.008)
                if abs(prevMidY - box.midY) <= tolerance {
                    lines[idx].text += " " + block.text
                    lines[idx].minY = min(prev.minY, box.minY)
                    lines[idx].maxY = max(prev.maxY, box.maxY)
                    lines[idx].height = lines[idx].maxY - lines[idx].minY
                    continue
                }
            }
            lines.append((block.text, box.minY, box.maxY, box.height))
        }

        let heights = lines.map(\.height).sorted()
        let medianHeight = heights[heights.count / 2]

        var output = ""
        for (idx, line) in lines.enumerated() {
            if idx > 0 {
                let prev = lines[idx - 1]
                let verticalGap = prev.minY - line.maxY
                if verticalGap > max(medianHeight * 0.85, 0.018) {
                    output += "\n\n"
                } else {
                    output += "\n"
                }
            }
            output += line.text
        }
        return output
    }
}
