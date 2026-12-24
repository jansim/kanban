import KanbanCore
import SwiftUI

/// Chooses the iCloud Drive folder the board is synced through.
struct SyncView: View {
    @Environment(BoardStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isSynced = SyncFolder.isSet
    @State private var isPicking = false
    @State private var isConnecting = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isSynced {
                        LabeledContent("Folder", value: store.syncFolder?.lastPathComponent ?? "Unavailable")
                        status
                        Button("Open Another Folder…") { isPicking = true }
                        Button("Stop Syncing on This Device") {
                            Task {
                                await store.disconnect()
                                // Still set if the copy failed, so that the synced board stays open.
                                guard store.syncFolder == nil else { return }
                                SyncFolder.forget()
                                isSynced = false
                            }
                        }
                    } else {
                        Text("This board is only on this device.")
                        Button("Choose a Folder in iCloud Drive…") { isPicking = true }
                    }
                } footer: {
                    Text(isSynced
                         ? "If you stop syncing, the board stays in iCloud Drive and a copy is kept on this device."
                         : "Choose the same folder on all your devices to have the same board everywhere. "
                            + "Cards you already have here are moved to it.")
                        .foregroundStyle(.secondary)
                }
                .disabled(isConnecting)
                if let message = failure ?? store.problem {
                    Section { Label(message, systemImage: "exclamationmark.triangle") }
                }
            }
            .formStyle(.grouped)
            .overlay { if isConnecting { ProgressView() } }
            .navigationTitle("iCloud Sync")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): Task { await connect(to: url) }
                case .failure(let error): failure = error.localizedDescription
                }
            }
        }
        #if os(macOS)
        .frame(width: 440, height: 300)
        #endif
    }

    @ViewBuilder private var status: some View {
        if let folder = store.syncFolder {
            if !FileManager.default.isUbiquitousItem(at: folder) {
                Label("This folder isn't in iCloud Drive, so iCloud doesn't sync it.",
                      systemImage: "exclamationmark.icloud")
            } else if store.pendingDownloads > 0 {
                Label("Downloading \(store.pendingDownloads) items…", systemImage: "icloud.and.arrow.down")
            } else {
                Label("Up to date with iCloud Drive", systemImage: "checkmark.icloud")
            }
        }
    }

    private func connect(to url: URL) async {
        isConnecting = true
        defer { isConnecting = false }
        failure = nil
        // Stays accessible while the board is open, i.e. until the app quits.
        let isScoped = url.startAccessingSecurityScopedResource()
        do {
            // First, so that nothing is moved to a folder that can't be opened again.
            let bookmark = try url.bookmarkData()
            SyncFolder.save(bookmark, subfolder: try await store.connect(to: url))
            isSynced = true
        } catch {
            failure = error.localizedDescription
            if isScoped { url.stopAccessingSecurityScopedResource() }
        }
    }
}
