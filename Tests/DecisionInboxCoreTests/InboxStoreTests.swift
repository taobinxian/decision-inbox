import XCTest
import DecisionInboxCore

final class InboxStoreTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1700000000)
    func payload(_ key: String, _ p: ItemPriority = .p1, _ source: ItemSource = .manual) -> UpsertItemPayload {
        UpsertItemPayload(dedupeKey: key, source: source, priority: p, title: key)
    }

    func testEmptyCountsAndBlankIdentifierFallback() throws {
        let db = try InboxStore(path: ":memory:")
        let counts = try db.counts()
        XCTAssertEqual([counts.pending, counts.p0Pending, counts.snoozed, counts.resolvedToday], [0,0,0,0])
        let item = try db.upsertItem(payload("valid")).item
        XCTAssertEqual(item.summary, "")
        XCTAssertNil(try db.resolveItem(id: " ", dedupeKey: "\n"))
        XCTAssertEqual(try db.resolveItem(id: " \t", dedupeKey: "valid")?.id, item.id)
    }

    func testIdempotencyAndOnlyEscalationBreaksSnooze() throws {
        let db = try InboxStore(path: ":memory:")
        var input = payload("a")
        let first = try db.upsertItem(input, now: now)
        XCTAssertTrue(first.isNew && first.shouldNotify)
        XCTAssertEqual(first.item.status, .pending)
        let id = first.item.id
        input.title = "变更"
        input.contextMeta = ["项目": "应用"]
        let update = try db.upsertItem(input)
        XCTAssertEqual(update.item.id, id)
        XCTAssertEqual(update.item.title, input.title)
        XCTAssertEqual(try db.item(id: id)?.contextMeta, input.contextMeta)
        XCTAssertFalse(update.isNew || update.shouldNotify)
        let until = now.addingTimeInterval(60)
        _ = try db.snoozeItem(id: id, until: until)
        XCTAssertEqual(try db.upsertItem(input).item.snoozeUntil, until)
        input.priority = .p0
        let wake = try db.upsertItem(input)
        XCTAssertTrue(wake.shouldNotify && !wake.isNew)
        XCTAssertNil(wake.item.snoozeUntil)
        XCTAssertEqual(wake.item.status, .pending)
        _ = try db.snoozeItem(id: id, until: until)
        XCTAssertFalse(try db.upsertItem(input).shouldNotify)
        XCTAssertTrue(try db.wakeExpiredSnoozed(now: now).isEmpty)
        XCTAssertEqual(try db.wakeExpiredSnoozed(now: until).map(\.id), [id])
        XCTAssertNil(try db.item(id: id)?.snoozeUntil)
    }

    func testTerminalStatesRequireExplicitReopenAndResetReminders() throws {
        let db = try InboxStore(path: ":memory:")
        for key in ["resolved", "dismissed"] {
            var p = payload(key)
            let id = try db.upsertItem(p, now: now).item.id
            XCTAssertEqual(try db.markReminded(id: id, at: now)?.remindCount, 1)
            let closed = try key == "resolved" ? db.resolveItem(dedupeKey: key) : db.dismissItem(id: id)
            XCTAssertEqual(closed?.status.rawValue, key)
            p.title = "new"
            let unchanged = try db.upsertItem(p)
            XCTAssertEqual(unchanged.item, closed)
            XCTAssertFalse(unchanged.shouldNotify || unchanged.isNew)
            p.reopenIfResolved = true
            let fresh = try db.upsertItem(p, now: now.addingTimeInterval(42))
            XCTAssertTrue(fresh.isNew && fresh.shouldNotify)
            XCTAssertEqual(fresh.item.id, id)
            XCTAssertEqual(fresh.item.title, "new")
            XCTAssertEqual(fresh.item.createdAt, now.addingTimeInterval(42))
            XCTAssertNil(fresh.item.resolvedBy)
            XCTAssertNil(fresh.item.lastRemindedAt)
            XCTAssertEqual(fresh.item.remindCount, 0)
            _ = try db.dismissItem(id: id)
            XCTAssertEqual(try db.reopenItem(id: id)?.status, .pending)
        }
    }

    func testScopedAutoResolutionOrderingCountsAndPrune() throws {
        let db = try InboxStore(path: ":memory:")
        let a = try db.upsertItem(payload("a", .p1, .dingtalkTodo), now: now).item
        let b = try db.upsertItem(payload("b", .p0, .dingtalkOA)).item
        let c = try db.upsertItem(payload("c", .p1, .dingtalkTodo)).item
        let d = try db.upsertItem(payload("d", .p1, .dingtalkTodo)).item
        XCTAssertEqual(try db.listItems(filter: InboxFilter(limit: 2)).map(\.id), [b.id,a.id])
        _ = try db.snoozeItem(id: c.id, until: .distantFuture)
        XCTAssertEqual(try db.counts().snoozed, 1)
        _ = try db.dismissItem(id: d.id, now: now)
        let gone = try db.autoResolveMissing(source: .dingtalkTodo, activeDedupeKeys: ["a"])
        XCTAssertEqual(gone.map(\.id), [c.id])
        XCTAssertEqual(gone.first?.resolvedBy, "auto")
        let counts = try db.counts()
        XCTAssertEqual(counts.pending, 2)
        XCTAssertEqual(counts.p0Pending, 1)
        XCTAssertEqual(counts.resolvedToday, 1)
        XCTAssertEqual(try db.listItems(filter: .init(statuses: [.resolved,.dismissed])).map(\.id), [c.id,d.id])
        XCTAssertEqual(try db.pruneHistory(), 1)
        XCTAssertNotNil(try db.item(dedupeKey: "a"))
        XCTAssertNil(try db.item(id: d.id))
    }

    func testDiskPersistenceAndBackwardsCompatibleSettings() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("inbox.db").path
        _ = try InboxStore(path: path).upsertItem(payload("a"))
        XCTAssertEqual(try InboxStore(path: path).item(dedupeKey: "a")?.title, "a")
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"httpPort":123}"#.utf8))
        var expected = AppSettings()
        expected.httpPort = 123
        XCTAssertEqual(settings, expected)
        let storage = SettingsStore(url: dir.appendingPathComponent("settings.json"))
        try storage.save(settings)
        XCTAssertEqual(try storage.load(), settings)
        let payload = try JSONDecoder().decode(UpsertItemPayload.self, from: Data(#"{"dedupeKey":"abc","source":"manual","priority":"P1","title":"ok","jump":{"workspace_path":"x","bundleId":"y"}}"#.utf8))
        XCTAssertEqual(payload.jump, JumpAction(bundleId: "y", workspacePath: "x"))
        XCTAssertEqual(payload.priority, .p1)
        XCTAssertFalse(payload.reopenIfResolved)
    }
}
