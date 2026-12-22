import XCTest
import DecisionInboxCore

final class ReminderSchedulerTests: XCTestCase {
    let db = try! InboxStore(path: ":memory:")
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10))!

    func add(_ priority: ItemPriority) throws -> DecisionItem {
        try db.upsertItem(.init(dedupeKey: priority.label, source: .manual, priority: priority, title: "确认"), now: now).item
    }

    func testNudgesRespectCreationAndPreviousReminder() throws {
        let id = try add(.p0).id
        _ = try add(.p1)
        _ = try add(.p2)
        let scheduler = ReminderScheduler(store: db)
        var reasons = [String]()
        scheduler.onRemind = { _, reason in reasons.append(reason) }
        for seconds in [1, 299, 300, 301, 599, 1800] {
            scheduler.tick(now: now.addingTimeInterval(Double(seconds)))
        }
        XCTAssertEqual(reasons, ["nudge_p0","nudge_p0","nudge_p1"])
        XCTAssertEqual(try db.item(id: id)?.remindCount, 2)
    }

    func testWakeOnceWithoutSimultaneousNudge() throws {
        let item = try add(.p0)
        let end = now.addingTimeInterval(600)
        try db.snoozeItem(id: item.id, until: end)
        let scheduler = ReminderScheduler(store: db)
        var reasons = [String]()
        scheduler.onRemind = { _, reason in reasons.append(reason) }
        scheduler.tick(now: end)
        scheduler.tick(now: end.addingTimeInterval(1))
        XCTAssertEqual(reasons, ["snooze_expired"])
        XCTAssertEqual(try db.item(id: item.id)?.status, .pending)
    }

    func testDNDWakesSilentlyAndEndsWithOneDigest() throws {
        let item = try add(.p0)
        try db.snoozeItem(id: item.id, until: now)
        var settings = AppSettings()
        let end = now.addingTimeInterval(900)
        settings.dndUntil = end
        let scheduler = ReminderScheduler(store: db, settings: settings)
        var reasons = [String]()
        scheduler.onDigest = { items, reason in
            XCTAssertEqual(items.map(\.id), [item.id])
            reasons.append(reason)
        }
        scheduler.onRemind = { _, reason in reasons.append(reason) }
        scheduler.tick(now: end.addingTimeInterval(-1))
        XCTAssertEqual(try db.item(id: item.id)?.status, .pending)
        XCTAssertTrue(reasons.isEmpty)
        scheduler.tick(now: end)
        scheduler.tick(now: end.addingTimeInterval(1))
        XCTAssertEqual(reasons, ["dnd_ended"])
    }

    func testDailyToleranceAndDeduplication() throws {
        _ = try add(.p2)
        let scheduler = ReminderScheduler(store: db)
        var reasons = [String]()
        scheduler.onDigest = { _, reason in reasons.append(reason) }
        for minutes in [104, 105, 109, 450, 451, 1440+109, 1440+455] {
            scheduler.tick(now: now.addingTimeInterval(Double(minutes * 60)))
        }
        XCTAssertEqual(reasons, ["daily_digest:11:45", "daily_digest:17:30", "daily_digest:11:45"])
    }

    func testFocusAndHookInspection() throws {
        var item = try add(.p0)
        for (source, bundle) in [(ItemSource.agyDesktop,"com.google.antigravity"), (.dingtalkTodo,"com.alibaba.DingTalkMac"),
                                 (.agyCLI,"com.mitchellh.ghostty")] {
            item.source = source
            item.jump.bundleId = TerminalAppMapper.bundleId(for: "ghostty")
            var settings = AppSettings()
            XCTAssertTrue(ReminderScheduler.shouldSuppressPopup(for: item, frontmostBundleId: bundle, settings: settings))
            XCTAssertFalse(ReminderScheduler.shouldSuppressPopup(for: item, frontmostBundleId: nil, settings: settings))
            settings.suppressWhenSourceFocused = false
            XCTAssertFalse(ReminderScheduler.shouldSuppressPopup(for: item, frontmostBundleId: bundle, settings: settings))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"decision-inbox":{"PreToolUse":[{"hooks":[{"command":"hook"}]}],"PreInvocation":[],"Stop":[{"command":"hook"}]}}"#.utf8).write(to: url)
        let status = HookInspector.checkAGYHookStatus(hooksPath: url.path)
        XCTAssertTrue(status.exists && status.preToolUse && status.stop)
        XCTAssertFalse(status.preInvocation)
    }
}
