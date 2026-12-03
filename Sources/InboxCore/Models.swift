import Foundation

public struct OAuthClient: Codable, Equatable, Sendable {
    public var clientID: String
    public var clientSecret: String

    public init(clientID: String, clientSecret: String) {
        self.clientID = clientID
        self.clientSecret = clientSecret
    }

    public static func fromGoogleJSON(_ data: Data) throws -> OAuthClient {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = (root["installed"] ?? root["web"]) as? [String: Any],
              let id = body["client_id"] as? String, !id.isEmpty,
              let secret = body["client_secret"] as? String, !secret.isEmpty
        else { throw InboxError.malformed("client json") }
        return OAuthClient(clientID: id, clientSecret: secret)
    }
}

public struct StoredAccount: Codable, Equatable, Sendable {
    public var email: String
    public var client: OAuthClient
    public var refreshToken: String

    public init(email: String, client: OAuthClient, refreshToken: String) {
        self.email = email
        self.client = client
        self.refreshToken = refreshToken
    }
}

public struct MessageRef: Equatable, Sendable {
    public let id: String
    public let threadId: String

    public init(id: String, threadId: String) {
        self.id = id
        self.threadId = threadId
    }
}

public struct UnreadThread: Equatable, Sendable, Identifiable {
    public let id: String
    public let messageID: String
    public let from: String
    public let subject: String
    public let date: Date?

    public init(id: String, messageID: String, from: String, subject: String, date: Date?) {
        self.id = id
        self.messageID = messageID
        self.from = from
        self.subject = subject
        self.date = date
    }
}

public struct MessageMeta: Equatable, Sendable {
    public let thread: UnreadThread
    public let labelIds: Set<String>

    public init(thread: UnreadThread, labelIds: Set<String>) {
        self.thread = thread
        self.labelIds = labelIds
    }

    public var isUnreadInbox: Bool { labelIds.contains("INBOX") && labelIds.contains("UNREAD") }
}

public struct InboxSnapshot: Equatable, Sendable {
    public var unreadCount: Int
    public var threads: [UnreadThread]

    public init(unreadCount: Int, threads: [UnreadThread]) {
        self.unreadCount = unreadCount
        self.threads = threads
    }
}

public enum InboxError: Error, Equatable {
    case reauthRequired
    case notFound
    case cancelled
    case http(Int)
    case malformed(String)
    case authorization(String)
    case wrongAccount(expected: String, got: String)
}

public struct MailThread: Equatable, Sendable, Identifiable {
    public let thread: UnreadThread
    public var isUnread: Bool

    public init(thread: UnreadThread, isUnread: Bool) {
        self.thread = thread
        self.isUnread = isUnread
    }

    public var id: String { thread.id }
}

public struct SpamSummary: Equatable, Sendable {
    public var unread: Int
    public var total: Int

    public init(unread: Int, total: Int) {
        self.unread = unread
        self.total = total
    }
}

public protocol SecretStore: Sendable {
    func loadClient() throws -> OAuthClient?
    func saveClient(_ client: OAuthClient) throws
    func loadAll() throws -> [StoredAccount]
    func save(_ account: StoredAccount) throws
    func delete(email: String) throws
}

public enum SenderName {
    public static func display(_ from: String) -> String {
        let s = from.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "Unknown sender" }
        if let lt = s.lastIndex(of: "<"), s[lt...].contains(">") {
            let quotes = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\""))
            let name = s[..<lt].trimmingCharacters(in: quotes)
            if !name.isEmpty { return name }
            return String(s[s.index(after: lt)...].prefix { $0 != ">" })
        }
        return s
    }
}

public enum GmailLinks {
    public static func thread(email: String, threadId: String) -> URL {
        URL(string: "https://mail.google.com/mail/?authuser=\(FormEncoding.escape(email))#inbox/\(threadId)")!
    }

    public static func spamThread(email: String, threadId: String) -> URL {
        URL(string: "https://mail.google.com/mail/?authuser=\(FormEncoding.escape(email))#spam/\(threadId)")!
    }

    public static func spam(email: String) -> URL {
        URL(string: "https://mail.google.com/mail/?authuser=\(FormEncoding.escape(email))#spam")!
    }

    public static func inbox(email: String) -> URL {
        URL(string: "https://mail.google.com/mail/?authuser=\(FormEncoding.escape(email))#inbox")!
    }
}

public enum AgeFormat {
    public static func short(_ date: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(date))
        switch s {
        case ..<60: return "now"
        case ..<3600: return "\(Int(s / 60))m"
        case ..<86400: return "\(Int(s / 3600))h"
        case ..<604800: return "\(Int(s / 86400))d"
        default: return "\(Int(s / 604800))w"
        }
    }
}
