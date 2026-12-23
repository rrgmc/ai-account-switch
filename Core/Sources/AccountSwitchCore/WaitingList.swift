/// The links that aren't delivered yet, oldest first. They are kept in memory only.
public struct WaitingList: Sendable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public let id: Int
        /// The link as it arrived, including our own prefix.
        public let link: RawLink
    }

    public private(set) var entries: [Entry] = []
    private var lastID = 0

    public init() {}

    /// Nil when an exact copy of the link is already waiting.
    public mutating func add(_ link: RawLink) -> Entry? {
        guard !entries.contains(where: { $0.link == link }) else { return nil }
        lastID += 1
        let entry = Entry(id: lastID, link: link)
        entries.append(entry)
        return entry
    }

    public mutating func remove(_ id: Entry.ID) {
        entries.removeAll { $0.id == id }
    }
}
