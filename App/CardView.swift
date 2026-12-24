import CoreTransferable
import KanbanCore
import SwiftUI
import UniformTypeIdentifiers

/// What is dragged: just the card's id, so cards can only be dropped on this app's board.
struct CardReference: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "io.simson.kanban.card"))
    }
}

/// A card that opens on click, and can be dragged and dropped on to insert another one above it.
struct DraggableCard: View {
    let card: Card
    let columnID: UUID

    @Environment(BoardStore.self) private var store
    @Environment(Presentation.self) private var presentation
    @Environment(\.openURL) private var openURL
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 8) {
            if isTargeted { DropLine() }
            CardView(card: card)
                .onTapGesture { open() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open() }
                .accessibilityActions {
                    if let url = card.url { Button("Open Link") { openURL(url) } }
                }
                .contextMenu { menu }
                .draggable(CardReference(id: card.id)) {
                    CardView(card: card).frame(width: 274)
                }
        }
        .dropDestination(for: CardReference.self) { references, _ in
            withAnimation(.snappy) {
                for reference in references { store.moveCard(reference.id, to: columnID, before: card.id) }
            }
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private var accessibilityLabel: String {
        let title = card.title.isEmpty ? "Untitled" : card.title
        return card.todos.isEmpty ? title : "\(title), \(card.doneCount) of \(card.todos.count) to-dos done"
    }

    private func open() {
        presentation.composingColumn = nil
        presentation.sheet = .card(card.id)
    }

    @ViewBuilder private var menu: some View {
        if let url = card.url {
            Link(destination: url) { Label("Open Link", systemImage: "link") }
        }
        Menu {
            ForEach(store.columns.filter { $0.id != columnID }) { column in
                Button(column.name) {
                    withAnimation(.snappy) { store.moveCard(card.id, to: column.id) }
                }
            }
        } label: {
            Label("Move To", systemImage: "arrow.right")
        }
        Button("Archive", systemImage: "archivebox") {
            withAnimation(.snappy) { store.archiveCard(card.id) }
        }
    }
}

struct CardView: View {
    let card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.title.isEmpty ? "Untitled" : card.title)
                .foregroundStyle(card.title.isEmpty ? .secondary : .primary)
                .lineLimit(6)
            if card.url != nil || !card.todos.isEmpty {
                HStack(spacing: 10) {
                    if !card.todos.isEmpty {
                        let isDone = card.doneCount == card.todos.count
                        Label("\(card.doneCount)/\(card.todos.count)",
                              systemImage: isDone ? "checkmark.circle.fill" : "checklist")
                            .foregroundStyle(isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    // Off to the side, so that clicking the middle of the card opens the card.
                    if let url = card.url {
                        Link(destination: url) {
                            Label(url.host() ?? "Link", systemImage: "link").lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .frame(maxWidth: 120, alignment: .trailing)
                    }
                }
                .font(.caption)
                .labelStyle(CompactLabelStyle())
            }
        }
        .cardBackground()
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

/// Shows where a dragged card will go.
struct DropLine: View {
    var body: some View {
        Capsule().fill(.tint).frame(height: 3)
    }
}

extension View {
    func cardBackground() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.cardFill)
                    .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
            }
            .contentShape(.rect(cornerRadius: 10))
            #if os(iOS)
            .contentShape([.dragPreview, .contextMenuPreview], .rect(cornerRadius: 10))
            #endif
    }
}

private extension Color {
    #if os(macOS)
    static let cardFill = Color(nsColor: .controlBackgroundColor)
    #else
    static let cardFill = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .tertiarySystemBackground : .systemBackground
    })
    #endif
}
