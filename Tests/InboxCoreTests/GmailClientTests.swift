import Foundation
import Testing
@testable import InboxCore

struct GmailClientTests {
    @Test func inboxCountReadsLabelAndSendsBearer() async throws {
        let t = StubTransport { _ in (jsonData(["threadsUnread": 3]), 200) }
        #expect(try await makeGmail(t).inboxUnreadCount() == 3)
        let r = t.requests[0]
        #expect(r.url!.path == "/v1/users/me/labels/INBOX")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
    }

    @Test func profileReturnsAddressAndHistory() async throws {
        let t = StubTransport { _ in (jsonData(["emailAddress": "a@b.c", "historyId": "77"]), 200) }
        let p = try await makeGmail(t).profile()
        #expect(p.email == "a@b.c")
        #expect(p.historyId == "77")
    }

    @Test func unauthorizedRefreshesOnceThenRetries() async throws {
        let t = StubTransport { r in
            if r.url!.host == "oauth2.googleapis.com" { return (jsonData(["access_token": "new", "expires_in": 3600]), 200) }
            return r.value(forHTTPHeaderField: "Authorization") == "Bearer tok"
                ? (Data(), 401) : (jsonData(["threadsUnread": 5]), 200)
        }
        #expect(try await makeGmail(t).inboxUnreadCount() == 5)
        let gmail = t.requests.filter { $0.url!.host == "gmail.test" }
        #expect(gmail.count == 2)
        #expect(gmail[1].value(forHTTPHeaderField: "Authorization") == "Bearer new")
    }

    @Test func persistentUnauthorizedMeansReauth() async {
        let t = StubTransport { r in
            r.url!.host == "oauth2.googleapis.com" ? (jsonData(["access_token": "n", "expires_in": 3600]), 200) : (Data(), 401)
        }
        await #expect(throws: InboxError.reauthRequired) { _ = try await makeGmail(t).inboxUnreadCount() }
        #expect(t.requests.filter { $0.url!.host == "gmail.test" }.count == 2)
    }

    @Test func serverErrorSurfacesStatus() async {
        let t = StubTransport { _ in (Data(), 503) }
        await #expect(throws: InboxError.http(503)) { _ = try await makeGmail(t).inboxUnreadCount() }
    }

    @Test func unreadRefsDedupeThreadsKeepOrderAndLimit() async throws {
        let t = StubTransport { _ in
            (jsonData(["messages": [["id": "m1", "threadId": "t1"], ["id": "m2", "threadId": "t1"],
                                    ["id": "m3", "threadId": "t2"], ["id": "m4", "threadId": "t3"]]]), 200)
        }
        let refs = try await makeGmail(t).unreadRefs(limit: 2)
        #expect(refs == [MessageRef(id: "m1", threadId: "t1"), MessageRef(id: "m3", threadId: "t2")])
        let query = URLComponents(url: t.requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.filter { $0.name == "labelIds" }.compactMap(\.value).sorted() == ["INBOX", "UNREAD"])
    }

    @Test func unreadRefsEmptyWhenNoMessagesKey() async throws {
        let t = StubTransport { _ in (jsonData([String: Any]()), 200) }
        #expect(try await makeGmail(t).unreadRefs(limit: 5).isEmpty)
    }

    @Test func historyUnchangedWhenNoRecords() async throws {
        let t = StubTransport { _ in (jsonData(["historyId": "205"]), 200) }
        #expect(try await makeGmail(t).history(since: "200") == .unchanged(historyId: "205"))
        let query = URLComponents(url: t.requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.first { $0.name == "startHistoryId" }?.value == "200")
        #expect(query.first { $0.name == "labelId" }?.value == "INBOX")
        #expect(query.filter { $0.name == "historyTypes" }.count == 4)
    }

    @Test func historyChangedWhenRecordsPresent() async throws {
        let t = StubTransport { _ in (jsonData(["historyId": "206", "history": [["id": "201"]]]), 200) }
        #expect(try await makeGmail(t).history(since: "200") == .changed(historyId: "206", added: []))
    }

    @Test func historyExpiredOn404() async throws {
        let t = StubTransport { _ in (Data(), 404) }
        #expect(try await makeGmail(t).history(since: "1") == .expired)
    }

    @Test func metadataParsesHeadersAndDate() async throws {
        let t = StubTransport { _ in
            (jsonData(["internalDate": "1700000000000",
                       "payload": ["headers": [["name": "FROM", "value": "Jane <j@x.com>"], ["name": "subject", "value": "Hi"]]]]), 200)
        }
        let meta = try await makeGmail(t).metadata(of: MessageRef(id: "m1", threadId: "t1"))
        let thread = meta.thread
        #expect(thread == UnreadThread(id: "t1", messageID: "m1", from: "Jane <j@x.com>", subject: "Hi",
                                       date: Date(timeIntervalSince1970: 1_700_000_000)))
        #expect(t.requests[0].url!.path == "/v1/users/me/messages/m1")
    }

    @Test func emptySubjectGetsPlaceholder() async throws {
        let t = StubTransport { _ in (jsonData(["internalDate": "1", "payload": ["headers": []]]), 200) }
        let thread = try await makeGmail(t).metadata(of: MessageRef(id: "m", threadId: "t")).thread
        #expect(thread.subject == "(no subject)")
    }

    @Test func metadataExposesLabels() async throws {
        let t = StubTransport { _ in (jsonData(["internalDate": "1", "labelIds": ["INBOX", "UNREAD"], "payload": ["headers": []]]), 200) }
        let meta = try await makeGmail(t).metadata(of: MessageRef(id: "m", threadId: "t"))
        #expect(meta.labelIds == ["INBOX", "UNREAD"])
        #expect(meta.isUnreadInbox)
        let read = MessageMeta(thread: meta.thread, labelIds: ["INBOX"])
        #expect(!read.isUnreadInbox)
    }

    @Test func historyCollectsAddedMessagesAcrossPagesWithoutDuplicates() async throws {
        let t = StubTransport { r in
            let token = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "pageToken" }?.value
            if token == nil {
                return (jsonData(["historyId": "300", "nextPageToken": "p2",
                                  "history": [["id": "1", "messagesAdded": [["message": ["id": "a", "threadId": "ta"]]]]]]), 200)
            }
            return (jsonData(["historyId": "300", "history": [
                ["id": "2", "messagesAdded": [["message": ["id": "a", "threadId": "ta"]], ["message": ["id": "b", "threadId": "tb"]]]],
                ["id": "3", "labelsRemoved": [["message": ["id": "c", "threadId": "tc"]]]],
            ]]), 200)
        }
        let delta = try await makeGmail(t).history(since: "1")
        #expect(delta == .changed(historyId: "300", added: [MessageRef(id: "a", threadId: "ta"), MessageRef(id: "b", threadId: "tb")]))
        #expect(t.requests.count == 2)
    }

    @Test func markReadRemovesUnreadLabelFromTheThread() async throws {
        let t = StubTransport { _ in (jsonData(["id": "t1"]), 200) }
        try await makeGmail(t).markRead(threadId: "t1")
        let r = t.requests[0]
        #expect(r.httpMethod == "POST")
        #expect(r.url!.path == "/v1/users/me/threads/t1/modify")
        #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
        #expect(body["removeLabelIds"] as? [String] == ["UNREAD"])
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
    }

    @Test func trashPostsToTheTrashEndpoint() async throws {
        let t = StubTransport { _ in (jsonData(["id": "t1"]), 200) }
        try await makeGmail(t).trash(threadId: "t1")
        #expect(t.requests[0].httpMethod == "POST")
        #expect(t.requests[0].url!.path == "/v1/users/me/threads/t1/trash")
    }

    @Test func actionFailureSurfacesStatus() async {
        let t = StubTransport { _ in (Data(), 403) }
        await #expect(throws: InboxError.http(403)) { try await makeGmail(t).markRead(threadId: "t1") }
        await #expect(throws: InboxError.http(403)) { try await makeGmail(t).trash(threadId: "t1") }
    }

    @Test func actionRetriesOnceAfterUnauthorized() async throws {
        let t = StubTransport { r in
            if r.url!.host == "oauth2.googleapis.com" { return (jsonData(["access_token": "new", "expires_in": 3600]), 200) }
            return r.value(forHTTPHeaderField: "Authorization") == "Bearer tok" ? (Data(), 401) : (jsonData(["id": "t"]), 200)
        }
        try await makeGmail(t).markRead(threadId: "t1")
        #expect(t.requests.filter { $0.url!.host == "gmail.test" }.count == 2)
    }

    @Test func markAllReadPagesThenBatchesInChunksOfAThousand() async throws {
        let t = StubTransport { r in
            if r.url!.path.hasSuffix("/batchModify") { return (Data(), 204) }
            let token = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "pageToken" }?.value
            let page = Int(token ?? "0")!
            let ids = (page * 500..<(page + 1) * 500).map { ["id": "m\($0)", "threadId": "t\($0)"] }
            var o: [String: Any] = ["messages": ids]
            if page < 4 { o["nextPageToken"] = "\(page + 1)" }
            return (jsonData(o), 200)
        }
        let n = try await makeGmail(t).markAllRead()
        #expect(n == 2500)
        let batches = t.requests.filter { $0.url!.path.hasSuffix("/batchModify") }.map {
            try! JSONSerialization.jsonObject(with: $0.httpBody!) as! [String: Any]
        }
        #expect(batches.map { ($0["ids"] as! [String]).count } == [1000, 1000, 500])
        #expect(batches.allSatisfy { $0["removeLabelIds"] as? [String] == ["UNREAD"] })
        #expect(batches[0]["ids"] as? [String] == (0..<1000).map { "m\($0)" })
        let gets = t.requests.filter { $0.httpMethod == "GET" }
        #expect(gets.count == 5)
        let first = URLComponents(url: gets[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(first.first { $0.name == "maxResults" }?.value == "500")
    }

    @Test func markAllReadWithNothingUnreadSendsNoBatch() async throws {
        let t = StubTransport { _ in (jsonData([String: Any]()), 200) }
        #expect(try await makeGmail(t).markAllRead() == 0)
        #expect(t.requests.filter { $0.url!.path.hasSuffix("/batchModify") }.isEmpty)
    }

    @Test func noContentResponseCountsAsSuccess() async throws {
        let t = StubTransport { _ in (Data(), 204) }
        try await makeGmail(t).markRead(threadId: "t1")
    }

    private func batchBodies(_ t: StubTransport) -> [[String: Any]] {
        t.requests.filter { $0.url!.path.hasSuffix("/batchModify") }.map { try! JSONSerialization.jsonObject(with: $0.httpBody!) as! [String: Any] }
    }

    private func spamStub(ids: [String]) -> StubTransport {
        StubTransport { r in
            if r.url!.path.hasSuffix("/batchModify") { return (Data(), 204) }
            return (jsonData(ids.isEmpty ? [:] : ["messages": ids.map { ["id": $0, "threadId": "t\($0)"] }]), 200)
        }
    }

    @Test func spamSummaryReadsUnreadAndTotal() async throws {
        let t = StubTransport { _ in (jsonData(["threadsUnread": 111, "threadsTotal": 250]), 200) }
        let summary = try await makeGmail(t).spamSummary()
        #expect(summary == SpamSummary(unread: 111, total: 250))
        #expect(t.requests[0].url!.path.hasSuffix("/labels/SPAM"))
    }

    @Test func markSpamReadListsUnreadSpamIncludingSpamFolderAndRemovesUnread() async throws {
        let t = spamStub(ids: ["a", "b"])
        #expect(try await makeGmail(t).markSpamRead() == 2)
        let query = URLComponents(url: t.requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.filter { $0.name == "labelIds" }.compactMap(\.value).sorted() == ["SPAM", "UNREAD"])
        #expect(query.first { $0.name == "includeSpamTrash" }?.value == "true")
        let body = batchBodies(t)
        #expect(body.count == 1)
        #expect(body[0]["ids"] as? [String] == ["a", "b"])
        #expect(body[0]["removeLabelIds"] as? [String] == ["UNREAD"])
        #expect(body[0]["addLabelIds"] == nil)
    }

    @Test func trashSpamMovesEverySpamMessageToTrash() async throws {
        let t = spamStub(ids: ["a"])
        #expect(try await makeGmail(t).trashSpam() == 1)
        let query = URLComponents(url: t.requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.filter { $0.name == "labelIds" }.compactMap(\.value) == ["SPAM"])
        let body = batchBodies(t)[0]
        #expect(body["addLabelIds"] as? [String] == ["TRASH"])
        #expect(Set(body["removeLabelIds"] as? [String] ?? []) == ["SPAM", "UNREAD"])
    }

    @Test func emptySpamSendsNoBatch() async throws {
        let t = spamStub(ids: [])
        #expect(try await makeGmail(t).trashSpam() == 0)
        #expect(batchBodies(t).isEmpty)
    }

    @Test func inboxBulkReadDoesNotAskForSpamFolders() async throws {
        let t = spamStub(ids: ["a"])
        try await makeGmail(t).markAllRead()
        let query = URLComponents(url: t.requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.first { $0.name == "includeSpamTrash" } == nil)
    }

    @Test func spamThreadsListsTheSpamFolderOncePerThreadWithUnreadFlags() async throws {
        let t = StubTransport { r in
            let path = r.url!.path
            if path.hasSuffix("/messages") {
                return (jsonData(["messages": [
                    ["id": "m1", "threadId": "t1"], ["id": "m1b", "threadId": "t1"],
                    ["id": "m2", "threadId": "t2"], ["id": "m3", "threadId": "t3"],
                ]]), 200)
            }
            let id = String(path.split(separator: "/").last!)
            if id == "m3" { return (Data(), 404) }
            let labels = id == "m1" ? ["SPAM", "UNREAD"] : ["SPAM"]
            return (jsonData(["id": id, "internalDate": "1700000000000", "labelIds": labels,
                              "payload": ["headers": [["name": "From", "value": "Spammer <s@bad.example>"],
                                                      ["name": "Subject", "value": "Subject \(id)"]]]]), 200)
        }
        let spam = try await makeGmail(t).spamThreads(limit: 5)
        #expect(spam.map(\.thread.id) == ["t1", "t2"])
        #expect(spam.map(\.isUnread) == [true, false])
        #expect(spam[0].thread.subject == "Subject m1")
        let query = URLComponents(url: t.requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.filter { $0.name == "labelIds" }.compactMap(\.value) == ["SPAM"])
        #expect(query.first { $0.name == "includeSpamTrash" }?.value == "true")
        #expect(t.requests.filter { $0.url!.path.contains("/messages/m1b") }.isEmpty)
    }

    @Test func spamThreadsStopsAtTheLimit() async throws {
        let t = StubTransport { r in
            if r.url!.path.hasSuffix("/messages") {
                return (jsonData(["messages": (0..<10).map { ["id": "m\($0)", "threadId": "t\($0)"] }]), 200)
            }
            return (jsonData(["id": "x", "labelIds": ["SPAM"], "payload": ["headers": []]]), 200)
        }
        #expect(try await makeGmail(t).spamThreads(limit: 3).count == 3)
    }

    @Test func notSpamMovesTheThreadToTheInbox() async throws {
        let t = StubTransport { _ in (jsonData(["id": "t1"]), 200) }
        try await makeGmail(t).notSpam(threadId: "t1")
        let request = t.requests[0]
        #expect(request.url!.path.hasSuffix("/threads/t1/modify"))
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        #expect(body["addLabelIds"] as? [String] == ["INBOX"])
        #expect(body["removeLabelIds"] as? [String] == ["SPAM"])
    }

    private final class ConcurrencyProbe: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var inFlight = 0
        private(set) var peak = 0

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            lock.withLock { inFlight += 1; peak = max(peak, inFlight) }
            try await Task.sleep(nanoseconds: 20_000_000)
            lock.withLock { inFlight -= 1 }
            let id = request.url!.lastPathComponent
            return (jsonData(["id": id, "labelIds": ["INBOX"], "payload": ["headers": []]]), 200)
        }
    }

    @Test func metadataBatchKeepsOrderAndNeverExceedsTheConcurrencyLimit() async throws {
        let probe = ConcurrencyProbe()
        let tokens = TokenProvider(client: testClient, refreshToken: "r", transport: probe,
                                   initial: TokenGrant(accessToken: "tok", refreshToken: nil, expiresIn: 3600))
        let client = GmailClient(tokens: tokens, transport: probe, base: gmailBase)
        let refs = (0..<20).map { MessageRef(id: "m\($0)", threadId: "t\($0)") }
        let metas = try await client.metadata(for: refs, concurrency: 4)
        #expect(metas.compactMap { $0?.thread.messageID } == refs.map(\.id))
        #expect(probe.peak <= 4)
        #expect(probe.peak > 1)
    }

    @Test func listingsAndMetadataAskForPartialResponses() async throws {
        let t = StubTransport { r in
            if r.url!.path.hasSuffix("/messages") { return (jsonData(["messages": [["id": "m1", "threadId": "t1"]]]), 200) }
            return (jsonData(["id": "m1", "labelIds": ["INBOX"], "payload": ["headers": []]]), 200)
        }
        let client = makeGmail(t)
        _ = try await client.inboxRefs(limit: 5)
        _ = try await client.unreadRefs(limit: 5)
        _ = try await client.unreadThreadIDs()
        _ = try await client.metadata(of: MessageRef(id: "m1", threadId: "t1"))
        let fields = t.requests.compactMap { r in
            URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems?.first { $0.name == "fields" }?.value
        }
        #expect(fields == ["messages(id,threadId)", "messages(id,threadId)", "messages(threadId)", "id,internalDate,labelIds,payload/headers"])
    }
}
