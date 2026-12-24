import Foundation
import Observation

/// The board shown in the app. Changes apply immediately and are saved a moment later;
/// changes from other devices are merged in while `resume()`d.
@MainActor
@Observable
public final class BoardStore {
    public enum Phase: Equatable {
        case loading
        case ready
        /// The board can't be opened, e.g. because its folder was deleted.
        case unavailable(String)
    }

    public private(set) var phase = Phase.loading
    public private(set) var columns: [Column] = []
    /// All cards, including archived ones. See `cards(in:)` and `archivedCards`.
    public private(set) var cards: [Card] = []
    /// The folder the board is synced through, or nil while it is only on this device.
    public private(set) var syncFolder: URL?
    /// Cards and columns iCloud is still downloading.
    public private(set) var pendingDownloads = 0
    /// What went wrong while saving or loading, until it works again.
    public private(set) var problem: String?

    @ObservationIgnored private let localURL: URL
    @ObservationIgnored private var folder: BoardFolder?

    /// Changed since the last save. Ids that aren't on the board anymore were deleted.
    @ObservationIgnored private var changedColumns: Set<UUID> = []
    @ObservationIgnored private var changedCards: Set<UUID> = []
    /// Counts changes, to notice those made while loading.
    @ObservationIgnored private var revision = 0

    @ObservationIgnored private var lastOperation: Task<Void, Never>?
    @ObservationIgnored private var saveTimer: Task<Void, Never>?
    @ObservationIgnored private var refreshTimer: Task<Void, Never>?
    @ObservationIgnored private var isActive = false

    /// - Parameter localURL: where the board is kept while it isn't synced.
    public init(localURL: URL) {
        self.localURL = localURL
    }

    // MARK: Opening

    /// Opens the board on this device, starting a new one if there is none.
    public func openLocal() async {
        await enqueue { await self.openLocalBoard() }
    }

    private func openLocalBoard() async {
        let folder = BoardFolder(url: localURL)
        do {
            try await folder.create()
            var snapshot = try await folder.load()
            if snapshot.isEmpty {
                try await folder.apply(.init(columns: Column.defaults))
                snapshot = try await folder.load()
            }
            use(folder, snapshot, isSynced: false)
        } catch {
            phase = .unavailable(error.localizedDescription)
        }
    }

    /// Opens the synced board in `url`, as returned by an earlier `connect(to:)`.
    public func openSynced(_ url: URL) async {
        await enqueue {
            let folder = BoardFolder(url: url)
            do {
                self.use(folder, try await folder.load(), isSynced: true)
            } catch {
                self.phase = .unavailable(error.localizedDescription)
            }
        }
    }

    public func showUnavailable(_ message: String) {
        phase = .unavailable(message)
    }

    /// Syncs through a folder from now on. A board that is already in there is opened, with the cards that
    /// were only on this device added to it; otherwise this board moves there.
    /// - Returns: the name of the folder inside `picked` that holds the board, if it isn't `picked` itself.
    public func connect(to picked: URL) async throws -> String? {
        let subfolder = try await Task.detached { try BoardFolder.subfolder(for: picked) }.value
        let url = subfolder.map { picked.appendingPathComponent($0, isDirectory: true) } ?? picked
        var result: Result<Void, Error> = .success(())
        await enqueue {
            do { try await self.move(to: url) } catch { result = .failure(error) }
        }
        try result.get()
        return subfolder
    }

    private func move(to url: URL) async throws {
        guard url.standardizedFileURL != folder?.url.standardizedFileURL else { return }
        try await writeChanges()
        let target = BoardFolder(url: url)
        try await target.create()
        let existing = try await target.load()
        let isNew = existing.isEmpty

        let local = syncFolder == nil && phase == .ready ? folder : nil
        let localRevision = revision
        var changes = BoardFolder.Changes()
        if local != nil {
            let known = Dictionary(existing.cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            changes.cards = cards.filter { card in
                if let other = known[card.id] { return card.modified > other.modified }
                return !existing.ids.contains(card.id)
            }
            let used = Set(changes.cards.filter { $0.archived == nil }.map(\.columnID))
            changes.columns = columns.filter { isNew || used.contains($0.id) && !existing.ids.contains($0.id) }
        } else if isNew {
            changes.columns = Column.defaults
        }
        try await target.apply(changes)
        let snapshot = try await target.load()

        if let local, revision == localRevision {
            // Everything has moved. Leftovers would come back if this device stopped syncing.
            try? await local.apply(.init(deletedColumns: Set(columns.map(\.id)), deletedCards: Set(cards.map(\.id))))
        }
        // Changes made during the move are still marked as changed, and saved to the new folder.
        use(target, snapshot, isSynced: true)
    }

    /// Keeps the board on this device only from now on, starting with a copy of the synced one.
    public func disconnect() async {
        await enqueue {
            guard self.syncFolder != nil, self.phase == .ready else { return await self.openLocalBoard() }
            do {
                try await self.writeChanges()
                let local = BoardFolder(url: self.localURL)
                try await local.create()
                let old = try await local.load().ids
                let columnIDs = Set(self.columns.map(\.id)), cardIDs = Set(self.cards.map(\.id))
                try await local.apply(.init(columns: self.columns, cards: self.cards,
                                            deletedColumns: old.subtracting(columnIDs),
                                            deletedCards: old.subtracting(cardIDs)))
                self.use(local, try await local.load(), isSynced: false)
            } catch {
                self.problem = error.localizedDescription
            }
        }
    }

    private func use(_ folder: BoardFolder, _ snapshot: BoardFolder.Snapshot, isSynced: Bool) {
        self.folder?.watcher.stop()
        self.folder = folder
        syncFolder = isSynced ? folder.url : nil
        show(snapshot)
        phase = .ready
        if isActive { watch() }
    }

    // MARK: Syncing

    /// Starts following changes from other devices. Call when the app becomes active.
    public func resume() {
        isActive = true
        watch()
    }

    /// Saves and stops following changes. Call when the app goes to the background.
    public func suspend() async {
        isActive = false
        refreshTimer?.cancel()
        folder?.watcher.stop()
        await save()
    }

    private func watch() {
        refreshTimer?.cancel()
        guard syncFolder != nil, let folder else { return }
        folder.watcher.start { [weak self] in
            Task { @MainActor in self?.refreshSoon() }
        }
        refreshSoon(after: .zero)
    }

    /// Refreshes shortly, and from then on regularly: iCloud doesn't announce every change.
    private func refreshSoon(after delay: Duration = .milliseconds(300)) {
        guard isActive else { return }
        refreshTimer?.cancel()
        refreshTimer = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            // Not cancelled along with the timer, which a change from iCloud restarts.
            await Task { await self.refresh() }.value
            guard !Task.isCancelled else { return }
            self.refreshSoon(after: .seconds(self.pendingDownloads > 0 ? 2 : 15))
        }
    }

    /// Saves changes, then loads those made elsewhere.
    public func refresh() async {
        await enqueue {
            guard let folder = self.folder, self.phase == .ready else { return }
            do {
                try await self.writeChanges()
                let revision = self.revision
                let snapshot = try await folder.load()
                // Changed in the meantime: the snapshot is outdated, the next refresh gets it.
                guard revision == self.revision else { return }
                self.show(snapshot)
            } catch {
                self.problem = error.localizedDescription
            }
        }
    }

    private func show(_ snapshot: BoardFolder.Snapshot) {
        var newColumns = snapshot.columns
        var newCards = snapshot.cards
        // Not saved yet.
        newColumns.removeAll { changedColumns.contains($0.id) }
        newColumns += columns.filter { changedColumns.contains($0.id) }
        newCards.removeAll { changedCards.contains($0.id) }
        newCards += cards.filter { changedCards.contains($0.id) }
        newColumns.sort { ($0.position, $0.id.uuidString) < ($1.position, $1.id.uuidString) }
        newCards.sort { ($0.position, $0.id.uuidString) < ($1.position, $1.id.uuidString) }

        if columns != newColumns { columns = newColumns }
        if cards != newCards { cards = newCards }
        if pendingDownloads != snapshot.pending { pendingDownloads = snapshot.pending }
        let problem = snapshot.unreadable == 0 ? nil
            : "\(snapshot.unreadable) file(s) in the board's folder can't be read."
        if self.problem != problem { self.problem = problem }
    }

    /// Saves changes right away.
    public func save() async {
        await enqueue {
            do { try await self.writeChanges() } catch { self.problem = error.localizedDescription }
        }
    }

    private func writeChanges() async throws {
        saveTimer?.cancel()
        guard let folder, !changedColumns.isEmpty || !changedCards.isEmpty else { return }
        let columnIDs = changedColumns, cardIDs = changedCards
        var changes = BoardFolder.Changes()
        changes.columns = columns.filter { columnIDs.contains($0.id) }
        changes.cards = cards.filter { cardIDs.contains($0.id) }
        changes.deletedColumns = columnIDs.subtracting(changes.columns.map(\.id))
        changes.deletedCards = cardIDs.subtracting(changes.cards.map(\.id))
        changedColumns = []
        changedCards = []
        do {
            try await folder.apply(changes)
        } catch {
            changedColumns.formUnion(columnIDs)
            changedCards.formUnion(cardIDs)
            throw error
        }
    }

    /// Runs operations on the folder one after the other.
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = lastOperation
        let task = Task {
            await previous?.value
            await operation()
        }
        lastOperation = task
        await task.value
    }

    private func changed() {
        revision += 1
        saveTimer?.cancel()
        saveTimer = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await Task { await self.save() }.value
        }
    }

    // MARK: Columns

    @discardableResult
    public func addColumn(_ name: String) -> UUID {
        let column = Column(name: name, position: (columns.last?.position ?? -1) + 1)
        columns.append(column)
        changedColumns.insert(column.id)
        changed()
        return column.id
    }

    public func renameColumn(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        updateColumn(id) { $0.name = name }
    }

    /// Moves a column to the left (negative) or right by a number of places.
    public func moveColumn(_ id: UUID, by offset: Int) {
        guard let index = columns.firstIndex(where: { $0.id == id }),
              columns.indices.contains(index + offset) else { return }
        var order = columns.map(\.id)
        order.insert(order.remove(at: index), at: index + offset)
        for (position, id) in order.enumerated() {
            updateColumn(id) { $0.position = Double(position) }
        }
        columns.sort { $0.position < $1.position }
    }

    /// Deletes a column and archives its cards.
    public func deleteColumn(_ id: UUID) {
        guard columns.contains(where: { $0.id == id }) else { return }
        archiveCards(in: id)
        columns.removeAll { $0.id == id }
        changedColumns.insert(id)
        changed()
    }

    private func updateColumn(_ id: UUID, _ change: (inout Column) -> Void) {
        guard let index = columns.firstIndex(where: { $0.id == id }) else { return }
        var column = columns[index]
        change(&column)
        guard column != columns[index] else { return }
        column.modified = max(column.modified, Date.now.wholeSeconds)
        columns[index] = column
        changedColumns.insert(id)
        changed()
    }

    // MARK: Cards

    public func card(_ id: UUID) -> Card? {
        cards.first { $0.id == id }
    }

    /// The column a card is shown in. Cards whose column is gone (deleted on another device while the card was
    /// added, say) or isn't downloaded yet show up in the first one.
    public func columnID(of card: Card) -> UUID? {
        columns.contains { $0.id == card.columnID } ? card.columnID : columns.first?.id
    }

    public func cards(in columnID: UUID) -> [Card] {
        cards.filter { $0.archived == nil && self.columnID(of: $0) == columnID }
    }

    /// Archived cards, the latest first.
    public var archivedCards: [Card] {
        cards.filter { $0.archived != nil }.sorted { $0.archived! > $1.archived! }
    }

    /// Adds a card at the end of a column. Does nothing for a blank title.
    @discardableResult
    public func addCard(_ title: String, to columnID: UUID) -> UUID? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let card = Card(columnID: columnID, title: title,
                        position: (cards(in: columnID).last?.position ?? -1) + 1)
        cards.append(card)
        changedCards.insert(card.id)
        sortCards()
        changed()
        return card.id
    }

    public func updateCard(_ id: UUID, _ change: (inout Card) -> Void) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        var card = cards[index]
        change(&card)
        guard card != cards[index] else { return }
        card.modified = max(card.modified, Date.now.wholeSeconds)
        cards[index] = card
        changedCards.insert(id)
        changed()
    }

    /// Moves a card in front of another one, or to the end of the column.
    public func moveCard(_ id: UUID, to columnID: UUID, before next: UUID? = nil) {
        guard id != next, card(id) != nil else { return }
        let others = cards(in: columnID).filter { $0.id != id }
        let index = next.flatMap { next in others.firstIndex { $0.id == next } } ?? others.count
        let lower = index > 0 ? others[index - 1].position : nil
        let upper = index < others.count ? others[index].position : nil

        let position: Double
        switch (lower, upper) {
        case (nil, nil): position = 0
        case (let lower?, nil): position = lower + 1
        case (nil, let upper?): position = upper - 1
        case (let lower?, let upper?):
            if upper - lower > 1e-6 {
                position = (lower + upper) / 2
            } else {
                // No room in between, so number the whole column anew.
                for (offset, other) in others.enumerated() {
                    updateCard(other.id) { $0.position = Double(offset < index ? offset : offset + 1) }
                }
                position = Double(index)
            }
        }
        updateCard(id) {
            $0.columnID = columnID
            $0.position = position
        }
        sortCards()
    }

    public func archiveCard(_ id: UUID) {
        updateCard(id) { $0.archived = Date.now.wholeSeconds }
    }

    public func archiveCards(in columnID: UUID) {
        for card in cards(in: columnID) { archiveCard(card.id) }
    }

    /// Puts an archived card back at the end of its column, or of the first one if that is gone.
    public func restoreCard(_ id: UUID) {
        guard let card = card(id), let columnID = columnID(of: card) else { return }
        moveCard(id, to: columnID)
        updateCard(id) { $0.archived = nil }
    }

    public func deleteCard(_ id: UUID) {
        guard card(id) != nil else { return }
        cards.removeAll { $0.id == id }
        changedCards.insert(id)
        changed()
    }

    private func sortCards() {
        cards.sort { ($0.position, $0.id.uuidString) < ($1.position, $1.id.uuidString) }
    }
}
