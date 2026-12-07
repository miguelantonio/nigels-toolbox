import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// Native iOS Share Extension enabling multi-file handoff from Photos, Voice Memos, Files,
/// Safari, Mail, and messaging apps straight into Nigel's Toolbox.
@objc(ShareViewController)
public final class ShareViewController: UIViewController {

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let hosting = UIHostingController(
            rootView: ShareExtensionRootView(
                extensionItems: (extensionContext?.inputItems as? [NSExtensionItem]) ?? [],
                onOpenHostApp: { [weak self] deepLinkURL in
                    self?.openContainingApp(url: deepLinkURL)
                    self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
                },
                onCancel: { [weak self] in
                    let cancelError = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
                    self?.extensionContext?.cancelRequest(withError: cancelError)
                }
            )
        )

        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        hosting.didMove(toParent: self)
    }

    /// Walks the UIResponder chain to invoke `openURL:` without referencing `UIApplication.shared`
    /// (preserving strict `APPLICATION_EXTENSION_API_ONLY = YES` compliance).
    private func openContainingApp(url: URL) {
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector) {
                _ = current.perform(selector, with: url)
                break
            }
            responder = current.next
        }
    }
}

private struct ShareDestinationOption: Identifiable {
    let id: String
    let titleKey: String
    let subtitleKey: String
    let systemImage: String

    var title: String { L10n.tr(titleKey) }
    var subtitle: String { L10n.tr(subtitleKey) }
}

private struct ShareExtensionRootView: View {
    let extensionItems: [NSExtensionItem]
    let onOpenHostApp: (URL) -> Void
    let onCancel: () -> Void

    @State private var isStaging: Bool = true
    @State private var stagedEntries: [SharedInboxManifest.StagedEntry] = []
    @State private var errorMessage: String?

    private let destinations: [ShareDestinationOption] = [
        ShareDestinationOption(
            id: "audio-transcriber",
            titleKey: "Audio Transcriber",
            subtitleKey: "Transcribe audio or video into one text file with auto language detection",
            systemImage: "waveform.and.mic"
        ),
        ShareDestinationOption(
            id: "images-ocr-txt",
            titleKey: "Images OCR to TXT",
            subtitleKey: "Extract text from photos or scans into one text file",
            systemImage: "text.viewfinder"
        ),
        ShareDestinationOption(
            id: "images-to-text-pdf",
            titleKey: "Images to Text PDF",
            subtitleKey: "Combine photos or scans into one searchable PDF",
            systemImage: "doc.viewfinder.fill"
        ),
        ShareDestinationOption(
            id: "pdfs-text-ocr-txt",
            titleKey: "PDFs Text & OCR",
            subtitleKey: "Extract text from digital or scanned PDFs into one file",
            systemImage: "doc.text.magnifyingglass"
        ),
        ShareDestinationOption(
            id: "pdf-contract-redliner",
            titleKey: "Contract Redliner",
            subtitleKey: "Compare two PDFs or Word docs and create a redlined .docx",
            systemImage: "doc.on.doc.fill"
        ),
        ShareDestinationOption(
            id: "media-metadata-cleaner",
            titleKey: "Photo & Video Metadata Cleaner",
            subtitleKey: "Remove GPS location, camera EXIF, and video telemetry",
            systemImage: "eye.slash.circle.fill"
        )
    ]

    var body: some View {
        NavigationStack {
            Group {
                if isStaging {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(L10n.tr("Preparing shared files locally…"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if let errorMessage {
                    ContentUnavailableView(
                        L10n.tr("Unable to Import"),
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage)
                    )
                } else {
                    List {
                        Section(L10n.format("Choose Tool (%lld)", stagedEntries.count)) {
                            ForEach(compatibleDestinations) { option in
                                Button {
                                    commitAndLaunch(preferredToolID: option.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: option.systemImage)
                                            .font(.title3.weight(.semibold))
                                            .foregroundStyle(.orange)
                                            .frame(width: 32)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(option.title)
                                                .font(.headline)
                                                .foregroundStyle(.primary)
                                            Text(option.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.up.forward.app")
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Nigel’s Toolbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("Cancel"), action: onCancel)
                }
            }
            .task {
                await stageAttachments()
            }
        }
    }

    private var compatibleDestinations: [ShareDestinationOption] {
        let kinds = Set(stagedEntries.compactMap(\.mediaKind))
        guard !kinds.isEmpty else { return destinations }

        let filtered = destinations.filter { option in
            switch option.id {
            case "audio-transcriber":
                return kinds.contains(.audio) || kinds.contains(.video)
            case "images-ocr-txt", "images-to-text-pdf":
                return kinds.contains(.image)
            case "pdfs-text-ocr-txt":
                return kinds.contains(.pdf)
            case "pdf-contract-redliner":
                return kinds.contains(.pdf) || kinds.contains(.wordDocument)
            case "media-metadata-cleaner":
                return kinds.contains(.image) || kinds.contains(.video)
            default:
                return true
            }
        }
        return filtered.isEmpty ? destinations : filtered
    }

    private func stageAttachments() async {
        let providers = extensionItems.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else {
            errorMessage = L10n.tr("No file attachments were found in this share request.")
            isStaging = false
            return
        }

        var entries: [SharedInboxManifest.StagedEntry] = []
        let inboxDir = AppGroupConfig.sharedInboxDirectoryURL

        for (index, provider) in providers.enumerated() {
            if let entry = await Self.copyProviderToSharedInbox(provider, index: index + 1, inboxDir: inboxDir) {
                entries.append(entry)
            }
        }

        if entries.isEmpty {
            errorMessage = L10n.tr("None of the shared items could be read as supported media files.")
        } else {
            stagedEntries = entries
        }
        isStaging = false
    }

    private func commitAndLaunch(preferredToolID: String) {
        let manifest = SharedInboxManifest(preferredToolID: preferredToolID, entries: stagedEntries)
        try? manifest.save()
        let url = AppGroupConfig.inboxDeepLinkURL(preferredToolID: preferredToolID)
        onOpenHostApp(url)
    }

    private static func copyProviderToSharedInbox(
        _ provider: NSItemProvider,
        index: Int,
        inboxDir: URL
    ) async -> SharedInboxManifest.StagedEntry? {
        let candidateTypes: [UTType] = [
            .pdf,
            InputMediaKind.docxUTType,
            .rtf,
            .plainText,
            .audio,
            .movie,
            .image,
            .fileURL,
            .data,
            .item
        ]
        guard let matchedType = candidateTypes.first(where: {
            provider.hasItemConformingToTypeIdentifier($0.identifier)
        }) else {
            return nil
        }

        let suggestedName = provider.suggestedName ?? "Shared_Item_\(index)"

        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: matchedType.identifier) { tempURL, _ in
                guard let tempURL else {
                    continuation.resume(returning: nil)
                    return
                }
                let ext = tempURL.pathExtension
                let cleanOriginal: String
                if (suggestedName as NSString).pathExtension.isEmpty && !ext.isEmpty {
                    cleanOriginal = "\(suggestedName).\(ext)"
                } else {
                    cleanOriginal = suggestedName
                }

                let relativeFilename = "\(UUID().uuidString.prefix(8))_\(tempURL.lastPathComponent)"
                let destination = inboxDir.appendingPathComponent(relativeFilename)
                do {
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.removeItem(at: destination)
                    }
                    try FileManager.default.copyItem(at: tempURL, to: destination)
                    let kind = InputMediaKind.classify(url: destination)
                    continuation.resume(
                        returning: SharedInboxManifest.StagedEntry(
                            relativeFilename: relativeFilename,
                            originalFilename: cleanOriginal,
                            mediaKind: kind
                        )
                    )
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
