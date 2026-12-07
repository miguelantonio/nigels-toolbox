import SwiftUI
import UniformTypeIdentifiers

/// Root screen of Nigel's Toolbox: calm, focused, searchable catalog of 100% offline tools.
public struct ToolboxHomeView: View {
    public let registry: ToolRegistry
    @Bindable public var router: AppRouter

    @State private var searchQuery: String = ""
    @State private var selectedCategory: ToolCategory? = nil
    @State private var showingQuickImportPicker: Bool = false
    @State private var showingAboutPrivacy: Bool = false
    @State private var showingRecentOutputs: Bool = false
    @State private var recentOutputsCount: Int = 0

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
                VStack(alignment: .leading, spacing: 14) {
                    if recentOutputsCount > 0 && searchQuery.isEmpty {
                        recentOutputsCard
                    }

                    categoryFilterStrip

                    if visibleTools.isEmpty {
                        ContentUnavailableView.search(text: searchQuery)
                            .padding(.top, 28)
                    } else {
                        LazyVStack(spacing: 10) {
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

                    footerTrustBadge
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Nigel’s Toolbox")
            .searchable(
                text: $searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(L10n.tr("Search tools…"))
            )
            .sensoryFeedback(.selection, trigger: selectedCategory)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingAboutPrivacy = true
                    } label: {
                        Label(L10n.tr("Privacy & Info"), systemImage: "info.circle")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showingRecentOutputs = true
                    } label: {
                        Label(L10n.tr("Recent Outputs"), systemImage: "clock.arrow.circlepath")
                    }

                    Button {
                        showingQuickImportPicker = true
                    } label: {
                        Label(L10n.tr("Open File"), systemImage: "folder.badge.plus")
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
            .sheet(isPresented: $showingRecentOutputs, onDismiss: refreshRecentOutputsCount) {
                RecentOutputsSheet()
            }
            .onAppear(perform: refreshRecentOutputsCount)
            .onChange(of: router.navigationPath) { _, _ in
                refreshRecentOutputsCount()
            }
            .dropDestination(for: URL.self) { droppedURLs, _ in
                guard !droppedURLs.isEmpty else { return false }
                router.stageAndRouteExternalURLs(droppedURLs, origin: .sharedExternal, registry: registry)
                return true
            }
        }
    }

    private func refreshRecentOutputsCount() {
        recentOutputsCount = FileStagingService.listSavedOutputs().count
    }

    private var recentOutputsCard: some View {
        Button {
            showingRecentOutputs = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 30, height: 30)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.tr("Recent Outputs"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(L10n.format("%lld saved file(s)", recentOutputsCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var categoryFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: L10n.tr("All"), isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }

                ForEach(activeCategories) { category in
                    categoryChip(
                        title: category.localizedName,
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
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(
                    isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var footerTrustBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield.fill")
                .font(.caption2)
                .foregroundStyle(.green)
            Text(L10n.tr("100% Offline • Free Forever"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}
