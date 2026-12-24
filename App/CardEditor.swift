import KanbanCore
import SwiftUI

/// Edits a card in place: changes are saved as they are made.
struct CardEditor: View {
    let id: UUID

    @Environment(BoardStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var newTodo = ""
    @State private var isConfirmingDelete = false
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case title, link, newTodo, todo(UUID)
    }

    var body: some View {
        NavigationStack {
            // Gone if another device deleted it meanwhile.
            if let card = store.card(id) {
                form(card)
            } else {
                ContentUnavailableView("This card was deleted.", systemImage: "trash")
                    .toolbar { doneButton }
            }
        }
        #if os(macOS)
        .frame(width: 460, height: 520)
        #endif
    }

    private func form(_ card: Card) -> some View {
        Form {
            Section {
                TextField("Title", text: title, axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .labelsHidden()
                    .lineLimit(1...6)
                    .focused($focus, equals: .title)
                Picker("Column", selection: column) {
                    ForEach(store.columns) { Text($0.name).tag(Optional($0.id)) }
                }
                HStack {
                    TextField("Link", text: link, prompt: Text("Add a link"))
                        .labelsHidden()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .focused($focus, equals: .link)
                    if let url = card.url {
                        Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                            .buttonStyle(.borderless)
                            .help(url.absoluteString)
                            .accessibilityLabel("Open link")
                    }
                }
            }

            Section {
                ForEach(card.todos) { todo in row(todo) }
                    .onDelete { offsets in store.updateCard(id) { $0.todos.remove(atOffsets: offsets) } }
                    .onMove { from, to in store.updateCard(id) { $0.todos.move(fromOffsets: from, toOffset: to) } }
                HStack {
                    Image(systemName: "plus.circle").foregroundStyle(.secondary)
                    TextField("New to-do", text: $newTodo, prompt: Text("Add a to-do"))
                        .labelsHidden()
                        .focused($focus, equals: .newTodo)
                        .onSubmit { if addTodo() { focus = .newTodo } }
                }
            } header: {
                HStack {
                    Text("To-dos")
                    Spacer()
                    if !card.todos.isEmpty { Text("\(card.doneCount)/\(card.todos.count)").monospacedDigit() }
                }
            }

            Section {
                HStack {
                    #if os(macOS)
                    archiveButton
                    Spacer()
                    #endif
                    Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                        .foregroundStyle(.red)
                        .confirmationDialog("Delete this card?", isPresented: $isConfirmingDelete,
                                            titleVisibility: .visible) {
                            Button("Delete Card", role: .destructive) {
                                dismiss()
                                withAnimation { store.deleteCard(id) }
                            }
                        } message: {
                            Text("This can't be undone. Archive it to keep it.")
                        }
                }
                .buttonStyle(.borderless)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Card")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .toolbar {
            doneButton
            #if os(iOS)
            // Always in reach, however long the list of to-dos.
            ToolbarItem(placement: .topBarLeading) { archiveButton }
            #endif
        }
        // A to-do that was typed but not submitted shouldn't get lost.
        .onDisappear { addTodo() }
    }

    private var archiveButton: some View {
        Button("Archive", systemImage: "archivebox") {
            dismiss()
            withAnimation { store.archiveCard(id) }
        }
        .accessibilityIdentifier("archive-card")
    }

    private var doneButton: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() }
        }
    }

    private func row(_ todo: Todo) -> some View {
        HStack {
            Button {
                update(todo) { $0.isDone.toggle() }
            } label: {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(todo.isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(todo.title)
            .accessibilityValue(todo.isDone ? "Done" : "Not done")
            TextField("To-do", text: Binding {
                todo.title
            } set: { title in
                update(todo) { $0.title = title }
            })
            .labelsHidden()
            .strikethrough(todo.isDone)
            .foregroundStyle(todo.isDone ? .secondary : .primary)
            .focused($focus, equals: .todo(todo.id))
            .onSubmit { focus = .newTodo }
            #if os(macOS)
            Button("Delete To-do", systemImage: "xmark") { remove(todo) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
            #endif
        }
    }

    // MARK: Changes

    private var title: Binding<String> {
        Binding {
            store.card(id)?.title ?? ""
        } set: { title in
            // Return ends editing rather than adding a line.
            if title.contains("\n") { focus = nil }
            store.updateCard(id) { $0.title = title.replacingOccurrences(of: "\n", with: "") }
        }
    }

    private var link: Binding<String> {
        Binding {
            store.card(id)?.link ?? ""
        } set: { link in
            store.updateCard(id) { $0.link = link.isEmpty ? nil : link }
        }
    }

    private var column: Binding<UUID?> {
        Binding {
            store.card(id).flatMap(store.columnID(of:))
        } set: { column in
            guard let column, column != store.card(id).flatMap(store.columnID(of:)) else { return }
            withAnimation { store.moveCard(id, to: column) }
        }
    }

    private func update(_ todo: Todo, _ change: (inout Todo) -> Void) {
        store.updateCard(id) { card in
            guard let index = card.todos.firstIndex(where: { $0.id == todo.id }) else { return }
            change(&card.todos[index])
        }
    }

    private func remove(_ todo: Todo) {
        store.updateCard(id) { $0.todos.removeAll { $0.id == todo.id } }
    }

    @discardableResult private func addTodo() -> Bool {
        let title = newTodo.trimmingCharacters(in: .whitespaces)
        newTodo = ""
        guard !title.isEmpty else { return false }
        store.updateCard(id) { $0.todos.append(Todo(title: title)) }
        return true
    }
}
