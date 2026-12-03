import SwiftUI
import InboxCore

public struct MailWindowContent: View {
    private let accounts: [AccountView]
    private let state: MailWindowState
    private let actions: MailWindowActions

    public init(accounts: [AccountView], state: MailWindowState, actions: MailWindowActions) {
        self.accounts = accounts
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            MailSplitView(accounts: accounts, state: state, actions: actions, now: context.date)
        }
        .frame(minWidth: 640, minHeight: 400)
    }
}

private struct MailSplitView: View {
    let accounts: [AccountView]
    let state: MailWindowState
    let actions: MailWindowActions
    let now: Date
    private let items: [ListedThread]
    private let unreadIDs: Set<String>

    init(accounts: [AccountView], state: MailWindowState, actions: MailWindowActions, now: Date) {
        self.accounts = accounts
        self.state = state
        self.actions = actions
        self.now = now
        let mailbox = Self.resolve(state.mailbox, accounts)
        self.items = Self.items(mailbox, accounts, state)
        self.unreadIDs = Self.unreadIDs(mailbox, accounts)
    }

    private var mailbox: MailboxSelection { Self.resolve(state.mailbox, accounts) }

    private static func resolve(_ selected: MailboxSelection, _ accounts: [AccountView]) -> MailboxSelection {
        switch selected {
        case .allUnread: return .allUnread
        case .account(let email):
            return accounts.contains(where: { $0.email == email }) ? selected : .allUnread
        case .spam(let email):
            return accounts.contains(where: { $0.email == email && $0.spam != nil }) ? selected : .allUnread
        }
    }

    private static func items(_ mailbox: MailboxSelection, _ accounts: [AccountView], _ state: MailWindowState) -> [ListedThread] {
        switch mailbox {
        case .spam(let email):
            guard let account = accounts.first(where: { $0.email == email }) else { return [] }
            let all = (account.spamThreads ?? []).map { ListedThread(email: account.email, thread: $0.thread) }
            return MailList.filter(all, query: state.query)
        case .account(let email):
            guard let account = accounts.first(where: { $0.email == email }) else { return [] }
            return MailList.inbox(email: account.email, loaded: account.inboxThreads, fallback: account.threads,
                                  unreadOnly: state.unreadOnly, query: state.query)
        case .allUnread:
            return MailList.visible(accounts.map { ($0.email, $0.threads) }, only: nil, query: state.query)
        }
    }

    private static func unreadIDs(_ mailbox: MailboxSelection, _ accounts: [AccountView]) -> Set<String> {
        switch mailbox {
        case .spam(let email):
            guard let account = accounts.first(where: { $0.email == email }) else { return [] }
            return Set((account.spamThreads ?? []).filter(\.isUnread).map { ListedThread.makeID(email: account.email, threadId: $0.id) })
        case .account(let email):
            guard let account = accounts.first(where: { $0.email == email }) else { return [] }
            let unread = account.inboxThreads?.filter(\.isUnread).map(\.thread) ?? account.threads
            return Set(unread.map { ListedThread.makeID(email: account.email, threadId: $0.id) })
        case .allUnread:
            return []
        }
    }

    private var mailboxEmail: String? {
        if case .account(let email) = mailbox { return email }
        return nil
    }

    private var spamAccount: AccountView? {
        if case .spam(let email) = mailbox { return accounts.first { $0.email == email } }
        return nil
    }

    private var inboxAccount: AccountView? {
        if case .account(let email) = mailbox { return accounts.first { $0.email == email } }
        return nil
    }

    private func openMailboxInGmail() {
        switch mailbox {
        case .account(let email): actions.account.openInbox(email)
        case .spam(let email): actions.account.openSpam(email)
        case .allUnread: break
        }
    }

    private var scoped: [AccountView] { accounts.filter { mailboxEmail == nil || $0.email == mailboxEmail } }
    private var totalUnread: Int { accounts.reduce(0) { $0 + $1.unread } }

    private var title: String {
        if let account = spamAccount { return "\(account.title) · Spam" }
        if let email = mailboxEmail, let account = accounts.first(where: { $0.email == email }) { return account.title }
        return "All Unread"
    }

    private var subtitle: String {
        if !state.query.isEmpty { return "\(items.count) matching" }
        if let account = inboxAccount {
            let shown = account.inboxThreads?.count ?? account.threads.count
            return state.unreadOnly ? "\(account.unread) unread" : "\(shown) emails · \(account.unread) unread"
        }
        if let spam = spamAccount?.spam { return spam.unread > 0 ? "\(spam.unread) unread · \(spam.total) total" : "\(spam.total) total" }
        return "\(scoped.reduce(0) { $0 + $1.unread }) unread"
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            messageList
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var sidebar: some View {
        List(selection: Binding<MailboxSelection?>(
            get: { mailbox },
            set: { new in
                guard let new, new != state.mailbox else { return }
                state.mailbox = new
                state.selected = []
            })) {
            Section {
                Label("All Unread", systemImage: "tray.full")
                    .badge(totalUnread)
                    .tag(MailboxSelection.allUnread)
            }
            Section("Accounts") {
                ForEach(accounts) { account in
                    SidebarAccountRow(account: account).tag(MailboxSelection.account(account.email))
                        .contextMenu { Button("Open Inbox in Gmail") { actions.account.openInbox(account.email) } }
                }
            }
            if accounts.contains(where: { $0.spam != nil }) {
                Section("Spam") {
                    ForEach(accounts.filter { $0.spam != nil }) { account in
                        Label(account.title, systemImage: "xmark.bin")
                            .badge(account.spam?.unread ?? 0)
                            .help("Spam in \(account.email)")
                            .tag(MailboxSelection.spam(account.email))
                            .contextMenu { Button("Open Spam in Gmail") { actions.account.openSpam(account.email) } }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
    }

    private var messageList: some View {
        List(items, selection: Binding(get: { state.selected }, set: { state.selected = $0 })) { item in
            MailRow(item: item,
                    accountTitle: mailboxEmail == nil && spamAccount == nil ? accounts.first { $0.email == item.email }?.title : nil,
                    isUnread: (spamAccount == nil && inboxAccount == nil) || unreadIDs.contains(item.id),
                    showsDot: inboxAccount != nil, now: now)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button("Open in Gmail") { actions.open(ids) }
                Divider()
                Button("Mark as Read") { actions.markRead(ids) }
                if spamAccount != nil { Button("Not Spam") { actions.notSpam(ids) } }
                Button("Move to Trash", role: .destructive) { actions.trash(ids) }
            }
        } primaryAction: { ids in
            actions.open(ids)
        }
        .onDeleteCommand { actions.trash(state.selected) }
        .overlay { emptyState }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .task(id: spamAccount?.email) { if spamAccount != nil { actions.refreshSpam() } }
        .task(id: inboxAccount?.email) { if inboxAccount != nil { actions.refreshInbox() } }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .searchable(text: Binding(get: { state.query }, set: { state.query = $0 }), placement: .toolbar, prompt: spamAccount == nil ? "Filter unread" : "Filter spam")
        .toolbar { toolbar }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { actions.account.checkNow() } label: { Label("Check for New Mail", systemImage: "arrow.clockwise") }
                .help("Check for new mail (⌘R)")
            Button { actions.markRead(state.selected) } label: { Label("Mark as Read", systemImage: "envelope.open") }
                .disabled(state.selected.isEmpty)
                .help(spamAccount == nil ? "Mark the selected mail as read (⇧⌘U)" : "Mark the selected mail as read")
            Button { actions.trash(state.selected) } label: { Label("Move to Trash", systemImage: "trash") }
                .disabled(state.selected.isEmpty)
                .help(spamAccount == nil ? "Move the selected mail to Trash (⌘⌫)" : "Move the selected mail to Trash (⌘⌫ or ⇧⌘U)")
            if inboxAccount != nil {
                Menu {
                    Picker("Show", selection: Binding(get: { state.unreadOnly }, set: { state.unreadOnly = $0 })) {
                        Text("All Mail").tag(false)
                        Text("Unread Only").tag(true)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(state.unreadOnly ? "Unread Only" : "All Mail", systemImage: "line.3.horizontal.decrease.circle")
                        .labelStyle(.titleAndIcon)
                }
                .help("Show read mail or only unread (View menu: Show Read Mail, ⇧⌘R)")
            }
            Button { openMailboxInGmail() } label: { Label("Open Mailbox in Gmail", systemImage: "arrow.up.right.square") }
                .disabled(mailbox == .allUnread)
                .help("Open this mailbox in Gmail (⇧⌘O)")
            if let account = spamAccount {
                Button { actions.notSpam(state.selected) } label: { Label("Not Spam", systemImage: "arrow.uturn.backward") }
                    .disabled(state.selected.isEmpty)
                    .help("Move the selected mail back to the Inbox (⇧⌘J)")
                Menu {
                    Button("Mark All Spam as Read") { actions.markAllRead() }.disabled((account.spam?.unread ?? 0) == 0)
                    Button("Move All Spam to Trash", role: .destructive) { actions.account.trashSpam(account.email) }
                        .disabled((account.spam?.total ?? 0) == 0)
                    Divider()
                    Button("Open Spam in Gmail") { actions.account.openSpam(account.email) }
                } label: { Label("More", systemImage: "ellipsis.circle") }
                    .help("Actions for the whole Spam folder")
            } else {
                Button { actions.markAllRead() } label: { Label("Mark All as Read", systemImage: "checkmark.circle") }
                    .disabled(scoped.allSatisfy { $0.unread == 0 })
                    .help("Mark every unread message in \(mailboxEmail == nil ? "all accounts" : "this account") as read (⇧⌘A)")
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if items.isEmpty {
            if accounts.isEmpty {
                ContentUnavailableView {
                    Label("No accounts yet", systemImage: "envelope.badge")
                } description: {
                    Text("Add a Gmail account in Settings.")
                } actions: {
                    Button("Open Settings") { actions.account.openSettings() }
                }
            } else if !state.query.isEmpty {
                ContentUnavailableView.search(text: state.query)
            } else if let account = spamAccount {
                if account.spamThreads == nil && !account.spamLoadFailed && (account.spam?.total ?? 0) > 0 {
                    ProgressView()
                } else if account.spamLoadFailed && account.spamThreads == nil {
                    ContentUnavailableView {
                        Label("Could not load spam", systemImage: "wifi.exclamationmark")
                    } actions: {
                        Button("Try Again") { actions.refreshSpam() }
                    }
                } else {
                    ContentUnavailableView("No spam", systemImage: "xmark.bin", description: Text("Spam is empty."))
                }
            } else if scoped.count == 1, scoped[0].status == .reauthRequired {
                ContentUnavailableView {
                    Label("Sign in again", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Google no longer accepts the saved sign-in for \(scoped[0].email).")
                } actions: {
                    HStack {
                        Button("Sign in again") { actions.account.reauth(scoped[0].email) }
                            .buttonStyle(.borderedProminent)
                        Button("Open Settings") { actions.account.openSettings() }
                    }
                }
            } else if scoped.allSatisfy({ $0.status == .starting }) {
                ProgressView()
            } else if inboxAccount != nil && !state.unreadOnly {
                ContentUnavailableView("Inbox is empty", systemImage: "tray", description: Text("Nothing in this inbox."))
            } else {
                ContentUnavailableView("All caught up", systemImage: "checkmark.circle", description: Text("No unread mail."))
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if let account = spamAccount {
            let loaded = account.spamThreads?.count ?? 0
            let total = account.spam?.total ?? 0
            if loaded > 0 && total > loaded && state.query.isEmpty {
                footerBar {
                    Button { actions.account.openSpam(account.email) } label: {
                        Text("Newest \(loaded) of \(total) · open Spam in Gmail for the rest")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } else if let account = inboxAccount {
            let shown = account.inboxThreads?.count ?? 0
            if shown > 0 && shown >= state.inboxLimit && state.query.isEmpty && !state.unreadOnly {
                footerBar {
                    Text("Newest \(shown) emails · change the limit in Settings")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                }
            }
        } else {
            let hidden = scoped.reduce(0) { $0 + max(0, $1.unread - $1.threads.count) }
            if hidden > 0 && state.query.isEmpty {
                footerBar {
                    if mailboxEmail != nil, scoped.count == 1 {
                        Button { actions.account.openInbox(scoped[0].email) } label: {
                            Text("\(hidden) more unread in Gmail")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("Newest unread from each account · \(hidden) more in Gmail")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
            }
        }
    }

    private func footerBar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Divider()
            content()
        }
        .background(.bar)
    }
}

private struct SidebarAccountRow: View {
    let account: AccountView

    var body: some View {
        let needsSignIn = account.status == .reauthRequired
        Label {
            Text(account.title).lineLimit(1)
        } icon: {
            Image(systemName: needsSignIn ? "exclamationmark.triangle.fill" : "envelope")
                .foregroundStyle(needsSignIn ? Color.orange : Color.secondary)
        }
        .badge(account.unread)
        .help(needsSignIn ? "\(account.email): sign in again in Settings" : account.email)
        .accessibilityLabel(needsSignIn ? "\(account.title), sign in again" : "\(account.title), \(account.unread) unread")
    }
}

private struct MailRow: View {
    let item: ListedThread
    let accountTitle: String?
    let isUnread: Bool
    let showsDot: Bool
    let now: Date

    var body: some View {
        let sender = SenderName.display(item.thread.from)
        let age = item.thread.date.map { AgeFormat.short($0, now: now) }
        HStack(alignment: .top, spacing: 6) {
        if showsDot {
            Circle().fill(isUnread ? Color.accentColor : Color.clear).frame(width: 8, height: 8).padding(.top, 5)
                .accessibilityHidden(true)
        }
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(sender).font(.system(size: 13, weight: isUnread ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 6)
                if let age { Text(age).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Text(item.thread.subject).font(.system(size: 12)).lineLimit(1)
            if let accountTitle {
                Text(accountTitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([isUnread && showsDot ? "Unread" : nil, sender, item.thread.subject, age.map { $0 == "now" ? "just now" : "\($0) ago" }, accountTitle]
            .compactMap { $0 }.joined(separator: ", "))
    }
}
