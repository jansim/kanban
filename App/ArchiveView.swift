import KanbanCore
import SwiftUI

struct ArchiveView: View {
    @Environment(BoardStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var cardToDelete: Card?

    var body: some View {
        let cards = store.archivedCards.filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
        }
        NavigationStack {
            List(cards) { card in row(card) }
                .overlay {
                    if cards.isEmpty {
                        if search.isEmpty {
                            ContentUnavailableView("No Archived Cards", systemImage: "archivebox")
                        } else {
                            ContentUnavailableView.search(text: search)
                        }
                    }
                }
                #if os(macOS)
                // A search field in a sheet's toolbar gets cut off.
                .safeAreaInset(edge: .top, spacing: 0) {
                    TextField("Search", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .padding(12)
                        .background(.background)
                }
                #else
                .searchable(text: $search)
                #endif
                .navigationTitle("Archive")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .confirmationDialog("Delete this card?", isPresented: Binding {
                    cardToDelete != nil
                } set: { isPresented in
                    if !isPresented { cardToDelete = nil }
                }, titleVisibility: .visible, presenting: cardToDelete) { card in
                    Button("Delete Card", role: .destructive) {
                        withAnimation { store.deleteCard(card.id) }
                    }
                } message: { card in
                    Text("“\(card.title)” will be deleted. This can't be undone.")
                }
        }
        #if os(macOS)
        .frame(width: 460, height: 520)
        #endif
    }

    private func row(_ card: Card) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title.isEmpty ? "Untitled" : card.title).lineLimit(2)
                if let date = card.archived {
                    Text(date, format: .dateTime.day().month().year())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button("Restore", systemImage: "arrow.uturn.backward") {
                withAnimation { store.restoreCard(card.id) }
            }
            .disabled(store.columns.isEmpty)
            .help("Put Back on the Board")
            Button("Delete", systemImage: "trash", role: .destructive) { cardToDelete = card }
                .foregroundStyle(.red)
                .help("Delete")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }
}
