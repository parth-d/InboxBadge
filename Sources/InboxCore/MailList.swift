import Foundation

public struct ListedThread: Equatable, Sendable, Identifiable {
    public let email: String
    public let thread: UnreadThread

    public init(email: String, thread: UnreadThread) {
        self.email = email
        self.thread = thread
    }

    public static func makeID(email: String, threadId: String) -> String { "\(email)\u{1F}\(threadId)" }

    public var id: String { Self.makeID(email: email, threadId: thread.id) }
}

public enum MailList {
    public static func unified(_ accounts: [(email: String, threads: [UnreadThread])]) -> [ListedThread] {
        var all: [(order: Int, item: ListedThread)] = []
        for account in accounts {
            for thread in account.threads { all.append((all.count, ListedThread(email: account.email, thread: thread))) }
        }
        return all.sorted { a, b in
            switch (a.item.thread.date, b.item.thread.date) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.order < b.order
            }
        }.map(\.item)
    }

    public static func visible(_ accounts: [(email: String, threads: [UnreadThread])], only email: String?, query: String) -> [ListedThread] {
        filter(unified(accounts.filter { email == nil || $0.email == email }), query: query)
    }

    public static func inbox(email: String, loaded: [MailThread]?, fallback: [UnreadThread], unreadOnly: Bool, query: String) -> [ListedThread] {
        var list = loaded ?? fallback.map { MailThread(thread: $0, isUnread: true) }
        if unreadOnly { list = list.filter(\.isUnread) }
        return filter(list.map { ListedThread(email: email, thread: $0.thread) }, query: query)
    }

    public static func filter(_ items: [ListedThread], query: String) -> [ListedThread] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return items }
        return items.filter { item in
            let haystack = (item.thread.from + "\n" + item.thread.subject).lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    public static func selectionAfterRemoving(_ removed: Set<String>, from items: [ListedThread]) -> String? {
        guard let last = items.lastIndex(where: { removed.contains($0.id) }) else { return nil }
        if let next = items[(last + 1)...].first { return next.id }
        return items[..<last].last(where: { !removed.contains($0.id) })?.id
    }
}
