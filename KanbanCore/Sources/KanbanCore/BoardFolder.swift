import Foundation

/// A board on disk: a folder with one JSON file per column and per card.
///
/// Small separate files are what makes syncing through iCloud Drive work well: devices that change
/// different cards never touch the same file. If the same card is changed on two devices at once,
/// iCloud keeps both versions and the one that was modified last wins.
actor BoardFolder {
    struct Snapshot: Sendable {
        var columns: [Column] = []
        var cards: [Card] = []
        /// The ids of all files, including those that aren't downloaded yet.
        var ids: Set<UUID> = []
        /// Files iCloud still has to download.
        var pending = 0
        /// Files that aren't valid columns or cards.
        var unreadable = 0
    }

    struct Changes: Sendable {
        var columns: [Column] = []
        var cards: [Card] = []
        var deletedColumns: Set<UUID> = []
        var deletedCards: Set<UUID> = []
    }

    enum Failure: LocalizedError {
        case missing(URL)

        var errorDescription: String? {
            switch self {
            case .missing(let url): "The folder “\(url.lastPathComponent)” can't be found."
            }
        }
    }

    nonisolated let url: URL
    nonisolated let watcher: FolderWatcher

    private struct CachedFile {
        var date: Date?
        var size: Int?
        var record: any Record
    }

    /// Files read before, by path, so that a reload only reads what changed.
    private var cache: [String: CachedFile] = [:]

    init(url: URL) {
        self.url = url
        watcher = FolderWatcher(url: url)
    }

    // MARK: Finding boards

    /// Where the board belongs when someone picks `folder`: the folder itself if it is a board or empty,
    /// otherwise a "Kanban" folder inside, so that picking all of iCloud Drive doesn't litter it.
    static func subfolder(for folder: URL) throws -> String? {
        let names = try coordinate(reading: folder, presenter: nil) {
            try FileManager.default.contentsOfDirectory(atPath: $0.path)
        }
        if names.contains(Card.directory) && names.contains(Column.directory) { return nil }
        return names.allSatisfy { $0.hasPrefix(".") && !$0.hasSuffix(".icloud") } ? nil : "Kanban"
    }

    /// Creates the folder. Returns whether there was no board in it before.
    func create() throws -> Bool {
        let columns = url.appendingPathComponent(Column.directory)
        let isNew = !FileManager.default.fileExists(atPath: columns.path)
        for directory in [columns, url.appendingPathComponent(Card.directory)] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return isNew
    }

    // MARK: Reading

    func load() throws -> Snapshot {
        guard FileManager.default.fileExists(atPath: url.path) else { throw Failure.missing(url) }
        var snapshot = Snapshot()
        snapshot.columns = try read(Column.self, into: &snapshot)
        snapshot.cards = try read(Card.self, into: &snapshot)
        return snapshot
    }

    private func read<R: Record>(_ type: R.Type, into snapshot: inout Snapshot) throws -> [R] {
        let directory = url.appendingPathComponent(R.directory)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try Self.coordinate(reading: directory, presenter: watcher) {
            try FileManager.default.contentsOfDirectory(
                at: $0, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
        }

        var found: [UUID: R] = [:]
        // Extra files for a record, see below.
        var copies: [(file: URL, record: R)] = []

        for file in files {
            var name = file.lastPathComponent
            var isDownloaded = true
            // Older systems show a file that isn't downloaded as ".name.json.icloud".
            if name.hasPrefix("."), name.hasSuffix(".json.icloud") {
                name = String(name.dropFirst().dropLast(".icloud".count))
                isDownloaded = false
            }
            guard name.hasSuffix(".json"), !name.hasPrefix(".") else { continue }
            let id = UUID(uuidString: String(name.dropLast(".json".count)))
            if let id { snapshot.ids.insert(id) }

            #if canImport(Darwin)
            let status = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey,
                                                            .ubiquitousItemHasUnresolvedConflictsKey])
            if let state = status?.ubiquitousItemDownloadingStatus {
                if state == .notDownloaded { isDownloaded = false }
                if state != .current { try? FileManager.default.startDownloadingUbiquitousItem(at: file) }
            } else if !isDownloaded {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            }
            if isDownloaded, status?.ubiquitousItemHasUnresolvedConflicts == true {
                resolveConflict(type, in: file)
            }
            #endif

            guard isDownloaded else {
                snapshot.pending += 1
                // Keep showing the version that was here before the system evicted it.
                if let id, let known = cache[file.path]?.record as? R { found[id] = known }
                continue
            }
            guard let record = record(type, in: file) else {
                snapshot.unreadable += 1
                continue
            }
            if record.id == id {
                found[record.id] = record
            } else {
                copies.append((file, record))
            }
        }

        // When two devices create the same file at once, iCloud renames one to "name 2.json".
        // Merge it into the proper file, unless that one is still being downloaded.
        for (file, record) in copies {
            if let existing = found[record.id] {
                if record.modified > existing.modified {
                    try write(record)
                    found[record.id] = record
                }
            } else if snapshot.ids.contains(record.id) {
                continue
            } else {
                try write(record)
                found[record.id] = record
                snapshot.ids.insert(record.id)
            }
            try remove(file)
        }
        return Array(found.values)
    }

    /// The contents of a file, or what it last contained if it can't be read right now.
    private func record<R: Record>(_ type: R.Type, in file: URL) -> R? {
        let known = cache[file.path]
        // Through FileManager: URL caches these values.
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let date = attributes?[.modificationDate] as? Date
        let size = (attributes?[.size] as? NSNumber)?.intValue
        if let known, date != nil, known.date == date, known.size == size, let record = known.record as? R {
            return record
        }
        guard let data = try? Self.coordinate(reading: file, presenter: watcher, { try Data(contentsOf: $0) }),
              let record = try? Self.decoder.decode(type, from: data) else { return known?.record as? R }
        cache[file.path] = CachedFile(date: date, size: size, record: record)
        return record
    }

    #if canImport(Darwin)
    /// Keeps the version that was modified last of a file that changed on two devices at once.
    private func resolveConflict<R: Record>(_ type: R.Type, in file: URL) {
        guard let others = NSFileVersion.unresolvedConflictVersionsOfItem(at: file), !others.isEmpty,
              let current = record(type, in: file) else { return }
        var newest = current
        for version in others {
            // If a version can't be read, leave the conflict for later rather than losing it.
            guard let data = try? Data(contentsOf: version.url),
                  let record = try? Self.decoder.decode(type, from: data) else { return }
            if record.modified > newest.modified { newest = record }
        }
        do {
            if newest != current { try write(newest) }
            for version in others { version.isResolved = true }
            try NSFileVersion.removeOtherVersionsOfItem(at: file)
        } catch {
            // Still unresolved, so the next reload tries again.
        }
    }
    #endif

    // MARK: Writing

    func apply(_ changes: Changes) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw Failure.missing(url) }
        _ = try create()
        // Columns first, so that other devices rarely see a card before its column.
        for column in changes.columns { try write(column) }
        for card in changes.cards { try write(card) }
        for id in changes.deletedCards { try remove(file(Card.self, id)) }
        for id in changes.deletedColumns { try remove(file(Column.self, id)) }
    }

    private func file<R: Record>(_ type: R.Type, _ id: UUID) -> URL {
        url.appendingPathComponent(R.directory).appendingPathComponent(id.uuidString + ".json")
    }

    private func write<R: Record>(_ record: R) throws {
        let data = try Self.encoder.encode(record)
        try coordinate(writing: file(R.self, record.id), deleting: false) { try data.write(to: $0, options: .atomic) }
    }

    private func remove(_ file: URL) throws {
        cache[file.path] = nil
        do {
            try coordinate(writing: file, deleting: true) { try FileManager.default.removeItem(at: $0) }
        } catch CocoaError.fileNoSuchFile {
            // Another device was faster.
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    // MARK: Coordination with iCloud

    private static func coordinate<T>(reading url: URL, presenter: FolderWatcher?,
                                      _ body: (URL) throws -> T) throws -> T {
        #if canImport(Darwin)
        var result: Result<T, Error>?
        var failure: NSError?
        NSFileCoordinator(filePresenter: presenter).coordinate(readingItemAt: url, error: &failure) { url in
            result = Result { try body(url) }
        }
        guard let result else { throw failure ?? CocoaError(.fileReadUnknown) }
        return try result.get()
        #else
        return try body(url)
        #endif
    }

    private func coordinate(writing url: URL, deleting: Bool, _ body: (URL) throws -> Void) throws {
        #if canImport(Darwin)
        var result: Result<Void, Error>?
        var failure: NSError?
        NSFileCoordinator(filePresenter: watcher)
            .coordinate(writingItemAt: url, options: deleting ? .forDeleting : .forReplacing, error: &failure) { url in
                result = Result { try body(url) }
            }
        guard let result else { throw failure ?? CocoaError(.fileWriteUnknown) }
        try result.get()
        #else
        try body(url)
        #endif
    }
}
