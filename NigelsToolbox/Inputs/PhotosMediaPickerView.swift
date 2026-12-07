import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Ordered multi-selection `PHPickerViewController` bridge for importing multiple Photos and/or Videos
/// directly from the iOS Photos library without full-library PhotoKit permission prompts.
public struct PhotosMediaPickerView: UIViewControllerRepresentable {
    public let includeImages: Bool
    public let includeVideos: Bool
    public let onImportComplete: ([InputFileItem]) -> Void
    public let onImportStateChange: (Bool) -> Void

    public init(
        includeImages: Bool,
        includeVideos: Bool,
        onImportStateChange: @escaping (Bool) -> Void = { _ in },
        onImportComplete: @escaping ([InputFileItem]) -> Void
    ) {
        self.includeImages = includeImages
        self.includeVideos = includeVideos
        self.onImportStateChange = onImportStateChange
        self.onImportComplete = onImportComplete
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(
            includeImages: includeImages,
            includeVideos: includeVideos,
            onImportStateChange: onImportStateChange,
            onImportComplete: onImportComplete
        )
    }

    public func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 0 // Unlimited multi-selection
        config.selection = .ordered
        config.preferredAssetRepresentationMode = .current

        switch (includeImages, includeVideos) {
        case (true, true):
            config.filter = .any(of: [.images, .videos])
        case (false, true):
            config.filter = .videos
        default:
            config.filter = .images
        }

        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let includeImages: Bool
        private let includeVideos: Bool
        private let onImportStateChange: (Bool) -> Void
        private let onImportComplete: ([InputFileItem]) -> Void

        init(
            includeImages: Bool,
            includeVideos: Bool,
            onImportStateChange: @escaping (Bool) -> Void,
            onImportComplete: @escaping ([InputFileItem]) -> Void
        ) {
            self.includeImages = includeImages
            self.includeVideos = includeVideos
            self.onImportStateChange = onImportStateChange
            self.onImportComplete = onImportComplete
        }

        public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else { return }

            onImportStateChange(true)
            let providers = results.map(\.itemProvider)

            Task.detached(priority: .userInitiated) { [onImportComplete, onImportStateChange] in
                var stagedItems: [InputFileItem] = []
                stagedItems.reserveCapacity(providers.count)

                for (index, provider) in providers.enumerated() {
                    if let item = await Self.stageFromItemProvider(provider, fallbackIndex: index + 1) {
                        stagedItems.append(item)
                    }
                }

                let completedItems = stagedItems
                await MainActor.run {
                    onImportStateChange(false)
                    onImportComplete(completedItems)
                }
            }
        }

        private static func stageFromItemProvider(
            _ provider: NSItemProvider,
            fallbackIndex: Int
        ) async -> InputFileItem? {
            let targetType: UTType
            let fallbackKind: InputMediaKind

            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                targetType = .movie
                fallbackKind = .video
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                targetType = .image
                fallbackKind = .image
            } else {
                targetType = .item
                fallbackKind = .image
            }

            let suggestedBase = provider.suggestedName ?? "Photo_\(fallbackIndex)"

            return await withCheckedContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: targetType.identifier) { tempURL, _ in
                    guard let tempURL else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let ext = tempURL.pathExtension
                    let fullFilename: String
                    if (suggestedBase as NSString).pathExtension.isEmpty && !ext.isEmpty {
                        fullFilename = "\(suggestedBase).\(ext)"
                    } else {
                        fullFilename = suggestedBase
                    }

                    // Must copy synchronously inside `loadFileRepresentation` callback before Photos deletes `tempURL`.
                    let staged = try? FileStagingService.stageIncomingURL(
                        tempURL,
                        origin: .photos,
                        preferredFilename: fullFilename,
                        fallbackKind: fallbackKind
                    )
                    continuation.resume(returning: staged)
                }
            }
        }
    }
}
