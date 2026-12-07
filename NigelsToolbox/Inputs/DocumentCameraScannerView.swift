import SwiftUI
import VisionKit
import UIKit

/// Hardware-accelerated document camera scanner (`VNDocumentCameraViewController`)
/// with automatic edge detection, perspective correction, and multi-page capture.
public struct DocumentCameraScannerView: UIViewControllerRepresentable {
    public let onScanComplete: ([InputFileItem]) -> Void

    public init(onScanComplete: @escaping ([InputFileItem]) -> Void) {
        self.onScanComplete = onScanComplete
    }

    public static var isSupported: Bool {
        VNDocumentCameraViewController.isSupported
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onScanComplete: onScanComplete)
    }

    public func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    public func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    public final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let onScanComplete: ([InputFileItem]) -> Void

        init(onScanComplete: @escaping ([InputFileItem]) -> Void) {
            self.onScanComplete = onScanComplete
        }

        public func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            controller.dismiss(animated: true)
            guard scan.pageCount > 0 else { return }

            var items: [InputFileItem] = []
            items.reserveCapacity(scan.pageCount)

            for idx in 0..<scan.pageCount {
                autoreleasepool {
                    let image = scan.imageOfPage(at: idx)
                    if let jpegData = image.jpegData(compressionQuality: 0.90) {
                        let filename = "Scanned_Page_\(idx + 1)_\(UUID().uuidString.prefix(6)).jpg"
                        let destURL = FileStagingService.inputsStagingDirectory.appendingPathComponent(filename)
                        if (try? jpegData.write(to: destURL, options: .atomic)) != nil {
                            items.append(
                                InputFileItem(
                                    stagedURL: destURL,
                                    originalFilename: "Scanned_Page_\(idx + 1).jpg",
                                    mediaKind: .image,
                                    sourceOrigin: .cameraScanner,
                                    byteSize: Int64(jpegData.count)
                                )
                            )
                        }
                    }
                }
            }

            onScanComplete(items)
        }

        public func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            controller.dismiss(animated: true)
        }

        public func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            controller.dismiss(animated: true)
        }
    }
}
