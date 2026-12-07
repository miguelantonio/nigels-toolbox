import Foundation
import Observation

/// Central extensible catalog of tools available in Nigel's Toolbox.
/// Adding a new capability to the app requires only implementing `ToolboxTool` and calling `registry.register(MyNewTool())`.
@Observable
@MainActor
public final class ToolRegistry {
    public private(set) var tools: [any ToolboxTool] = []

    public init(includeBuiltInTools: Bool = true) {
        if includeBuiltInTools {
            registerBuiltInTools()
        }
    }

    /// Registers a new tool (or updates an existing tool with the same `id`).
    public func register(_ tool: any ToolboxTool) {
        if let existingIndex = tools.firstIndex(where: { $0.id == tool.id }) {
            tools[existingIndex] = tool
        } else {
            tools.append(tool)
        }
    }

    public func tool(withID id: String) -> (any ToolboxTool)? {
        tools.first(where: { $0.id == id })
    }

    /// Returns tools matching both the active search text and optional category filter.
    public func filteredTools(searchQuery: String, category: ToolCategory?) -> [any ToolboxTool] {
        tools.filter { tool in
            let matchesCategory = (category == nil) || (tool.category == category)
            return matchesCategory && tool.matches(searchQuery: searchQuery)
        }
    }

    /// Finds all registered tools capable of processing at least one file in an incoming shared batch,
    /// ranked by how many files in the batch the tool supports.
    public func compatibleTools(for items: [InputFileItem]) -> [any ToolboxTool] {
        guard !items.isEmpty else { return [] }
        let kindsPresent = Set(items.map(\.mediaKind))

        let scored: [(tool: any ToolboxTool, matchCount: Int)] = tools.compactMap { tool in
            let count = items.filter { tool.acceptedMediaKinds.contains($0.mediaKind) }.count
            guard count > 0 || !tool.acceptedMediaKinds.isDisjoint(with: kindsPresent) else {
                return nil
            }
            return (tool, count)
        }

        return scored
            .sorted { lhs, rhs in lhs.matchCount > rhs.matchCount }
            .map(\.tool)
    }

    private func registerBuiltInTools() {
        register(AudioTranscriberTool())
        register(ImagesOCRToTextTool())
        register(ImagesToTextPDFTool())
        register(PDFTextAndOCRTool())
        register(PDFContractRedlinerTool())
        register(MediaMetadataCleanerTool())
    }
}
