import Foundation

/// Remembers the folder picked for syncing, along with the permission to open it.
enum SyncFolder {
    private static let bookmarkKey = "syncFolderBookmark"
    private static let subfolderKey = "syncFolderSubfolder"

    /// Where the board is kept on this device. UI tests start with a fresh one each time.
    static let localBoard: URL = {
        if isTesting {
            return FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        }
        return URL.applicationSupportDirectory.appendingPathComponent("Kanban", isDirectory: true)
    }()

    private static let isTesting = ProcessInfo.processInfo.environment["KANBAN_TEMPORARY_BOARD"] != nil

    static var isSet: Bool {
        !isTesting && UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    /// - Parameter bookmark: of the folder that was picked, made while it could be accessed.
    static func save(_ bookmark: Data, subfolder: String?) {
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        UserDefaults.standard.set(subfolder, forKey: subfolderKey)
    }

    /// The board's folder, which stays accessible until the app quits.
    static func resolve() throws -> URL {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var isStale = false
        let picked = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        _ = picked.startAccessingSecurityScopedResource()
        let subfolder = UserDefaults.standard.string(forKey: subfolderKey)
        if isStale, let bookmark = try? picked.bookmarkData() { save(bookmark, subfolder: subfolder) }
        return subfolder.map { picked.appendingPathComponent($0, isDirectory: true) } ?? picked
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: subfolderKey)
    }
}
