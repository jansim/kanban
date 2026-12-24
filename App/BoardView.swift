import KanbanCore
import SwiftUI

struct BoardView: View {
    @Environment(BoardStore.self) private var store
    @Environment(Presentation.self) private var presentation

    var body: some View {
        if store.columns.isEmpty {
            ContentUnavailableView {
                Label("No Columns", systemImage: "rectangle.split.3x1")
            } actions: {
                Button("New Column") { presentation.addColumn(to: store) }
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(store.columns) { column in
                            ColumnView(column: column)
                                .frame(width: 290)
                                .id(column.id)
                        }
                    }
                    .scrollTargetLayout()
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .contentMargins(12, for: .scrollContent)
                #if os(iOS)
                .scrollTargetBehavior(.viewAligned)
                #endif
                .onChange(of: presentation.renamingColumn) { _, id in scroll(proxy, to: id) }
                .onChange(of: presentation.composingColumn) { _, id in scroll(proxy, to: id) }
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to id: UUID?) {
        guard let id else { return }
        withAnimation { proxy.scrollTo(id) }
    }
}
