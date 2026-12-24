import KanbanCore
import SwiftUI

struct ColumnView: View {
    let column: Column

    @Environment(BoardStore.self) private var store
    @Environment(Presentation.self) private var presentation
    @State private var isTargeted = false
    @State private var isConfirmingDelete = false

    var body: some View {
        let cards = store.cards(in: column.id)
        VStack(alignment: .leading, spacing: 0) {
            header(count: cards.count)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(cards) { card in
                        DraggableCard(card: card, columnID: column.id)
                    }
                    if isTargeted { DropLine() }
                    composer
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
        .contentShape(.rect)
        // Anywhere but on a card: add to the end.
        .dropDestination(for: CardReference.self) { references, _ in
            withAnimation(.snappy) {
                for reference in references { store.moveCard(reference.id, to: column.id) }
            }
            return true
        } isTargeted: { isTargeted = $0 }
        .confirmationDialog("Delete “\(column.name)”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete Column", role: .destructive) {
                withAnimation { store.deleteColumn(column.id) }
            }
        } message: {
            Text(cards.isEmpty ? "The column is empty." : "Its cards are moved to the archive.")
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 6) {
            if presentation.renamingColumn == column.id {
                ColumnNameField(column: column)
            } else {
                Text(column.name)
                    .font(.headline)
                    .lineLimit(1)
                    .onTapGesture { presentation.renamingColumn = column.id }
                    .accessibilityAddTraits(.isHeader)
                Text(count, format: .number)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            menu(isEmpty: count == 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    private func menu(isEmpty: Bool) -> some View {
        Menu {
            Button("Rename", systemImage: "pencil") { presentation.renamingColumn = column.id }
            Button("Move Left", systemImage: "arrow.left") {
                withAnimation { store.moveColumn(column.id, by: -1) }
            }
            .disabled(store.columns.first?.id == column.id)
            Button("Move Right", systemImage: "arrow.right") {
                withAnimation { store.moveColumn(column.id, by: 1) }
            }
            .disabled(store.columns.last?.id == column.id)
            Divider()
            Button("Archive All Cards", systemImage: "archivebox") {
                withAnimation { store.archiveCards(in: column.id) }
            }
            .disabled(isEmpty)
            Button("Delete Column…", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Options for \(column.name)")
    }

    @ViewBuilder private var composer: some View {
        if presentation.composingColumn == column.id {
            NewCardField(columnID: column.id)
        } else {
            Button {
                presentation.composingColumn = column.id
            } label: {
                Label("Add Card", systemImage: "plus")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add card to \(column.name)")
        }
    }
}

private struct ColumnNameField: View {
    let column: Column

    @Environment(BoardStore.self) private var store
    @Environment(Presentation.self) private var presentation
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Column Name", text: $name)
            .font(.headline)
            .textFieldStyle(.plain)
            .focused($isFocused)
            // A new column is named from scratch; it keeps its name if nothing is typed.
            .onAppear { name = column.name == Presentation.newColumnName ? "" : column.name }
            .focusOnAppear($isFocused)
            .onSubmit(finish)
            .onChange(of: isFocused) { _, isFocused in
                if !isFocused { finish() }
            }
            #if os(macOS)
            .onExitCommand {
                name = column.name
                finish()
            }
            #endif
    }

    private func finish() {
        store.renameColumn(column.id, to: name)
        if presentation.renamingColumn == column.id { presentation.renamingColumn = nil }
    }
}

/// Return adds the card and stays open for the next one; leaving the field closes it.
private struct NewCardField: View {
    let columnID: UUID

    @Environment(BoardStore.self) private var store
    @Environment(Presentation.self) private var presentation
    @State private var title = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("New Card", text: $title)
            .textFieldStyle(.plain)
            .cardBackground()
            .focused($isFocused)
            .focusOnAppear($isFocused)
            .onSubmit {
                if add() { isFocused = true } else { close() }
            }
            .onChange(of: isFocused) { _, isFocused in
                guard !isFocused else { return }
                // Submitting drops the focus for a moment, with the title already cleared.
                Task {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !self.isFocused else { return }
                    add()
                    close()
                }
            }
            #if os(macOS)
            .onExitCommand {
                title = ""
                close()
            }
            #endif
    }

    @discardableResult private func add() -> Bool {
        defer { title = "" }
        return withAnimation(.snappy) { store.addCard(title, to: columnID) != nil }
    }

    private func close() {
        if presentation.composingColumn == columnID { presentation.composingColumn = nil }
    }
}

private extension View {
    func focusOnAppear(_ isFocused: FocusState<Bool>.Binding) -> some View {
        onAppear { isFocused.wrappedValue = true }
            // On macOS the field can't take the focus until it is in the window.
            .task {
                try? await Task.sleep(for: .milliseconds(50))
                if !Task.isCancelled { isFocused.wrappedValue = true }
            }
    }
}
