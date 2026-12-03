import Foundation
import Observation
import InboxCore

public enum AccountStatus: Equatable, Sendable {
    case starting
    case ok
    case reauthRequired
    case error(String)
}

public struct AccountView: Identifiable, Equatable, Sendable {
    public let email: String
    public var label: String
    public var unread: Int
    public var threads: [UnreadThread]
    public var status: AccountStatus
    public var spam: SpamSummary?
    public var spamThreads: [MailThread]?
    public var inboxThreads: [MailThread]?
    public var spamLoadFailed = false

    public var id: String { email }
    public var title: String { label.isEmpty ? email : label }
    public var subtitle: String? { label.isEmpty ? nil : email }

    public init(email: String, label: String = "", unread: Int = 0, threads: [UnreadThread] = [],
                status: AccountStatus = .starting, spam: SpamSummary? = nil) {
        self.email = email
        self.label = label
        self.unread = unread
        self.threads = threads
        self.status = status
        self.spam = spam
    }
}

public struct PopoverActions {
    public var openThread: (_ email: String, _ threadId: String) -> Void
    public var markRead: (_ email: String, _ threadId: String) -> Void
    public var trash: (_ email: String, _ threadId: String) -> Void
    public var markAllRead: (_ email: String) -> Void
    public var openInbox: (_ email: String) -> Void
    public var openSpam: (_ email: String) -> Void
    public var markSpamRead: (_ email: String) -> Void
    public var trashSpam: (_ email: String) -> Void
    public var checkNow: () -> Void
    public var openSettings: () -> Void
    public var quit: () -> Void
    public var openWindow: () -> Void
    public var reauth: (_ email: String) -> Void

    public init(openThread: @escaping (String, String) -> Void, markRead: @escaping (String, String) -> Void,
                trash: @escaping (String, String) -> Void, markAllRead: @escaping (String) -> Void,
                openInbox: @escaping (String) -> Void, openSpam: @escaping (String) -> Void,
                markSpamRead: @escaping (String) -> Void, trashSpam: @escaping (String) -> Void, checkNow: @escaping () -> Void,
                openSettings: @escaping () -> Void, quit: @escaping () -> Void, openWindow: @escaping () -> Void = {},
                reauth: @escaping (String) -> Void = { _ in }) {
        self.openThread = openThread
        self.markRead = markRead
        self.trash = trash
        self.markAllRead = markAllRead
        self.openInbox = openInbox
        self.openSpam = openSpam
        self.markSpamRead = markSpamRead
        self.trashSpam = trashSpam
        self.checkNow = checkNow
        self.openSettings = openSettings
        self.quit = quit
        self.openWindow = openWindow
        self.reauth = reauth
    }

    public static let none = PopoverActions(openThread: { _, _ in }, markRead: { _, _ in }, trash: { _, _ in },
                                            markAllRead: { _ in }, openInbox: { _ in }, openSpam: { _ in },
                                            markSpamRead: { _ in }, trashSpam: { _ in }, checkNow: {},
                                            openSettings: {}, quit: {})
}

public enum MailboxSelection: Hashable, Sendable {
    case allUnread
    case account(String)
    case spam(String)
}

@MainActor
@Observable
public final class MailWindowState {
    public var mailbox: MailboxSelection = .allUnread
    public var selected: Set<String> = []
    public var query = ""
    public var unreadOnly: Bool = UserDefaults.standard.bool(forKey: "unreadOnly") {
        didSet { UserDefaults.standard.set(unreadOnly, forKey: "unreadOnly") }
    }
    public var inboxLimit = 50

    public init() {}
}

public struct MailWindowActions {
    public var account: PopoverActions
    public var open: (Set<String>) -> Void
    public var markRead: (Set<String>) -> Void
    public var trash: (Set<String>) -> Void
    public var markAllRead: () -> Void
    public var refreshSpam: () -> Void
    public var notSpam: (Set<String>) -> Void
    public var refreshInbox: () -> Void

    public init(account: PopoverActions, open: @escaping (Set<String>) -> Void, markRead: @escaping (Set<String>) -> Void,
                trash: @escaping (Set<String>) -> Void, markAllRead: @escaping () -> Void,
                refreshSpam: @escaping () -> Void,
                notSpam: @escaping (Set<String>) -> Void, refreshInbox: @escaping () -> Void) {
        self.account = account
        self.open = open
        self.markRead = markRead
        self.trash = trash
        self.markAllRead = markAllRead
        self.refreshSpam = refreshSpam
        self.notSpam = notSpam
        self.refreshInbox = refreshInbox
    }
}
