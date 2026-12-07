import SwiftUI
import UIKit
import PDFKit
import QuickLook
import UniformTypeIdentifiers

/// Presents the native iOS `UIActivityViewController` Share Sheet so `.txt`, `.pdf`, `.docx`, `.zip`,
/// and batch-cleaned photos/videos can be sent directly to any app.
public struct ActivityShareSheet: UIViewControllerRepresentable {
    public let activityItems: [Any]

    public init(activityItems: [Any]) {
        self.activityItems = activityItems
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Native `PDFView` bridge allowing live pinch-to-zoom and finger text selection right over generated Searchable PDFs.
public struct PDFKitRepresentedView: UIViewRepresentable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .secondarySystemBackground
        pdfView.document = PDFDocument(url: url)
        return pdfView
    }

    public func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document?.documentURL != url {
            uiView.document = PDFDocument(url: url)
        }
    }
}

/// Native `QLPreviewController` bridge for previewing generated `.docx` redline files and cleaned photos/videos locally.
public struct QuickLookPreviewView: UIViewControllerRepresentable {
    public let urls: [URL]

    public init(urls: [URL]) {
        self.urls = urls
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(urls: urls)
    }

    public func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    public func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        context.coordinator.urls = urls
        uiViewController.reloadData()
    }

    public final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var urls: [URL]

        init(urls: [URL]) {
            self.urls = urls
        }

        public func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            urls.count
        }

        public func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            urls[index] as NSURL
        }
    }
}

/// Lightweight `FileDocument` wrapper enabling SwiftUI `.fileExporter` ("Save to Files / Google Drive / iCloud Drive").
public struct ArtifactExportDocument: FileDocument {
    public static var readableContentTypes: [UTType] = [
        .utf8PlainText,
        .plainText,
        .pdf,
        InputMediaKind.docxUTType,
        .zip,
        .image,
        .movie,
        .data
    ]

    public let fileData: Data

    public init(fileURL: URL) {
        self.fileData = (try? Data(contentsOf: fileURL)) ?? Data()
    }

    public init(configuration: ReadConfiguration) throws {
        self.fileData = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: fileData)
    }
}
