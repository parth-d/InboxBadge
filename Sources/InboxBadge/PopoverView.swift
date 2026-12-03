import AppKit
import SwiftUI
import InboxCore
import InboxUI

extension AppModel {
    var accountActions: PopoverActions {
        PopoverActions(
            openThread: { email, thread in NSWorkspace.shared.open(GmailLinks.thread(email: email, threadId: thread)) },
            markRead: { self.markRead(email: $0, threadId: $1) },
            trash: { self.trash(email: $0, threadId: $1) },
            markAllRead: { self.markAllRead(email: $0) },
            openInbox: { NSWorkspace.shared.open(GmailLinks.inbox(email: $0)) },
            openSpam: { NSWorkspace.shared.open(GmailLinks.spam(email: $0)) },
            markSpamRead: { self.markSpamRead(email: $0) },
            trashSpam: { self.trashSpam(email: $0) },
            checkNow: { Task { await self.checkNow() } },
            openSettings: { self.openSettings() },
            quit: { NSApp.terminate(nil) },
            openWindow: { self.presentMailWindow() })
    }
}

struct PopoverView: View {
    let model: AppModel

    var body: some View {
        PopoverContent(accounts: model.accounts, actions: model.accountActions)
    }
}

struct MailWindowView: View {
    let model: AppModel

    var body: some View {
        MailWindowContent(accounts: model.accounts, state: model.mailState, actions: MailWindowActions(
            account: model.accountActions,
            open: { model.openSelected($0) },
            markRead: { model.markReadSelected($0) },
            trash: { model.trashSelected($0) },
            markAllRead: { model.requestMarkAllRead() },
            confirmMarkAllRead: { model.markAllReadEverywhere() },
            refreshSpam: { model.refreshSelectedSpam() },
            notSpam: { model.notSpamSelected($0) },
            refreshInbox: { model.refreshSelectedInbox() }))
    }
}
