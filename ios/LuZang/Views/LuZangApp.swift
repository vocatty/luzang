import SwiftUI

@main
struct LuZangApp: App {
    @StateObject private var vm = LibraryViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(vm)
                .task {
                    await vm.ingestPendingSharesFromExtension()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task { await vm.ingestPendingSharesFromExtension() }
                    }
                }
                .onOpenURL { url in
                    Task { await vm.handleIncomingURL(url) }
                }
        }
    }
}
