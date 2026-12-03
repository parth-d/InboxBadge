import Foundation

public actor InboxLister {
    private let client: GmailClient
    private var cache: [String: UnreadThread] = [:]

    public init(client: GmailClient) {
        self.client = client
    }

    public func load(limit: Int) async throws -> [MailThread] {
        let refs = try await client.inboxRefs(limit: limit)
        let unread = try await client.unreadThreadIDs()
        let missing = refs.filter { cache[$0.id] == nil }
        let fetched = try await client.metadata(for: missing)
        for (ref, meta) in zip(missing, fetched) { if let meta { cache[ref.id] = meta.thread } }
        let keep = Set(refs.map(\.id))
        cache = cache.filter { keep.contains($0.key) }
        return refs.compactMap { ref in
            cache[ref.id].map { MailThread(thread: $0, isUnread: unread.contains(ref.threadId)) }
        }
    }
}
