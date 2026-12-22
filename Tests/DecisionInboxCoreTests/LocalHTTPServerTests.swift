import XCTest
import Network
import DecisionInboxCore

final class LocalHTTPServerTests: XCTestCase {
    let db = try! InboxStore(path: ":memory:")
    lazy var server = LocalHTTPServer(store: db, port: 0)

    func start() async throws -> UInt16 {
        try server.start()
        for _ in 0..<200 {
            if let port = server.actualPort { return port }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return try XCTUnwrap(server.actualPort)
    }

    func testEndpointsAndCallbacks() async throws {
        var events = [String]()
        server.onItemUpserted = { _ in events.append("add") }
        server.onItemResolved = { _ in events.append("resolve") }
        server.onItemSnoozed = { _ in events.append("snooze") }
        server.onSyncDingTalkRequested = { events.append("sync") }
        let port = try await start()
        defer { server.stop() }
        func request(_ path: String, _ body: String? = nil, status: Int = 200) async throws -> [String: Any] {
            var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/" + path)!)
            req.timeoutInterval = 3
            if let body {
                req.httpMethod = "POST"
                req.httpBody = Data(body.utf8)
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data,response) = try await URLSession.shared.data(for: req)
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            XCTAssertEqual(http.statusCode, status)
            XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let payload = #"{"dedupe_key":"测试","priority":0,"title":"请确认🚀","source":"agy_cli","context_meta":{"项目":"中文"},"jump":{"type":"terminal","term_program":"ghostty"},"reopen_if_resolved":true}"#
        let posted = try await request("items", payload)
        XCTAssertEqual(posted["isNew"] as? Bool, true)
        let id = try XCTUnwrap((posted["item"] as? [String: Any])?["id"] as? String)
        let repeatPost = try await request("items", payload)
        XCTAssertEqual(repeatPost["shouldNotify"] as? Bool, false)
        let health = try await request("health")
        XCTAssertEqual(health["version"] as? String, "1.0.0")
        XCTAssertEqual(health["p0PendingCount"] as? Int, 1)
        let list = try await request("items?status=pending&source=all&limit=100")
        XCTAssertEqual((list["items"] as? [[String: Any]])?.first?["title"] as? String, "请确认🚀")
        XCTAssertEqual(try db.item(id: id)?.jump.termProgram, "ghostty")
        _ = try await request("items/snooze", #"{"id":"\#(id)","minutes":15}"#)
        XCTAssertEqual(try db.item(id: id)?.status, .snoozed)
        _ = try await request("items/resolve", #"{"id":" \n","dedupe_key":"\t"}"#, status: 400)
        let resolved = try await request("items/resolve", #"{"id":"","dedupe_key":"测试","resolved_by":"auto"}"#)
        XCTAssertEqual(resolved["resolved"] as? Bool, true)
        XCTAssertEqual(try db.item(id: id)?.resolvedBy, "auto")
        let miss = try await request("items/resolve", #"{"dedupeKey":"missing"}"#)
        XCTAssertEqual(miss["resolved"] as? Bool, false)
        let sync = try await request("sync/dingtalk", #"{"force":true,"count":1,"nested":{"ids":[1]}}"#)
        XCTAssertEqual(sync["scheduled"] as? Bool, true)
        _ = try await request("sync/dingtalk", "[]", status: 400)
        _ = try await request("sync/dingtalk", "{", status: 400)
        _ = try await request("items", #"{"dedupeKey":" \n","title":"ok","source":"manual","priority":1}"#, status: 400)
        _ = try await request("items", #"{"dedupeKey":"ok","title":" \t","source":"manual","priority":1}"#, status: 400)
        _ = try await request("items", "{", status: 400)
        _ = try await request("unknown", status: 404)
        XCTAssertEqual(events, ["add","snooze","resolve","sync"])
    }

    func testUTF8SplitMidCharacterAndTrailingBytes() async throws {
        let port = try await start()
        defer { server.stop() }
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: .global())
        defer { connection.cancel() }
        let body = Data(#"{"dedupe_key":"key","source":"manual","priority":"p2","title":"中"}"#.utf8)
        let headers = Data("POST /v1/items HTTP/1.1\r\nHost: localhost\r\ncontent-length: \(body.count)\r\n\r\n".utf8)
        connection.send(content: headers + body.dropLast(4), completion: .idempotent)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(try db.item(dedupeKey: "key"))
        connection.send(content: body.suffix(4) + Data("extra".utf8), completion: .idempotent)
        for _ in 0..<100 {
            if try db.item(dedupeKey: "key") != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(try db.item(dedupeKey: "key")?.title, "中")
    }
}
