import Foundation

/// Something stored as one JSON file, named after its id.
protocol Record: Codable, Hashable, Sendable {
    /// The subfolder of the board that holds these files.
    static var directory: String { get }
    var id: UUID { get }
    var modified: Date { get }
}

public struct Column: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    /// Columns are sorted by position; the values themselves mean nothing.
    public var position: Double
    public var modified: Date

    public init(id: UUID = UUID(), name: String, position: Double, modified: Date = .now) {
        self.id = id
        self.name = name
        self.position = position
        self.modified = modified.wholeSeconds
    }

    /// The columns of a new board. Their ids are fixed and they count as very old, so that two devices
    /// starting the same board don't end up with each of them twice, and any rename wins over them.
    static let defaults: [Column] = [
        ("6B616E62-616E-4000-8000-000000000001", "To Do"),
        ("6B616E62-616E-4000-8000-000000000002", "Doing"),
        ("6B616E62-616E-4000-8000-000000000003", "Done"),
    ].enumerated().map { index, column in
        Column(id: UUID(uuidString: column.0)!, name: column.1, position: Double(index),
               modified: Date(timeIntervalSince1970: 0))
    }
}

public struct Todo: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var isDone: Bool

    public init(id: UUID = UUID(), title: String, isDone: Bool = false) {
        self.id = id
        self.title = title
        self.isDone = isDone
    }
}

public struct Card: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var columnID: UUID
    public var title: String
    /// The link as it was typed; see `url`.
    public var link: String?
    public var todos: [Todo]
    public var position: Double
    public var created: Date
    public var modified: Date
    /// When the card was archived, or nil while it is on the board.
    public var archived: Date?

    public init(id: UUID = UUID(), columnID: UUID, title: String, link: String? = nil, todos: [Todo] = [],
                position: Double, created: Date = .now, archived: Date? = nil) {
        self.id = id
        self.columnID = columnID
        self.title = title
        self.link = link
        self.todos = todos
        self.position = position
        self.created = created.wholeSeconds
        self.modified = created.wholeSeconds
        self.archived = archived?.wholeSeconds
    }

    public var doneCount: Int { todos.count(where: \.isDone) }

    /// The link to open. "example.com" works without its "https://"; text that isn't a link gives nil.
    public var url: URL? {
        guard let text = link?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !text.contains(where: \.isWhitespace) else { return nil }
        if text.contains("://") || text.lowercased().hasPrefix("mailto:") { return URL(string: text) }
        return text.contains(".") ? URL(string: "https://" + text) : nil
    }
}

extension Column: Record {
    static var directory: String { "columns" }
}

extension Card: Record {
    static var directory: String { "cards" }
}

extension Date {
    /// Files store whole seconds; doing the same in memory keeps both comparable.
    var wholeSeconds: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down)) }
}
