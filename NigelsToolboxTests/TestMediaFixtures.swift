import Foundation
import UIKit
import PDFKit
import ImageIO
import AVFoundation
import CoreMedia
import CoreVideo
import UniformTypeIdentifiers
@testable import NigelsToolbox

/// Generates deterministic, 100% local synthetic test files (images, EXIF/GPS photos, QuickTime GPS videos,
/// multi-tone WAV audio, digital & scanned PDFs, and OOXML .docx contracts) inside an isolated temporary directory.
enum TestMediaFixtures {

    static func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NigelsToolboxUnitTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func wrapAsInputItem(
        url: URL,
        kind: InputMediaKind,
        origin: InputSourceOrigin = .files
    ) -> InputFileItem {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return InputFileItem(
            stagedURL: url,
            originalFilename: url.lastPathComponent,
            mediaKind: kind,
            sourceOrigin: origin,
            byteSize: bytes
        )
    }

    // MARK: - 1. Synthetic Text Image (.png) for Vision OCR & PDF Tests

    static func makeCrispTextImage(
        lines: [String],
        filename: String,
        in directory: URL
    ) throws -> InputFileItem {
        let size = CGSize(width: 1400, height: max(420, lines.count * 110 + 140))
        let renderer = UIGraphicsImageRenderer(size: size)

        let pngData = renderer.pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 18

            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 44, weight: .bold),
                .foregroundColor: UIColor.black,
                .paragraphStyle: paragraph
            ]

            let joined = lines.joined(separator: "\n") as NSString
            joined.draw(in: CGRect(x: 70, y: 70, width: size.width - 140, height: size.height - 140), withAttributes: attributes)
        }

        let url = directory.appendingPathComponent(filename)
        try pngData.write(to: url, options: .atomic)
        return wrapAsInputItem(url: url, kind: .image, origin: .photos)
    }

    // MARK: - 2. Photo Injected With Private GPS, EXIF, TIFF, and IPTC Metadata

    static func makeMetadataRichJPEG(
        filename: String,
        in directory: URL
    ) throws -> InputFileItem {
        let size = CGSize(width: 640, height: 480)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }

        guard let cgImage = image.cgImage else {
            throw NSError(domain: "TestMediaFixtures", code: 1)
        }

        let url = directory.appendingPathComponent(filename)
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw NSError(domain: "TestMediaFixtures", code: 2)
        }

        let gpsDict: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 37.3349,
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 122.0090,
            kCGImagePropertyGPSLongitudeRef: "W",
            kCGImagePropertyGPSAltitude: 42.5
        ]
        let exifDict: [CFString: Any] = [
            kCGImagePropertyExifDateTimeOriginal: "2026:12:05 14:22:10",
            kCGImagePropertyExifLensModel: "iPhone 16 Pro back triple camera 6.765mm f/1.78",
            kCGImagePropertyExifBodySerialNumber: "SN-PRIVATE-998877"
        ]
        let tiffDict: [CFString: Any] = [
            kCGImagePropertyTIFFMake: "Apple",
            kCGImagePropertyTIFFModel: "iPhone 16 Pro",
            kCGImagePropertyTIFFSoftware: "26.1"
        ]
        let iptcDict: [CFString: Any] = [
            kCGImagePropertyIPTCCredit: "Nigel Private Archive"
        ]

        let metadata: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.92,
            kCGImagePropertyGPSDictionary: gpsDict,
            kCGImagePropertyExifDictionary: exifDict,
            kCGImagePropertyTIFFDictionary: tiffDict,
            kCGImagePropertyIPTCDictionary: iptcDict
        ]

        CGImageDestinationAddImage(dest, cgImage, metadata as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "TestMediaFixtures", code: 3)
        }

        return wrapAsInputItem(url: url, kind: .image, origin: .photos)
    }

    // MARK: - 3. Synthetic H.264 .MOV Video Injected With QuickTime ISO6709 GPS & Device Metadata

    static func makeMetadataRichMOVVideo(
        filename: String,
        in directory: URL
    ) async throws -> InputFileItem {
        let url = directory.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        let gpsMeta = AVMutableMetadataItem()
        gpsMeta.identifier = .quickTimeMetadataLocationISO6709
        gpsMeta.dataType = kCMMetadataBaseDataType_UTF8 as String
        gpsMeta.value = "+37.3349-122.0090+042.00/" as NSString

        let makeMeta = AVMutableMetadataItem()
        makeMeta.identifier = .commonIdentifierMake
        makeMeta.value = "Apple" as NSString

        let modelMeta = AVMutableMetadataItem()
        modelMeta.identifier = .commonIdentifierModel
        modelMeta.value = "iPhone UnitTest" as NSString

        writer.metadata = [gpsMeta, makeMeta, modelMeta]

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 240
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32ARGB),
            kCVPixelBufferWidthKey as String: 320,
            kCVPixelBufferHeightKey as String: 240
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )

        writer.add(writerInput)
        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "TestMediaFixtures", code: 4)
        }
        writer.startSession(atSourceTime: .zero)

        // Write 12 frames at 12 fps (1.0 second total)
        for frameIndex in 0..<12 {
            var waitAttempts = 0
            while !writerInput.isReadyForMoreMediaData {
                if writer.status != .writing {
                    throw writer.error ?? NSError(domain: "TestMediaFixtures", code: 10)
                }
                waitAttempts += 1
                if waitAttempts > 400 {
                    throw NSError(domain: "TestMediaFixtures", code: 11)
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                320,
                240,
                kCVPixelFormatType_32ARGB,
                pixelBufferAttrs as CFDictionary,
                &pixelBuffer
            )
            if let pb = pixelBuffer {
                CVPixelBufferLockBaseAddress(pb, [])
                if let base = CVPixelBufferGetBaseAddress(pb) {
                    memset(base, Int32(40 + frameIndex * 10), CVPixelBufferGetDataSize(pb))
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
                let pts = CMTime(value: CMTimeValue(frameIndex), timescale: 12)
                adaptor.append(pb, withPresentationTime: pts)
            }
        }

        writerInput.markAsFinished()
        await writer.finishWriting()

        guard writer.status == .completed else {
            throw writer.error ?? NSError(domain: "TestMediaFixtures", code: 5)
        }

        return wrapAsInputItem(url: url, kind: .video, origin: .photos)
    }

    // MARK: - 4. Digital Vector PDF & Scanned Bitmap-Only PDF

    static func makeDigitalVectorPDF(
        pages: [String],
        filename: String,
        in directory: URL
    ) throws -> InputFileItem {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let url = directory.appendingPathComponent(filename)

        try renderer.writePDF(to: url) { context in
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 18, weight: .regular),
                .foregroundColor: UIColor.black
            ]
            for pageText in pages {
                context.beginPage()
                (pageText as NSString).draw(in: bounds.insetBy(dx: 54, dy: 54), withAttributes: attrs)
            }
        }
        return wrapAsInputItem(url: url, kind: .pdf)
    }

    static func makeScannedBitmapOnlyPDF(
        pageLines: [String],
        filename: String,
        in directory: URL
    ) throws -> InputFileItem {
        let imgItem = try makeCrispTextImage(lines: pageLines, filename: "_scan_src_\(filename).png", in: directory)
        guard let image = UIImage(contentsOfFile: imgItem.stagedURL.path) else {
            throw NSError(domain: "TestMediaFixtures", code: 6)
        }

        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let url = directory.appendingPathComponent(filename)

        try renderer.writePDF(to: url) { context in
            context.beginPage()
            // Draw bitmap image ONLY — zero embedded PDF text strings!
            let aspectRect = CGRect(x: 36, y: 72, width: 540, height: 260)
            image.draw(in: aspectRect)
        }
        return wrapAsInputItem(url: url, kind: .pdf)
    }

    // MARK: - 5. Synthetic .DOCX Contract File

    static func makeDOCXContract(
        paragraphs: [String],
        filename: String,
        in directory: URL
    ) throws -> InputFileItem {
        let nsPkg = "schemas.openxmlformats.org"
        let body = paragraphs.map { p in
            let escaped = p
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return "<w:p><w:r><w:t xml:space=\"preserve\">\(escaped)</w:t></w:r></w:p>"
        }.joined(separator: "\n")

        let docXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://\(nsPkg)/wordprocessingml/2006/main">
          <w:body>
            \(body)
          </w:body>
        </w:document>
        """

        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://\(nsPkg)/package/2006/content-types">
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        </Types>
        """

        let zipData = MinimalZIPArchive.createArchive(entries: [
            .init(path: "[Content_Types].xml", data: Data(contentTypes.utf8)),
            .init(path: "word/document.xml", data: Data(docXML.utf8))
        ])

        let url = directory.appendingPathComponent(filename)
        try zipData.write(to: url, options: .atomic)
        return wrapAsInputItem(url: url, kind: .wordDocument)
    }

    static func makeRTFContract(
        paragraphs: [String],
        filename: String,
        in directory: URL
    ) throws -> InputFileItem {
        let body = paragraphs.joined(separator: "\\par\n")
        let rtf = "{\\rtf1\\ansi\\deff0 {\\fonttbl{\\f0 Helvetica;}}\\f0\\fs24 \(body)}"
        let url = directory.appendingPathComponent(filename)
        try Data(rtf.utf8).write(to: url, options: .atomic)
        return wrapAsInputItem(url: url, kind: .wordDocument)
    }

    static func makeODTContract(
        paragraphs: [String],
        filename: String,
        in directory: URL
    ) throws -> InputFileItem {
        let body = paragraphs.map { p in
            let escaped = p
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return "<text:p>\(escaped)</text:p>"
        }.joined(separator: "\n")

        let contentXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">
          <office:body>
            <office:text>
              \(body)
            </office:text>
          </office:body>
        </office:document-content>
        """

        let zipData = MinimalZIPArchive.createArchive(entries: [
            .init(path: "mimetype", data: Data("application/vnd.oasis.opendocument.text".utf8), preferStored: true),
            .init(path: "content.xml", data: Data(contentXML.utf8))
        ])

        let url = directory.appendingPathComponent(filename)
        try zipData.write(to: url, options: .atomic)
        return wrapAsInputItem(url: url, kind: .wordDocument)
    }

    static func makeRotatedScannedPDF(
        pageLines: [String],
        rotationDegrees: Int,
        filename: String,
        in directory: URL
    ) throws -> InputFileItem {
        let basePDFItem = try makeScannedBitmapOnlyPDF(
            pageLines: pageLines,
            filename: "_unrotated_\(filename)",
            in: directory
        )
        guard let pdfDoc = PDFDocument(url: basePDFItem.stagedURL),
              let page = pdfDoc.page(at: 0) else {
            throw NSError(domain: "TestMediaFixtures", code: 8)
        }
        page.rotation = rotationDegrees
        let rotatedURL = directory.appendingPathComponent(filename)
        guard pdfDoc.write(to: rotatedURL) else {
            throw NSError(domain: "TestMediaFixtures", code: 9)
        }
        return wrapAsInputItem(url: rotatedURL, kind: .pdf)
    }

    // MARK: - 6. Synthetic Stereo 44.1 kHz WAV With Silent Pause Valley

    static func makeStereoWAVWithSilentPause(
        totalDurationSeconds: Double,
        silentWindow: ClosedRange<Double>,
        filename: String,
        in directory: URL
    ) throws -> URL {
        let sampleRate = 44_100.0
        let totalFrames = Int(totalDurationSeconds * sampleRate)
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 2,
            interleaved: false
        ),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalFrames)),
        let left = buffer.floatChannelData?[0],
        let right = buffer.floatChannelData?[1] else {
            throw NSError(domain: "TestMediaFixtures", code: 7)
        }

        buffer.frameLength = AVAudioFrameCount(totalFrames)
        let silentStartFrame = Int(silentWindow.lowerBound * sampleRate)
        let silentEndFrame = Int(silentWindow.upperBound * sampleRate)

        for frame in 0..<totalFrames {
            if frame >= silentStartFrame && frame <= silentEndFrame {
                left[frame] = 0.0
                right[frame] = 0.0
            } else {
                // 440 Hz tone simulating active speech energy
                let phase = Float(2.0 * Double.pi * 440.0 * Double(frame) / sampleRate)
                let sample = 0.35 * sin(phase)
                left[frame] = sample
                right[frame] = sample
            }
        }

        let url = directory.appendingPathComponent(filename)
        let wavSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(
            forWriting: url,
            settings: wavSettings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try file.write(from: buffer)
        return url
    }
}
