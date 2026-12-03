import Foundation
import Testing
@testable import InboxCore

struct InboxListerTests {
    private final class Server: @unchecked Sendable {
        let lock = NSLock()
        var inbox: [(id: String, thread: String)]
        var unread: Set<String>
        var gets: [String] = []
        init(inbox: [(String, String)], unread: Set<String>) {
            self.inbox = inbox.map { (id: $0.0, thread: $0.1) }
            self.unread = unread
        }

        func transport() -> StubTransport {
            StubTransport { [self] r in
                let path = r.url!.path
                let query = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems ?? []
                if path.hasSuffix("/messages") {
                    let wantsUnread = query.contains { $0.name == "labelIds" && $0.value == "UNREAD" }
                    let rows = lock.withLock { wantsUnread ? inbox.filter { unread.contains($0.thread) } : inbox }
                    return (jsonData(["messages": rows.map { ["id": $0.id, "threadId": $0.thread] }]), 200)
                }
                let id = String(path.split(separator: "/").last!)
                lock.withLock { gets.append(id) }
                return (jsonData(["id": id, "internalDate": "1700000000000", "labelIds": ["INBOX"],
                                  "payload": ["headers": [["name": "From", "value": "S <s@x.example>"],
                                                          ["name": "Subject", "value": "Subject \(id)"]]]]), 200)
            }
        }
    }

    @Test func listsReadAndUnreadInboxThreadsNewestFirstUpToTheLimit() async throws {
        let server = Server(inbox: [("m1", "t1"), ("m2", "t2"), ("m2b", "t2"), ("m3", "t3")], unread: ["t2"])
        let lister = InboxLister(client: makeGmail(server.transport()))
        let list = try await lister.load(limit: 2)
        #expect(list.map(\.thread.id) == ["t1", "t2"])
        #expect(list.map(\.isUnread) == [false, true])
        #expect(list[1].thread.subject == "Subject m2")
    }

    @Test func fetchesMetadataOnlyForMessagesItHasNotSeen() async throws {
        let server = Server(inbox: [("m1", "t1"), ("m2", "t2")], unread: ["t1"])
        let lister = InboxLister(client: makeGmail(server.transport()))
        _ = try await lister.load(limit: 10)
        #expect(server.gets.sorted() == ["m1", "m2"])
        server.inbox.insert((id: "m0", thread: "t0"), at: 0)
        server.unread = ["t2"]
        let list = try await lister.load(limit: 10)
        #expect(server.gets.sorted() == ["m0", "m1", "m2"])
        #expect(list.map(\.thread.id) == ["t0", "t1", "t2"])
        #expect(list.map(\.isUnread) == [false, false, true])
    }

    @Test func forgetsMessagesThatLeftTheWindow() async throws {
        let server = Server(inbox: [("m1", "t1"), ("m2", "t2")], unread: [])
        let lister = InboxLister(client: makeGmail(server.transport()))
        _ = try await lister.load(limit: 10)
        server.inbox = [(id: "m2", thread: "t2")]
        _ = try await lister.load(limit: 10)
        server.inbox = [(id: "m1", thread: "t1"), (id: "m2", thread: "t2")]
        _ = try await lister.load(limit: 10)
        #expect(server.gets.filter { $0 == "m1" }.count == 2)
    }

    @Test func asksForTheInboxAndForTheUnreadSubset() async throws {
        let server = Server(inbox: [("m1", "t1")], unread: [])
        let t = server.transport()
        _ = try await InboxLister(client: makeGmail(t)).load(limit: 5)
        let lists = t.requests.filter { $0.url!.path.hasSuffix("/messages") }.map {
            URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)!.queryItems!.filter { $0.name == "labelIds" }.compactMap(\.value).sorted()
        }
        #expect(lists == [["INBOX"], ["INBOX", "UNREAD"]])
    }
}
