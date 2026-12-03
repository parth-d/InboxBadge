import AppKit
import Observation
import os
import InboxCore
import InboxUI

let log = Logger(subsystem: "io.github.parth-d.InboxBadge", category: "app")

@MainActor
@Observable
final class AppModel {
    private(set) var accounts: [AccountView] = []
    private(set) var isSigningIn = false
    private(set) var reauthenticating: Set<String> = []
    var signInError: String?
    var showImporter = false
    var showSpam: Bool = UserDefaults.standard.bool(forKey: "showSpam") {
        didSet {
            UserDefaults.standard.set(showSpam, forKey: "showSpam")
            if showSpam { for email in runtimes.keys { Task { await refreshSpam(email) } } }
            else { for i in accounts.indices { accounts[i].spam = nil; accounts[i].spamThreads = nil; accounts[i].spamLoadFailed = false } }
        }
    }
    static let inboxLimitChoices = [25, 50, 100, 200]
    var inboxLimit: Int = {
        let saved = UserDefaults.standard.integer(forKey: "inboxLimit")
        return AppModel.inboxLimitChoices.contains(saved) ? saved : 50
    }() {
        didSet {
            UserDefaults.standard.set(inboxLimit, forKey: "inboxLimit")
            mailState.inboxLimit = inboxLimit
            refreshSelectedInbox()
        }
    }
    @ObservationIgnored var mailWindowVisible = false
    @ObservationIgnored private var lastFocusRefresh = Date.distantPast
    var openWindowAtLaunch: Bool = UserDefaults.standard.bool(forKey: "openWindowAtLaunch") {
        didSet { UserDefaults.standard.set(openWindowAtLaunch, forKey: "openWindowAtLaunch") }
    }
    private(set) var openAtLogin = LoginItem.isEnabled
    private(set) var soundName: String = UserDefaults.standard.string(forKey: "notificationSound") ?? "None"
    static let soundChoices: [String] = {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        return names.filter { $0.hasSuffix(".aiff") }.map { String($0.dropLast(5)) }.sorted()
    }()
    var loginItemError: String?
    var notificationsEnabled: Bool = UserDefaults.standard.object(forKey: "notificationsEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled") }
    }
    var pollInterval: TimeInterval = {
        let saved = UserDefaults.standard.double(forKey: "pollInterval")
        return saved >= EnergyPolicy.minimumInterval ? saved : 60
    }() {
        didSet {
            UserDefaults.standard.set(pollInterval, forKey: "pollInterval")
            let policy = EnergyPolicy(baseInterval: pollInterval)
            for runtime in runtimes.values { Task { await runtime.loop.setPolicy(policy) } }
        }
    }

    var totalUnread: Int { accounts.reduce(0) { $0 + $1.unread } }

    @ObservationIgnored private let store: SecretStore = KeychainStore(service: Bundle.main.bundleIdentifier ?? "io.github.parth-d.InboxBadge")
    @ObservationIgnored private let transport: HTTPTransport = URLSession(configuration: .ephemeral)
    @ObservationIgnored private let environment = SystemEnvironment()
    @ObservationIgnored private var runtimes: [String: Runtime] = [:]
    @ObservationIgnored private var storedClient: OAuthClient?
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var reauthTasks: [String: Task<Void, Never>] = [:]

    @ObservationIgnored let mailState = MailWindowState()
    @ObservationIgnored var presentMailWindow: () -> Void = {}
    @ObservationIgnored private let notifications = NotificationRouter()
    @ObservationIgnored private let settingsWindow = SettingsWindow()
    @ObservationIgnored private let soundPlayer = SoundPlayer()
    @ObservationIgnored private var launchObserver: NSObjectProtocol?

    struct Runtime {
        let tokens: TokenProvider
        let client: GmailClient
        let poller: AccountPoller
        let loop: PollLoop
        let lister: InboxLister
    }

    init() {
        mailState.inboxLimit = inboxLimit
        environment.onWake = { [weak self] in
            Task { @MainActor in await self?.pokeAll() }
        }
        notifications.onMarkRead = { [weak self] email, thread in self?.markRead(email: email, threadId: thread) }
        notifications.onDelete = { [weak self] email, thread in self?.trash(email: email, threadId: thread) }
        notifications.onReauth = { [weak self] in self?.openSettings() }
        launchObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.notifications.start() }
        }
        storedClient = try? store.loadClient()
        do {
            let only = ProcessInfo.processInfo.environment["INBOXBADGE_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
            for account in try store.loadAll() where only?.contains(account.email) ?? true { startRuntime(for: account) }
            sortByStoredOrder()
        } catch {
            log.error("keychain load failed: \(String(describing: error), privacy: .public)")
        }
    }

    var hasClient: Bool { storedClient != nil }

    func startSignIn(clientJSON: Data?) {
        guard signInTask == nil else { return }
        signInTask = Task {
            await addAccount(clientJSON: clientJSON)
            signInTask = nil
        }
    }

    func cancelSignIn() { signInTask?.cancel() }

    func reauthenticate(_ email: String) {
        guard reauthTasks[email] == nil, let client = storedClient else { return }
        signInError = nil
        reauthenticating.insert(email)
        reauthTasks[email] = Task {
            defer {
                reauthenticating.remove(email)
                reauthTasks[email] = nil
            }
            do {
                let account = try await SignIn.run(client: client, loginHint: email, expectedEmail: email, transport: transport) { url in
                    Task { @MainActor in NSWorkspace.shared.open(url) }
                }
                try store.save(account)
                if let old = runtimes[email] { await old.loop.stop() }
                startRuntime(for: account)
                setStatus(.starting, for: email)
            } catch {
                if Task.isCancelled { log.info("re-sign-in cancelled"); return }
                let line = "\(email): \(Self.describe(error))"
                signInError = signInError.map { $0 + "\n" + line } ?? line
                log.error("re-sign-in failed: \(Self.describe(error), privacy: .public)")
            }
        }
    }

    func reauthenticateAll() { for account in accounts { reauthenticate(account.email) } }

    func cancelReauth() { for task in reauthTasks.values { task.cancel() } }

    private func addAccount(clientJSON: Data?) async {
        isSigningIn = true
        signInError = nil
        defer { isSigningIn = false }
        do {
            let client: OAuthClient
            if let clientJSON {
                client = try OAuthClient.fromGoogleJSON(clientJSON)
                try store.saveClient(client)
                storedClient = client
            } else if let storedClient { client = storedClient }
            else { throw InboxError.malformed("client json") }
            let account = try await SignIn.run(client: client, transport: transport) { url in
                Task { @MainActor in NSWorkspace.shared.open(url) }
            }
            try store.save(account)
            if let old = runtimes[account.email] { await old.loop.stop() }
            startRuntime(for: account)
            sortByStoredOrder()
            if !UserDefaults.standard.bool(forKey: "loginItemConfigured") {
                UserDefaults.standard.set(true, forKey: "loginItemConfigured")
                setOpenAtLogin(true)
            }
        } catch {
            if Task.isCancelled { log.info("sign-in cancelled"); return }
            signInError = Self.describe(error)
            log.error("sign-in failed: \(Self.describe(error), privacy: .public)")
        }
    }

    func removeAccount(_ email: String) async {
        if let runtime = runtimes.removeValue(forKey: email) {
            await runtime.loop.stop()
            let revoked = await runtime.tokens.revoke()
            log.info("token revoked=\(revoked)")
        }
        accounts.removeAll { $0.email == email }
        UserDefaults.standard.removeObject(forKey: Self.labelKey(email))
        UserDefaults.standard.set(accounts.map(\.email), forKey: "accountOrder")
        try? store.delete(email: email)
    }

    func checkNow() async {
        await pokeAll()
        if let email = spamEmail { await refreshSpam(email) }
        if let email = mailboxEmail { await refreshInbox(email) }
    }

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
            loginItemError = nil
        } catch {
            loginItemError = "macOS refused: \(error.localizedDescription)"
            log.error("login item failed: \(String(describing: error), privacy: .public)")
        }
        openAtLogin = LoginItem.isEnabled
        log.info("login item enabled=\(self.openAtLogin)")
    }

    func setLabel(_ label: String, for email: String) {
        guard let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        accounts[i].label = label
        UserDefaults.standard.set(label, forKey: Self.labelKey(email))
    }

    func move(_ email: String, by offset: Int) {
        guard let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        let j = i + offset
        guard accounts.indices.contains(j) else { return }
        accounts.swapAt(i, j)
        UserDefaults.standard.set(accounts.map(\.email), forKey: "accountOrder")
    }

    func setSound(_ name: String) {
        soundName = name
        UserDefaults.standard.set(name, forKey: "notificationSound")
        if name != "None" { soundPlayer.play(name) }
    }

    private nonisolated static func labelKey(_ email: String) -> String { "label.\(email)" }

    private func sortByStoredOrder() {
        let order = UserDefaults.standard.stringArray(forKey: "accountOrder") ?? []
        accounts.sort { (order.firstIndex(of: $0.email) ?? Int.max) < (order.firstIndex(of: $1.email) ?? Int.max) }
        UserDefaults.standard.set(accounts.map(\.email), forKey: "accountOrder")
    }

    func openSettings() {
        settingsWindow.show(model: self)
    }

    private var mailboxEmail: String? {
        if case .account(let email) = mailState.mailbox, accounts.contains(where: { $0.email == email }) { return email }
        return nil
    }

    private var spamEmail: String? {
        if case .spam(let email) = mailState.mailbox, accounts.contains(where: { $0.email == email && $0.spam != nil }) { return email }
        return nil
    }

    var isSpamMailbox: Bool { spamEmail != nil }
    var isInboxMailbox: Bool { mailboxEmail != nil }

    private func visibleItems() -> [ListedThread] {
        if let email = spamEmail, let account = accounts.first(where: { $0.email == email }) {
            let all = (account.spamThreads ?? []).map { ListedThread(email: email, thread: $0.thread) }
            return MailList.filter(all, query: mailState.query)
        }
        if let email = mailboxEmail, let account = accounts.first(where: { $0.email == email }) {
            return MailList.inbox(email: email, loaded: account.inboxThreads, fallback: account.threads,
                                  unreadOnly: mailState.unreadOnly, query: mailState.query)
        }
        return MailList.visible(accounts.map { ($0.email, $0.threads) }, only: mailboxEmail, query: mailState.query)
    }

    func refreshInbox(_ email: String) async {
        guard let runtime = runtimes[email] else { return }
        guard let list = try? await runtime.lister.load(limit: inboxLimit) else { return }
        if let i = accounts.firstIndex(where: { $0.email == email }), accounts[i].inboxThreads != list { accounts[i].inboxThreads = list }
    }

    func refreshSelectedInbox() {
        guard mailWindowVisible, let email = mailboxEmail else { return }
        Task { await refreshInbox(email) }
    }

    func windowDidClose() {
        mailWindowVisible = false
        lastFocusRefresh = .distantPast
        for i in accounts.indices { accounts[i].inboxThreads = nil; accounts[i].spamThreads = nil }
    }

    var canOpenMailboxInGmail: Bool {
        if case .allUnread = mailState.mailbox { return false }
        return mailboxEmail != nil || spamEmail != nil
    }

    func openMailboxInGmail() {
        if let email = spamEmail { NSWorkspace.shared.open(GmailLinks.spam(email: email)) }
        else if let email = mailboxEmail { NSWorkspace.shared.open(GmailLinks.inbox(email: email)) }
    }

    var hasVisibleSelection: Bool {
        let selected = mailState.selected
        return !selected.isEmpty && visibleItems().contains { selected.contains($0.id) }
    }

    func openSelected(_ ids: Set<String>) {
        let targets = visibleItems().filter { ids.contains($0.id) }.prefix(5)
        let inSpam = spamEmail != nil
        for item in targets {
            NSWorkspace.shared.open(inSpam ? GmailLinks.spamThread(email: item.email, threadId: item.thread.id)
                                           : GmailLinks.thread(email: item.email, threadId: item.thread.id))
        }
    }

    func markReadSelected(_ ids: Set<String>) {
        if spamEmail != nil { applySpam(ids, .markRead); return }
        applyToSelection(ids, removesRows: mailboxEmail == nil || mailState.unreadOnly) { markRead(email: $0.email, threadId: $0.thread.id) }
    }

    func notSpamSelected(_ ids: Set<String>) { applySpam(ids, .notSpam) }

    func trashSelected(_ ids: Set<String>) {
        if spamEmail != nil { applySpam(ids, .trash); return }
        applyToSelection(ids, removesRows: true) { trash(email: $0.email, threadId: $0.thread.id) }
    }

    private func applyToSelection(_ ids: Set<String>, removesRows: Bool, _ action: (ListedThread) -> Void) {
        let items = visibleItems()
        let targets = items.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        let removed = Set(targets.map(\.id))
        let next = MailList.selectionAfterRemoving(removed, from: items)
        for target in targets { action(target) }
        if !removesRows || mailState.selected.isDisjoint(with: removed) { return }
        mailState.selected = next.map { [$0] } ?? []
    }

    private enum SpamChange { case markRead, trash, notSpam }

    private func applySpam(_ ids: Set<String>, _ change: SpamChange) {
        guard let email = spamEmail, let runtime = runtimes[email],
              let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        let items = visibleItems()
        let targets = items.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        let removed = Set(targets.map(\.id))
        let unreadBefore = targets.filter { target in accounts[i].spamThreads?.first { $0.id == target.thread.id }?.isUnread ?? false }.count
        accounts[i].spam?.unread = max(0, (accounts[i].spam?.unread ?? 0) - unreadBefore)
        switch change {
        case .markRead:
            if let all = accounts[i].spamThreads {
                accounts[i].spamThreads = all.map { item in
                    var copy = item
                    if removed.contains(ListedThread.makeID(email: email, threadId: item.id)) { copy.isUnread = false }
                    return copy
                }
            }
        case .trash, .notSpam:
            accounts[i].spamThreads?.removeAll { removed.contains(ListedThread.makeID(email: email, threadId: $0.id)) }
            accounts[i].spam?.total = max(0, (accounts[i].spam?.total ?? 0) - targets.count)
            if !mailState.selected.isDisjoint(with: removed) {
                mailState.selected = MailList.selectionAfterRemoving(removed, from: items).map { [$0] } ?? []
            }
        }
        let client = runtime.client
        let threadIds = targets.map(\.thread.id)
        let failure = ["Could not mark as read", "Could not delete", "Could not move out of spam"][change == .markRead ? 0 : (change == .trash ? 1 : 2)]
        Task {
            for threadId in threadIds {
                await perform(failure, email: email) {
                    switch change {
                    case .markRead: try await client.markRead(threadId: threadId)
                    case .trash: try await client.trash(threadId: threadId)
                    case .notSpam: try await client.notSpam(threadId: threadId)
                    }
                }
            }
            if change == .notSpam { await resyncAccount(email) }
            await refreshSpam(email)
        }
    }

    func markAllReadEverywhere() {
        for account in accounts where account.unread > 0 { markAllRead(email: account.email) }
        mailState.selected = []
    }

    func requestMarkAllRead() {
        if let email = spamEmail { markSpamRead(email: email); return }
        markAllReadInMailbox()
    }

    func markAllReadInMailbox() {
        let email = mailboxEmail
        for account in accounts where (email == nil || account.email == email) && account.unread > 0 {
            markAllRead(email: account.email)
        }
        mailState.selected = []
    }

    func refreshSelectedSpam() {
        guard showSpam, let email = spamEmail else { return }
        Task { await refreshSpam(email) }
    }

    func popoverWillOpen() {
        let now = Date()
        guard now.timeIntervalSince(lastFocusRefresh) > 15 else { return }
        lastFocusRefresh = now
        refreshSelectedInbox()
        guard showSpam else { return }
        for email in runtimes.keys { Task { await refreshSpam(email) } }
    }

    func refreshSpam(_ email: String) async {
        guard showSpam, let runtime = runtimes[email] else { return }
        let summary = try? await runtime.client.spamSummary()
        if let i = accounts.firstIndex(where: { $0.email == email }), accounts[i].spam != summary { accounts[i].spam = summary }
        if spamEmail == email {
            let list = try? await runtime.client.spamThreads(limit: 30)
            if let i = accounts.firstIndex(where: { $0.email == email }) {
                if let list { accounts[i].spamThreads = list; accounts[i].spamLoadFailed = false } else { accounts[i].spamLoadFailed = true }
            }
        }
    }

    func markSpamRead(email: String) {
        guard let runtime = runtimes[email], let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        accounts[i].spam?.unread = 0
        Task {
            await perform("Could not mark spam as read", email: email) { _ = try await runtime.client.markSpamRead() }
            await refreshSpam(email)
        }
    }

    func trashSpam(email: String) {
        guard let runtime = runtimes[email], let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        accounts[i].spam = SpamSummary(unread: 0, total: 0)
        accounts[i].spamThreads = accounts[i].spamThreads == nil ? nil : []
        Task {
            await perform("Could not move spam to Trash", email: email) { _ = try await runtime.client.trashSpam() }
            await refreshSpam(email)
        }
    }

    func markRead(email: String, threadId: String) {
        guard let runtime = runtimes[email], let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        var wasUnread = accounts[i].threads.contains(where: { $0.id == threadId })
        accounts[i].threads.removeAll { $0.id == threadId }
        if let k = accounts[i].inboxThreads?.firstIndex(where: { $0.id == threadId }) {
            wasUnread = wasUnread || accounts[i].inboxThreads![k].isUnread
            accounts[i].inboxThreads![k].isUnread = false
        }
        if wasUnread { accounts[i].unread = max(0, accounts[i].unread - 1) }
        Task { await perform("Could not mark as read", email: email) { try await runtime.client.markRead(threadId: threadId) } }
    }

    func trash(email: String, threadId: String) {
        guard let runtime = runtimes[email], let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        var wasUnread = accounts[i].threads.contains(where: { $0.id == threadId })
        accounts[i].threads.removeAll { $0.id == threadId }
        if let k = accounts[i].inboxThreads?.firstIndex(where: { $0.id == threadId }) {
            wasUnread = wasUnread || accounts[i].inboxThreads![k].isUnread
            accounts[i].inboxThreads!.remove(at: k)
        }
        if wasUnread { accounts[i].unread = max(0, accounts[i].unread - 1) }
        Task { await perform("Could not delete", email: email) { try await runtime.client.trash(threadId: threadId) } }
    }

    func markAllRead(email: String) {
        guard let runtime = runtimes[email], let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        accounts[i].threads = []
        accounts[i].inboxThreads = accounts[i].inboxThreads?.map { MailThread(thread: $0.thread, isUnread: false) }
        accounts[i].unread = 0
        Task { await perform("Could not mark all as read", email: email) { _ = try await runtime.client.markAllRead() } }
    }

    private func perform(_ failure: String, email: String, _ action: @Sendable () async throws -> Void) async {
        do {
            try await action()
        } catch {
            log.error("action failed: \(Self.describe(error), privacy: .public)")
            await resyncAccount(email)
            setStatus(error as? InboxError == .reauthRequired ? .reauthRequired : .error(failure), for: email)
        }
    }

    private func resyncAccount(_ email: String) async {
        guard let runtime = runtimes[email] else { return }
        log.info("resync after failed action")
        do {
            if let snapshot = try await runtime.poller.resync() { apply(snapshot, to: email) }
            setStatus(.ok, for: email)
        } catch {
            setStatus(Self.statusFor(error), for: email)
        }
    }

    private func pokeAll() async {
        for runtime in runtimes.values { await runtime.loop.poke() }
    }

    private func startRuntime(for account: StoredAccount) {
        storedClient = account.client
        let tokens = TokenProvider(client: account.client, refreshToken: account.refreshToken, transport: transport)
        let client = GmailClient(tokens: tokens, transport: transport)
        let poller = AccountPoller(client: client)
        let email = account.email
        let loop = PollLoop(policy: EnergyPolicy(baseInterval: pollInterval), environment: environment) { [weak self] in
            do {
                let result = try await poller.tick()
                if let snapshot = result.snapshot { await self?.apply(snapshot, to: email) }
                await self?.notify(result.newMail, email: email)
                await self?.setStatus(.ok, for: email)
            } catch {
                await self?.setStatus(Self.statusFor(error), for: email)
                throw error
            }
        }
        runtimes[email] = Runtime(tokens: tokens, client: client, poller: poller, loop: loop, lister: InboxLister(client: client))
        if !accounts.contains(where: { $0.email == email }) { accounts.append(AccountView(email: email, label: UserDefaults.standard.string(forKey: Self.labelKey(email)) ?? "")) }
        Task { await loop.start() }
    }

    private func apply(_ snapshot: InboxSnapshot, to email: String) {
        guard let i = accounts.firstIndex(where: { $0.email == email }) else { return }
        accounts[i].unread = snapshot.unreadCount
        accounts[i].threads = snapshot.threads
        log.info("snapshot unread=\(snapshot.unreadCount) listed=\(snapshot.threads.count)")
        if mailWindowVisible, mailboxEmail == email { Task { await refreshInbox(email) } }
    }

    private func notify(_ mail: [UnreadThread], email: String) {
        guard notificationsEnabled else { return }
        let plan = NotificationPlan.newMail(mail, email: email)
        if !plan.isEmpty { log.info("posting \(plan.count) notification(s) for \(mail.count) new message(s)") }
        for notification in plan { notifications.post(notification) }
        if !plan.isEmpty, soundName != "None" { soundPlayer.play(soundName) }
    }

    private func setStatus(_ status: AccountStatus, for email: String) {
        guard let i = accounts.firstIndex(where: { $0.email == email }), accounts[i].status != status else { return }
        if status == .reauthRequired { notifications.post(NotificationPlan.reauth(email: email)) }
        accounts[i].status = status
        log.info("status \(String(describing: status), privacy: .public)")
    }

    private func statusFor(_ error: Error) -> AccountStatus { Self.statusFor(error) }

    nonisolated static func statusFor(_ error: Error) -> AccountStatus {
        if error as? InboxError == .reauthRequired { return .reauthRequired }
        return .error(describe(error))
    }

    nonisolated static func describe(_ error: Error) -> String {
        switch error {
        case InboxError.http(let code): return "Gmail returned HTTP \(code)"
        case InboxError.authorization(let reason): return "Google refused: \(reason)"
        case InboxError.cancelled: return "Sign-in timed out"
        case InboxError.reauthRequired: return "Sign in again"
        case InboxError.wrongAccount(let expected, let got): return "Signed in as \(got), expected \(expected)"
        case InboxError.malformed(let what): return what == "client json" ? "That is not a Google client JSON" : "Unexpected response (\(what))"
        case is URLError: return "Offline"
        default: return "Something went wrong"
        }
    }
}
