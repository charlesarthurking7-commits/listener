/// The recordings waiting to be imported, the one being imported and the ones that
/// failed. One runs at a time, oldest first. An import that finishes or is cancelled
/// leaves the queue; a failed one stays, with the reason, until it is dismissed.
///
/// Imports can be put on hold, as they are while a call runs: nothing starts, and the
/// one that was running goes back to wait its turn again.
public struct ImportQueue: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case waiting
        case running(ImportStage)
        case failed(String)
    }

    public struct Item: Sendable, Equatable, Identifiable {
        public let id: Int
        public var source: ImportSource
        /// The file's name or the link at first, then the video's title.
        public var title: String
        public var state: State
        /// Its transcript is saved, so it is among the recordings and no longer here.
        /// Only its summary is still to come.
        public internal(set) var isSaved = false
    }

    private var items: [Item] = []
    private var lastID = 0

    public init() {}

    /// What the list shows: every import but one whose transcript is already saved.
    public var rows: [Item] {
        items.filter { !$0.isSaved }
    }

    public var isEmpty: Bool { items.isEmpty }

    public var running: Item? {
        items.first { item in
            if case .running = item.state {
                return true
            }
            return false
        }
    }

    @discardableResult
    public mutating func add(_ source: ImportSource) -> Int {
        lastID += 1
        items.append(Item(id: lastID, source: source, title: source.name, state: .waiting))
        return lastID
    }

    /// Marks the oldest waiting import as running and returns it, unless one is running
    /// already or imports are on hold.
    public mutating func startNext(onHold: Bool = false) -> Item? {
        guard !onHold, running == nil, let index = items.firstIndex(where: { $0.state == .waiting }) else {
            return nil
        }
        items[index].state = .running(.preparing)
        return items[index]
    }

    public mutating func apply(_ update: ImportUpdate, to id: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .running = items[index].state else {
            return
        }
        switch update {
        case .stage(let stage): items[index].state = .running(stage)
        case .title(let title): items[index].title = title
        case .saved: items[index].isSaved = true
        }
    }

    /// The running import goes back to waiting, to start again from the beginning. One whose
    /// transcript was saved meanwhile leaves instead: running it again would save a second copy.
    public mutating func requeue(_ id: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .running = items[index].state else {
            return
        }
        guard !items[index].isSaved else {
            items.remove(at: index)
            return
        }
        items[index].state = .waiting
    }

    public mutating func fail(_ id: Int, reason: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return
        }
        items[index].state = .failed(reason)
        items[index].isSaved = false
    }

    /// Takes an import out: one that finished, was cancelled or has been read.
    public mutating func remove(_ id: Int) {
        items.removeAll { $0.id == id }
    }
}
