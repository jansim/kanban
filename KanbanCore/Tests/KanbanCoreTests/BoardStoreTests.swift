import Foundation
import Testing
@testable import KanbanCore

@MainActor
final class BoardStoreTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("kanban-" + UUID().uuidString)
    var cloud: URL { root.appendingPathComponent("cloud") }

    init() throws {
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func device(_ name: String) async -> BoardStore {
        let store = BoardStore(localURL: root.appendingPathComponent(name))
        await store.openLocal()
        return store
    }

    func titles(_ store: BoardStore, _ column: Int) -> [String] {
        store.cards(in: store.columns[column].id).map(\.title)
    }

    func files(_ directory: String, in board: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: board.appendingPathComponent(directory).path)
    }

    @Test func newBoardHasColumns() async {
        let store = await device("a")
        #expect(store.phase == .ready)
        #expect(store.columns.map(\.name) == ["To Do", "Doing", "Done"])
    }

    @Test func everythingIsSaved() async throws {
        let store = await device("a")
        let id = try #require(store.addCard("  Write tests ", to: store.columns[1].id))
        store.updateCard(id) {
            $0.link = "example.com"
            $0.todos = [Todo(title: "one", isDone: true), Todo(title: "two")]
        }
        store.renameColumn(store.columns[0].id, to: "Backlog")
        await store.save()

        let again = await device("a")
        #expect(again.cards == store.cards)
        #expect(again.columns == store.columns)
        #expect(again.card(id)?.title == "Write tests")
        #expect(again.card(id)?.doneCount == 1)
    }

    @Test func changesAreSavedOnTheirOwn() async throws {
        let store = await device("a")
        store.addCard("Card", to: store.columns[0].id)
        try await Task.sleep(for: .seconds(2))
        #expect(await device("a").cards.count == 1)
    }

    @Test func blankTitlesAreIgnored() async {
        let store = await device("a")
        #expect(store.addCard("  ", to: store.columns[0].id) == nil)
        store.renameColumn(store.columns[0].id, to: " ")
        #expect(store.columns[0].name == "To Do")
    }

    @Test func movingCards() async throws {
        let store = await device("a")
        let column = store.columns[0].id
        let ids = ["a", "b", "c"].map { store.addCard($0, to: column)! }
        store.moveCard(ids[2], to: column, before: ids[0])
        #expect(titles(store, 0) == ["c", "a", "b"])
        store.moveCard(ids[2], to: column, before: ids[1])
        #expect(titles(store, 0) == ["a", "c", "b"])
        store.moveCard(ids[0], to: column)
        #expect(titles(store, 0) == ["c", "b", "a"])
        store.moveCard(ids[0], to: column, before: ids[0])
        #expect(titles(store, 0) == ["c", "b", "a"])
        store.moveCard(ids[1], to: store.columns[2].id)
        #expect(titles(store, 0) == ["c", "a"])
        #expect(titles(store, 2) == ["b"])
    }

    @Test func movingCardsNeverRunsOutOfRoom() async throws {
        let store = await device("a")
        let column = store.columns[0].id
        let ids = ["a", "b", "c"].map { store.addCard($0, to: column)! }
        // Keeps halving the gap in front of "c".
        for step in 0..<200 {
            store.moveCard(ids[step % 2], to: column, before: ids[2])
            #expect(titles(store, 0) == (step % 2 == 0 ? ["b", "a", "c"] : ["a", "b", "c"]))
        }
    }

    @Test func columns() async {
        let store = await device("a")
        let id = store.addColumn("Later")
        store.moveColumn(id, by: -3)
        #expect(store.columns.map(\.name) == ["Later", "To Do", "Doing", "Done"])
        store.moveColumn(id, by: -1)
        store.moveColumn(id, by: 1)
        #expect(store.columns.map(\.name) == ["To Do", "Later", "Doing", "Done"])
        await store.save()
        #expect(await device("a").columns == store.columns)
    }

    @Test func archiving() async throws {
        let store = await device("a")
        let id = try #require(store.addCard("Card", to: store.columns[1].id))
        store.archiveCard(id)
        #expect(titles(store, 1).isEmpty)
        #expect(store.archivedCards.map(\.id) == [id])
        store.restoreCard(id)
        #expect(titles(store, 1) == ["Card"])
        #expect(store.archivedCards.isEmpty)
    }

    @Test func deletingAColumnArchivesItsCards() async throws {
        let store = await device("a")
        let id = try #require(store.addCard("Card", to: store.columns[1].id))
        store.deleteColumn(store.columns[1].id)
        await store.save()

        let again = await device("a")
        #expect(again.columns.map(\.name) == ["To Do", "Done"])
        #expect(again.archivedCards.map(\.id) == [id])
        again.restoreCard(id)
        #expect(titles(again, 0) == ["Card"])
    }

    @Test func deletingCards() async throws {
        let store = await device("a")
        let id = try #require(store.addCard("Card", to: store.columns[0].id))
        await store.save()
        #expect(try files("cards", in: root.appendingPathComponent("a")).count == 1)
        store.deleteCard(id)
        await store.save()
        #expect(try files("cards", in: root.appendingPathComponent("a")).isEmpty)
    }

    // MARK: Syncing

    @Test func syncingTwoDevices() async throws {
        let a = await device("a"), b = await device("b")
        a.addCard("from a", to: a.columns[0].id)
        a.renameColumn(a.columns[1].id, to: "Now")
        b.addCard("from b", to: b.columns[2].id)
        #expect(try await a.connect(to: cloud) == nil)
        #expect(try await b.connect(to: cloud) == nil)
        await a.refresh()

        // The boards are merged, with the columns of the one that was there first.
        for store in [a, b] {
            #expect(store.columns.map(\.name) == ["To Do", "Now", "Done"])
            #expect(titles(store, 0) == ["from a"])
            #expect(titles(store, 2) == ["from b"])
        }

        // Changes to different cards don't get in each other's way.
        let first = try #require(a.cards(in: a.columns[0].id).first?.id)
        let second = try #require(a.cards(in: a.columns[2].id).first?.id)
        a.updateCard(first) { $0.title = "changed by a" }
        b.updateCard(second) { $0.title = "changed by b" }
        await a.refresh()
        await b.refresh()
        await a.refresh()
        #expect(a.cards == b.cards)
        #expect(Set(a.cards.map(\.title)) == ["changed by a", "changed by b"])

        a.deleteCard(first)
        await a.save()
        await b.refresh()
        #expect(b.card(first) == nil)
    }

    @Test func connectingMovesTheLocalBoardAndDisconnectingCopiesItBack() async throws {
        let store = await device("a")
        let id = try #require(store.addCard("Card", to: store.columns[0].id))
        _ = try await store.connect(to: cloud)
        #expect(store.syncFolder == cloud)
        #expect(try files("cards", in: cloud).count == 1)
        #expect(try files("cards", in: root.appendingPathComponent("a")).isEmpty)

        await store.disconnect()
        #expect(store.syncFolder == nil)
        #expect(store.card(id) != nil)
        #expect(store.columns.count == 3)
        store.deleteCard(id)
        await store.save()
        #expect(try files("cards", in: cloud).count == 1)
    }

    @Test func customColumnsComeAlongWithTheirCards() async throws {
        let a = await device("a"), b = await device("b")
        _ = try await a.connect(to: cloud)
        b.addColumn("Empty")
        b.addCard("Card", to: b.addColumn("Custom"))
        _ = try await b.connect(to: cloud)
        #expect(b.columns.map(\.name) == ["To Do", "Doing", "Done", "Custom"])
        #expect(titles(b, 3) == ["Card"])
    }

    @Test func pickingAFolderWithOtherFilesUsesASubfolder() async throws {
        try Data().write(to: cloud.appendingPathComponent("Taxes.pdf"))
        let a = await device("a"), b = await device("b")
        #expect(try await a.connect(to: cloud) == "Kanban")
        a.addCard("Card", to: a.columns[0].id)
        await a.save()
        // Picking the outer or the inner folder leads to the same board.
        #expect(try await b.connect(to: cloud.appendingPathComponent("Kanban")) == nil)
        #expect(titles(b, 0) == ["Card"])
    }

    @Test func missingFolderKeepsTheBoardOnScreen() async throws {
        let store = await device("a")
        store.addCard("Card", to: store.columns[0].id)
        _ = try await store.connect(to: cloud)
        try FileManager.default.removeItem(at: cloud)
        await store.refresh()
        #expect(store.problem != nil)
        #expect(store.cards.count == 1)

        let other = BoardStore(localURL: root.appendingPathComponent("b"))
        await other.openSynced(cloud)
        #expect(other.phase != .ready)
        #expect(!FileManager.default.fileExists(atPath: cloud.path))

        // Giving up on the folder starts over with a usable board.
        let again = BoardStore(localURL: root.appendingPathComponent("a"))
        await again.openSynced(cloud)
        await again.disconnect()
        #expect(again.phase == .ready)
        #expect(again.columns.count == 3)
    }

    @Test func duplicatesFromICloudAreMerged() async throws {
        let store = await device("a")
        let id = try #require(store.addCard("old", to: store.columns[0].id))
        _ = try await store.connect(to: cloud)

        let cards = cloud.appendingPathComponent("cards")
        let file = cards.appendingPathComponent(id.uuidString + ".json")
        let newer = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: "\"old\"", with: "\"new\"")
            .replacingOccurrences(of: #""modified" : "20"#, with: #""modified" : "21"#)
        try Data(newer.utf8).write(to: cards.appendingPathComponent(id.uuidString + " 2.json"))
        await store.refresh()
        #expect(store.cards.map(\.title) == ["new"])
        #expect(try files("cards", in: cloud) == [id.uuidString + ".json"])
    }

    @Test func undownloadedAndBrokenFilesAreLeftAlone() async throws {
        let store = await device("a")
        _ = try await store.connect(to: cloud)
        let cards = cloud.appendingPathComponent("cards")
        try Data().write(to: cards.appendingPathComponent(".\(UUID().uuidString).json.icloud"))
        try Data("nope".utf8).write(to: cards.appendingPathComponent(UUID().uuidString + ".json"))
        await store.refresh()
        #expect(store.pendingDownloads == 1)
        #expect(store.problem != nil)
        #expect(try files("cards", in: cloud).count == 2)
    }

    @Test func cardsWithoutTheirColumnShowUpInTheFirst() async throws {
        let a = await device("a"), b = await device("b")
        _ = try await a.connect(to: cloud)
        _ = try await b.connect(to: cloud)
        b.addCard("Card", to: b.columns[1].id)
        a.deleteColumn(a.columns[1].id)
        await b.save()
        await a.refresh()
        #expect(a.columns.count == 2)
        #expect(titles(a, 0) == ["Card"])
    }

    // MARK: Links

    @Test(arguments: [
        ("example.com/a", "https://example.com/a"), (" http://a.b ", "http://a.b"),
        ("obsidian://open?vault=x", "obsidian://open?vault=x"), ("mailto:a@b.c", "mailto:a@b.c"),
        ("", nil), ("not a link.", nil), ("word", nil),
    ] as [(String, String?)])
    func links(text: String, url: String?) {
        #expect(Card(columnID: UUID(), title: "", link: text, position: 0).url?.absoluteString == url)
    }
}
