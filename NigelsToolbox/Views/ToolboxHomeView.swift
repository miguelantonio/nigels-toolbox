import SwiftUI
import UniformTypeIdentifiers

/// Root screen of Nigel's Toolbox: searchable, category-filterable, extensible catalog of hardware-accelerated tools.
public struct ToolboxHomeView: View {
    public let registry: ToolRegistry
    @Bindable public var router: AppRouter

    @State private var searchQuery: String = ""
    @State private var selectedCategory: ToolCategory? = nil
    @State private var showingQuickImportPicker: Bool = false
    @State private var showingAboutPrivacy: Bool = false

    public init(registry: ToolRegistry, router: AppRouter) {
        self.registry = registry
        self.router = router
    }

    private var activeCategories: [ToolCategory] {
        ToolCategory.allCases.filter { category in
            registry.tools.contains(where: { $0.category == category })
        }
    }

    private var visibleTools: [any ToolboxTool] {
        registry.filteredTools(searchQuery: searchQuery, category: selectedCategory)
    }

    public var body: some View {
        NavigationStack(path: $router.navigationPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hardwareStatusHeader

                    categoryFilterStrip

                    if visibleTools.isEmpty {
                        ContentUnavailableView.search(text: searchQuery)
                            .padding(.top, 28)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(visibleTools.map { $0.id }, id: \.self) { toolID in
                                if let tool = registry.tool(withID: toolID) {
                                    Button {
                                        router.navigateToTool(tool.id)
                                    } label: {
                                        ToolCardView(
                                            tool: tool,
                                            queuedCount: router.inputs(for: tool.id).count
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Nigel’s Toolbox")
            .searchable(
                text: $searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search tools (redline, docx, exif, mp3, pdf)…"
            )
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingAboutPrivacy = true
                    } label: {
                        Label("Privacy & Info", systemImage: "shield.lefthalf.filled")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingQuickImportPicker = true
                    } label: {
                        Label("Import Files", systemImage: "square.and.arrow.down.on.square")
                    }
                }
            }
            .navigationDestination(for: String.self) { toolID in
                if let tool = registry.tool(withID: toolID) {
                    ToolWorkspaceView(tool: tool, router: router)
                }
            }
            .sheet(isPresented: $showingQuickImportPicker) {
                DocumentPickerView(contentTypes: [.item], originTag: .files) { urls, origin in
                    router.stageAndRouteExternalURLs(urls, origin: origin, registry: registry)
                }
            }
            .sheet(isPresented: $showingAboutPrivacy) {
                AboutPrivacySheet()
            }
            .dropDestination(for: URL.self) { droppedURLs, _ in
                guard !droppedURLs.isEmpty else { return false }
                router.stageAndRouteExternalURLs(droppedURLs, origin: .sharedExternal, registry: registry)
                return true
            }
        }
    }

    private var hardwareStatusHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "memorychip")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.indigo)
            Text(HardwareExecutionMonitor.liveHardwareStatusBadge)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            Label("100% Local", systemImage: "lock.shield.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.green.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, 4)
    }

    private var categoryFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "All Tools", systemImage: "square.grid.2x2", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }

                ForEach(activeCategories) { category in
                    categoryChip(
                        title: category.rawValue,
                        systemImage: category.systemImage,
                        isSelected: selectedCategory == category
                    ) {
                        selectedCategory = (selectedCategory == category) ? nil : category
                    }
                }
            }
        }
    }

    private func categoryChip(
        title: String,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}
