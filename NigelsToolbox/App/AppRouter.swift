import Foundation
import SwiftUI
import Observation

/// Holds an incoming batch of externally shared files when more than one registered tool can process them.
public struct PendingIncomingBatch: Identifiable {
    public let id = UUID()
    public let items: [InputFileItem]
    public let compatibleTools: [any ToolboxTool]
}

/// Coordinates navigation, per-tool input queues, and incoming files from "Open In", Drag & Drop, and the Share Extension.
@Observable
@MainActor
public final class AppRouter {
    public var navigationPath: [String] = []
    public var queuedFilesByToolID: [String: [InputFileItem]] = [:]
    public var pendingIncomingBatch: PendingIncomingBatch?
    public var alertMessage: String?

    private var coalescedOpenURLBuffer: [URL] = []
    private var coalesceTask: Task<Void, Never>?

    public init() {}

    public func inputs(for toolID: String) -> [InputFileItem] {
        queuedFilesByToolID[toolID] ?? []
    }

    public func appendInputs(_ newItems: [InputFileItem], to toolID: String) {
        guard !newItems.isEmpty else { return }
        var current = queuedFilesByToolID[toolID] ?? []
        current.append(contentsOf: newItems)
        queuedFilesByToolID[toolID] = current
    }

    /// Sets or replaces a specific document slot (e.g., Slot 0 = Original, Slot 1 = Revised in Contract Redliner).
    public func setSlotInputs(
        _ newItems: [InputFileItem],
        startingAt slotIndex: Int,
        maxSlots: Int = 2,
        for toolID: String
    ) {
        guard !newItems.isEmpty, slotIndex >= 0, slotIndex < maxSlots else { return }
        var current = queuedFilesByToolID[toolID] ?? []
        let allowedCount = maxSlots - slotIndex
        for (offset, item) in newItems.prefix(allowedCount).enumerated() {
            let targetIndex = slotIndex + offset
            if targetIndex < current.count {
                FileStagingService.removeStagedFile(current[targetIndex])
                current[targetIndex] = item
            } else {
                current.append(item)
            }
        }
        if newItems.count > allowedCount {
            for extra in newItems.dropFirst(allowedCount) {
                FileStagingService.removeStagedFile(extra)
            }
        }
        if current.count > maxSlots {
            for overflow in current.dropFirst(maxSlots) {
                FileStagingService.removeStagedFile(overflow)
            }
            current = Array(current.prefix(maxSlots))
        }
        queuedFilesByToolID[toolID] = current
    }

    /// Swaps the first two queued documents (Original <-> Revised in Contract Redliner).
    public func swapFirstTwoInputs(for toolID: String) {
        guard var current = queuedFilesByToolID[toolID], current.count >= 2 else { return }
        current.swapAt(0, 1)
        queuedFilesByToolID[toolID] = current
    }

    public func removeInputs(at offsets: IndexSet, for toolID: String) {
        guard var current = queuedFilesByToolID[toolID] else { return }
        for index in offsets {
            FileStagingService.removeStagedFile(current[index])
        }
        current.remove(atOffsets: offsets)
        queuedFilesByToolID[toolID] = current
    }

    public func moveInputs(from source: IndexSet, to destination: Int, for toolID: String) {
        guard var current = queuedFilesByToolID[toolID] else { return }
        current.move(fromOffsets: source, toOffset: destination)
        queuedFilesByToolID[toolID] = current
    }

    public func clearInputs(for toolID: String) {
        if let current = queuedFilesByToolID[toolID] {
            for item in current {
                FileStagingService.removeStagedFile(item)
            }
        }
        queuedFilesByToolID[toolID] = []
    }

    public func navigateToTool(_ toolID: String) {
        if navigationPath.last != toolID {
            navigationPath = [toolID]
        }
    }

    // MARK: - External File Handoff ("Open In" & Custom URL Scheme)

    public func handleOpenURL(_ url: URL, registry: ToolRegistry) {
        if url.scheme?.lowercased() == AppGroupConfig.urlScheme {
            let preferredTool = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "tool" })?
                .value
            consumeShareExtensionInbox(preferredToolIDOverride: preferredTool, registry: registry)
            return
        }

        guard url.isFileURL else { return }

        // Coalesce rapid multi-file `onOpenURL` deliveries from iOS document handoff within 200ms
        coalescedOpenURLBuffer.append(url)
        coalesceTask?.cancel()
        coalesceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, let self else { return }
            let urlsToProcess = self.coalescedOpenURLBuffer
            self.coalescedOpenURLBuffer.removeAll()
            self.stageAndRouteExternalURLs(urlsToProcess, origin: .sharedExternal, registry: registry)
        }
    }

    public func stageAndRouteExternalURLs(
        _ urls: [URL],
        origin: InputSourceOrigin,
        registry: ToolRegistry
    ) {
        var staged: [InputFileItem] = []
        for url in urls {
            if let item = try? FileStagingService.stageIncomingURL(url, origin: origin) {
                staged.append(item)
            }
        }
        guard !staged.isEmpty else {
            alertMessage = L10n.tr("Could not import the selected file(s).")
            return
        }
        routeStagedIncomingItems(staged, preferredToolID: nil, registry: registry)
    }

    /// Consumes any staged files placed in the App Group `SharedInbox` by `NigelsToolboxShareExtension`.
    public func consumeShareExtensionInbox(
        preferredToolIDOverride: String? = nil,
        registry: ToolRegistry
    ) {
        guard let manifest = SharedInboxManifest.consumePending() else { return }

        var stagedItems: [InputFileItem] = []
        let inboxDir = AppGroupConfig.sharedInboxDirectoryURL

        for entry in manifest.entries {
            let sourceURL = inboxDir.appendingPathComponent(entry.relativeFilename)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else { continue }
            if let staged = try? FileStagingService.stageIncomingURL(
                sourceURL,
                origin: .sharedExternal,
                preferredFilename: entry.originalFilename,
                fallbackKind: entry.mediaKind
            ) {
                stagedItems.append(staged)
            }
            try? FileManager.default.removeItem(at: sourceURL)
        }

        guard !stagedItems.isEmpty else { return }
        let chosenToolID = preferredToolIDOverride ?? manifest.preferredToolID
        routeStagedIncomingItems(stagedItems, preferredToolID: chosenToolID, registry: registry)
    }

    public func routeStagedIncomingItems(
        _ items: [InputFileItem],
        preferredToolID: String?,
        registry: ToolRegistry
    ) {
        if let preferredToolID, let tool = registry.tool(withID: preferredToolID) {
            appendInputs(items, to: tool.id)
            navigateToTool(tool.id)
            return
        }

        let compatible = registry.compatibleTools(for: items)
        if compatible.count == 1, let singleMatch = compatible.first {
            appendInputs(items, to: singleMatch.id)
            navigateToTool(singleMatch.id)
        } else if compatible.count > 1 {
            pendingIncomingBatch = PendingIncomingBatch(items: items, compatibleTools: compatible)
        } else if let audioFallback = registry.tool(withID: "audio-transcriber") {
            // Unrecognized file extensions default to Audio Transcriber ("almost any extension")
            appendInputs(items, to: audioFallback.id)
            navigateToTool(audioFallback.id)
        }
    }
}
