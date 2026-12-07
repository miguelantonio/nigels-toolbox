import SwiftUI

@main
struct NigelsToolboxApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var registry = ToolRegistry()
    @State private var router = AppRouter()

    init() {
        FileStagingService.pruneStaleStagedFiles()
    }

    var body: some Scene {
        WindowGroup {
            ToolboxHomeView(registry: registry, router: router)
                .onOpenURL { incomingURL in
                    router.handleOpenURL(incomingURL, registry: registry)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        router.consumeShareExtensionInbox(registry: registry)
                    }
                }
                .sheet(item: $router.pendingIncomingBatch) { batch in
                    IncomingFilesToolPickerSheet(
                        batch: batch,
                        onSelectTool: { selectedTool in
                            let filtered = batch.items.filter { selectedTool.acceptedMediaKinds.contains($0.mediaKind) }
                            let itemsToAdd = filtered.isEmpty ? batch.items : filtered
                            router.appendInputs(itemsToAdd, to: selectedTool.id)
                            router.pendingIncomingBatch = nil
                            router.navigateToTool(selectedTool.id)
                        },
                        onCancel: {
                            for item in batch.items {
                                FileStagingService.removeStagedFile(item)
                            }
                            router.pendingIncomingBatch = nil
                        }
                    )
                }
                .alert(
                    L10n.tr("Notice"),
                    isPresented: Binding(
                        get: { router.alertMessage != nil },
                        set: { if !$0 { router.alertMessage = nil } }
                    )
                ) {
                    Button(L10n.tr("OK"), role: .cancel) { router.alertMessage = nil }
                } message: {
                    Text(router.alertMessage ?? "")
                }
        }
    }
}
