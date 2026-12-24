import KanbanCore
import SwiftUI

@main
struct KanbanApp: App {
    @State private var store = BoardStore(localURL: SyncFolder.localBoard)
    @State private var presentation = Presentation()
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Kanban", id: "main") {
            content.frame(minWidth: 420, minHeight: 360)
        }
        .defaultSize(width: 1000, height: 680)
        .commands { commands }
        #else
        WindowGroup { content }
            .commands { commands }
        #endif
    }

    private var content: some View {
        RootView()
            .environment(store)
            .environment(presentation)
            .tint(.accentColor)
            #if os(macOS)
            .onAppear { appDelegate.store = store }
            #endif
    }

    @CommandsBuilder private var commands: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Card") { presentation.composingColumn = store.columns.first?.id }
                .keyboardShortcut("n")
                .disabled(store.columns.isEmpty)
            Button("New Column") { presentation.addColumn(to: store) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(store.phase != .ready)
            Divider()
            Button("Archive…") { presentation.sheet = .archive }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("iCloud Sync…") { presentation.sheet = .sync }
        }
    }
}

/// What is open or being edited, shared between the views and the menu commands.
@MainActor
@Observable
final class Presentation {
    enum Sheet: Hashable, Identifiable {
        case card(UUID), archive, sync
        var id: Self { self }
    }

    static let newColumnName = "New Column"

    var sheet: Sheet?
    /// The column in which a new card is being typed.
    var composingColumn: UUID?
    var renamingColumn: UUID?

    func addColumn(to store: BoardStore) {
        composingColumn = nil
        renamingColumn = store.addColumn(Self.newColumnName)
    }
}

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    var store: BoardStore?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Saves what was changed in the last moment.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        Task { @MainActor in
            await store.save()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
#endif
