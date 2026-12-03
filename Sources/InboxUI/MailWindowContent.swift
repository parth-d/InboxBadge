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

    private var mailbox: MailboxSelection {
        if case .account(let email) = state.mailbox, accounts.contains(where: { $0.email == email }) { return state.mailbox }
        return .allUnread
    }

    private var mailboxEmail: String? {
        if case .account(let email) = mailbox { return email }
        return nil
    }

    private var scoped: [AccountView] { accounts.filter { mailboxEmail == nil || $0.email == mailboxEmail } }
    private var totalUnread: Int { accounts.reduce(0) { $0 + $1.unread } }

    private var items: [ListedThread] {
        MailList.visible(accounts.map { ($0.email, $0.threads) }, only: mailboxEmail, query: state.query)
    }

    private var title: String {
        if let email = mailboxEmail, let account = accounts.first(where: { $0.email == email }) { return account.title }
        return "All Unread"
    }

    private var subtitle: String {
        if !state.query.isEmpty { return "\(items.count) matching" }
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
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
    }

    private var messageList: some View {
        List(items, selection: Binding(get: { state.selected }, set: { state.selected = $0 })) { item in
            MailRow(item: item, accountTitle: mailboxEmail == nil ? accounts.first { $0.email == item.email }?.title : nil, now: now)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button("Open in Gmail") { actions.open(ids) }
                Divider()
                Button("Mark as Read") { actions.markRead(ids) }
                Button("Move to Trash", role: .destructive) { actions.trash(ids) }
            }
        } primaryAction: { ids in
            actions.open(ids)
        }
        .onDeleteCommand { actions.trash(state.selected) }
        .overlay { emptyState }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .searchable(text: Binding(get: { state.query }, set: { state.query = $0 }), placement: .toolbar, prompt: "Filter unread")
        .toolbar { toolbar }
        .confirmationDialog("Mark all unread mail in every account as read?",
                            isPresented: Binding(get: { state.confirmingMarkAll }, set: { state.confirmingMarkAll = $0 }),
                            titleVisibility: .visible) {
            Button("Mark All as Read") { actions.confirmMarkAllRead() }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { actions.account.checkNow() } label: { Label("Check for New Mail", systemImage: "arrow.clockwise") }
                .help("Check for new mail (⌘R)")
            Button { actions.markRead(state.selected) } label: { Label("Mark as Read", systemImage: "envelope.open") }
                .disabled(state.selected.isEmpty)
                .help("Mark the selected mail as read (⇧⌘U)")
            Button { actions.trash(state.selected) } label: { Label("Move to Trash", systemImage: "trash") }
                .disabled(state.selected.isEmpty)
                .help("Move the selected mail to Trash (⌘⌫)")
            Button { actions.markAllRead() } label: { Label("Mark All as Read", systemImage: "checkmark.circle") }
                .disabled(scoped.allSatisfy { $0.unread == 0 })
                .help("Mark every unread message in \(mailboxEmail == nil ? "all accounts" : "this account") as read (⌥⇧⌘U)")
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
            } else if scoped.count == 1, scoped[0].status == .reauthRequired {
                ContentUnavailableView {
                    Label("Sign in again", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Google no longer accepts the saved sign-in for \(scoped[0].email).")
                } actions: {
                    Button("Open Settings") { actions.account.openSettings() }
                }
            } else if scoped.allSatisfy({ $0.status == .starting }) {
                ProgressView()
            } else {
                ContentUnavailableView("All caught up", systemImage: "checkmark.circle", description: Text("No unread mail."))
            }
        }
    }

    @ViewBuilder private var footer: some View {
        let hidden = scoped.reduce(0) { $0 + max(0, $1.unread - $1.threads.count) }
        let account = scoped.count == 1 && mailboxEmail != nil ? scoped[0] : nil
        let showsSpam = account?.spam != nil
        if hidden > 0 && state.query.isEmpty || showsSpam {
            VStack(spacing: 0) {
                Divider()
                if hidden > 0 && state.query.isEmpty {
                    if let account {
                        Button { actions.account.openInbox(account.email) } label: {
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
                if let account, let spam = account.spam {
                    if hidden > 0 && state.query.isEmpty { Divider() }
                    SpamRow(spam: spam, email: account.email, actions: actions.account)
                }
            }
            .background(.bar)
        }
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
    let now: Date

    var body: some View {
        let sender = SenderName.display(item.thread.from)
        let age = item.thread.date.map { AgeFormat.short($0, now: now) }
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(sender).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 6)
                if let age { Text(age).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Text(item.thread.subject).font(.system(size: 12)).lineLimit(1)
            if let accountTitle {
                Text(accountTitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([sender, item.thread.subject, age.map { $0 == "now" ? "just now" : "\($0) ago" }, accountTitle]
            .compactMap { $0 }.joined(separator: ", "))
    }
}
