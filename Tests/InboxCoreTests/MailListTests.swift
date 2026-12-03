import Foundation
import Testing
@testable import InboxCore

struct MailListTests {
    private func thread(_ id: String, from: String = "Sender <s@example.org>", subject: String = "Subject", age: Double?) -> UnreadThread {
        UnreadThread(id: id, messageID: "m\(id)", from: from, subject: subject,
                     date: age.map { Date(timeIntervalSince1970: 1_700_000_000 - $0) })
    }

    private func item(_ email: String, _ id: String) -> ListedThread {
        ListedThread(email: email, thread: thread(id, age: 0))
    }

    @Test func unifiedListIsNewestFirstAcrossAccountsWithUndatedLast() {
        let list = MailList.unified([
            (email: "a@x", threads: [thread("a-old", age: 500), thread("a-none", age: nil)]),
            (email: "b@x", threads: [thread("b-new", age: 10), thread("b-mid", age: 100)]),
        ])
        #expect(list.map(\.thread.id) == ["b-new", "b-mid", "a-old", "a-none"])
    }

    @Test func unifiedListKeepsAccountOrderForEqualDates() {
        let list = MailList.unified([
            (email: "a@x", threads: [thread("a1", age: 60), thread("a2", age: 60)]),
            (email: "b@x", threads: [thread("b1", age: 60)]),
        ])
        #expect(list.map(\.thread.id) == ["a1", "a2", "b1"])
    }

    @Test func rowIdentityIsScopedToTheAccount() {
        let a = ListedThread(email: "a@x", thread: thread("same", age: 1))
        let b = ListedThread(email: "b@x", thread: thread("same", age: 1))
        #expect(a.id != b.id)
        #expect(a.id == ListedThread.makeID(email: "a@x", threadId: "same"))
    }

    @Test func filterNeedsEveryTermAndIgnoresCase() {
        let items = [
            ListedThread(email: "a@x", thread: thread("1", from: "Maya Chen <maya@example.org>", subject: "Dinner on Friday", age: 1)),
            ListedThread(email: "a@x", thread: thread("2", from: "Bank <alerts@bank.example>", subject: "Statement ready", age: 2)),
        ]
        #expect(MailList.filter(items, query: "MAYA dinner").map(\.thread.id) == ["1"])
        #expect(MailList.filter(items, query: "maya statement").isEmpty)
        #expect(MailList.filter(items, query: "alerts@bank").map(\.thread.id) == ["2"])
    }

    @Test func blankFilterKeepsEveryRow() {
        let items = [item("a@x", "1"), item("a@x", "2")]
        #expect(MailList.filter(items, query: "").count == 2)
        #expect(MailList.filter(items, query: "  \n ").count == 2)
    }

    @Test func selectionMovesToTheNextRowAfterRemoval() {
        let items = [item("a@x", "1"), item("a@x", "2"), item("a@x", "3")]
        #expect(MailList.selectionAfterRemoving([items[0].id], from: items) == items[1].id)
        #expect(MailList.selectionAfterRemoving([items[1].id], from: items) == items[2].id)
    }

    @Test func selectionFallsBackToThePreviousRowAtTheEnd() {
        let items = [item("a@x", "1"), item("a@x", "2"), item("a@x", "3")]
        #expect(MailList.selectionAfterRemoving([items[2].id], from: items) == items[1].id)
        #expect(MailList.selectionAfterRemoving([items[1].id, items[2].id], from: items) == items[0].id)
    }

    @Test func selectionSkipsOtherRemovedRowsAndEndsEmpty() {
        let items = [item("a@x", "1"), item("a@x", "2"), item("a@x", "3"), item("a@x", "4")]
        #expect(MailList.selectionAfterRemoving([items[0].id, items[2].id], from: items) == items[3].id)
        #expect(MailList.selectionAfterRemoving(Set(items.map(\.id)), from: items) == nil)
        #expect(MailList.selectionAfterRemoving(["gone"], from: items) == nil)
    }

    @Test func visibleListIsScopedToOneAccountAndFiltered() {
        let accounts: [(email: String, threads: [UnreadThread])] = [
            (email: "a@x", threads: [thread("a1", subject: "Invoice", age: 10), thread("a2", subject: "Lunch", age: 20)]),
            (email: "b@x", threads: [thread("b1", subject: "Invoice", age: 5)]),
        ]
        #expect(MailList.visible(accounts, only: nil, query: "").map(\.thread.id) == ["b1", "a1", "a2"])
        #expect(MailList.visible(accounts, only: "a@x", query: "").map(\.thread.id) == ["a1", "a2"])
        #expect(MailList.visible(accounts, only: nil, query: "invoice").map(\.thread.id) == ["b1", "a1"])
        #expect(MailList.visible(accounts, only: "gone@x", query: "").isEmpty)
    }

    @Test func inboxListShowsReadMailUnlessFilteredAndFallsBackToTheUnreadList() {
        let loaded = [MailThread(thread: thread("r", age: 5), isUnread: false), MailThread(thread: thread("u", age: 9), isUnread: true)]
        let fallback = [thread("f", age: 1)]
        #expect(MailList.inbox(email: "a@x", loaded: loaded, fallback: fallback, unreadOnly: false, query: "").map(\.thread.id) == ["r", "u"])
        #expect(MailList.inbox(email: "a@x", loaded: loaded, fallback: fallback, unreadOnly: true, query: "").map(\.thread.id) == ["u"])
        #expect(MailList.inbox(email: "a@x", loaded: nil, fallback: fallback, unreadOnly: true, query: "").map(\.thread.id) == ["f"])
        #expect(MailList.inbox(email: "a@x", loaded: loaded, fallback: fallback, unreadOnly: false, query: "zzz").isEmpty)
    }
}
