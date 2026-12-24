import KanbanCore
import SwiftUI

/// Opens the board, keeps it in sync while the app is active and presents the sheets.
struct RootView: View {
    @Environment(BoardStore.self) private var store
    @Environment(Presentation.self) private var presentation
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var presentation = presentation
        NavigationStack {
            Group {
                switch store.phase {
                case .loading:
                    ProgressView()
                case .ready:
                    BoardView()
                case .unavailable(let message):
                    ContentUnavailableView {
                        Label("Board Unavailable", systemImage: "icloud.slash")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try Again") { Task { await open() } }
                        Button("Sync Settings…") { presentation.sheet = .sync }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Kanban")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("iCloud Sync", systemImage: syncIcon) { presentation.sheet = .sync }
                        .help(store.problem ?? "iCloud Sync")
                    Button("Archive", systemImage: "archivebox") { presentation.sheet = .archive }
                        .help("Archive")
                    Button("New Column", systemImage: "plus.rectangle.on.rectangle") {
                        presentation.addColumn(to: store)
                    }
                    .help("New Column")
                    .disabled(store.phase != .ready)
                }
            }
        }
        .sheet(item: $presentation.sheet) { sheet in
            switch sheet {
            case .card(let id): CardEditor(id: id)
            case .archive: ArchiveView()
            case .sync: SyncView()
            }
        }
        .task { if store.phase == .loading { await open() } }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: store.resume()
            case .background: suspend()
            default: Task { await store.save() }
            }
        }
    }

    private var syncIcon: String {
        if store.problem != nil { return "exclamationmark.icloud" }
        if store.syncFolder == nil { return "icloud.slash" }
        return store.pendingDownloads > 0 ? "icloud.and.arrow.down" : "icloud"
    }

    private func open() async {
        guard SyncFolder.isSet else { return await store.openLocal() }
        do {
            await store.openSynced(try SyncFolder.resolve())
        } catch {
            store.showUnavailable("The folder this board is synced through can't be found.")
        }
    }

    private func suspend() {
        #if os(iOS)
        // Ask for the time to finish saving.
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await store.suspend()
            UIApplication.shared.endBackgroundTask(task)
        }
        #else
        Task { await store.suspend() }
        #endif
    }
}
