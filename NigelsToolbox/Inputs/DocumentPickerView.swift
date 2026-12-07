import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Multi-file `UIDocumentPickerViewController` bridge supporting On My iPhone, iCloud Drive,
/// third-party file providers, and external USB-C storage.
public struct DocumentPickerView: UIViewControllerRepresentable {
    public let contentTypes: [UTType]
    public let originTag: InputSourceOrigin
    public let allowsMultipleSelection: Bool
    public let onPickURLs: ([URL], InputSourceOrigin) -> Void

    public init(
        contentTypes: [UTType],
        originTag: InputSourceOrigin = .files,
        allowsMultipleSelection: Bool = true,
        onPickURLs: @escaping ([URL], InputSourceOrigin) -> Void
    ) {
        self.contentTypes = contentTypes
        self.originTag = originTag
        self.allowsMultipleSelection = allowsMultipleSelection
        self.onPickURLs = onPickURLs
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(originTag: originTag, onPickURLs: onPickURLs)
    }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let resolvedTypes = contentTypes.isEmpty ? [UTType.item] : contentTypes
        // Using `asCopy: false` combined with `startAccessingSecurityScopedResource()` + `NSFileCoordinator`
        // allows iOS file providers to materialize multi-selected files cleanly.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: resolvedTypes, asCopy: false)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let originTag: InputSourceOrigin
        private let onPickURLs: ([URL], InputSourceOrigin) -> Void

        init(originTag: InputSourceOrigin, onPickURLs: @escaping ([URL], InputSourceOrigin) -> Void) {
            self.originTag = originTag
            self.onPickURLs = onPickURLs
        }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !urls.isEmpty else { return }
            onPickURLs(urls, originTag)
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
    }
}
