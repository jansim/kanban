import Foundation

#if canImport(Darwin)
/// Hears about changes that iCloud (or another app) makes in a folder.
final class FolderWatcher: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let lock = NSLock()
    private var onChange: (@Sendable () -> Void)?

    init(url: URL) {
        presentedItemURL = url
    }

    func start(_ onChange: @escaping @Sendable () -> Void) {
        let isStarted = lock.withLock {
            defer { self.onChange = onChange }
            return self.onChange != nil
        }
        if !isStarted { NSFileCoordinator.addFilePresenter(self) }
    }

    /// Must be called before the app is suspended, or it could block other apps' access to the folder.
    func stop() {
        let isStarted = lock.withLock {
            defer { onChange = nil }
            return onChange != nil
        }
        if isStarted { NSFileCoordinator.removeFilePresenter(self) }
    }

    private func changed() {
        lock.withLock { onChange }?()
    }

    func presentedItemDidChange() { changed() }
    func presentedSubitemDidAppear(at url: URL) { changed() }
    func presentedSubitemDidChange(at url: URL) { changed() }
}
#else
/// There is no iCloud here; this lets the core build and its tests run on Linux.
final class FolderWatcher: Sendable {
    init(url: URL) {}
    func start(_ onChange: @escaping @Sendable () -> Void) {}
    func stop() {}
}
#endif
