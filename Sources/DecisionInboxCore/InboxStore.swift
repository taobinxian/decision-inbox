import Foundation
import SQLite3

public final class InboxStore: @unchecked Sendable {
    private let queue = DispatchQueue(label: "DecisionInbox.store")
    private let db: OpaquePointer
    private typealias Row = OpaquePointer

    public init(path: String? = nil) throws {
        let path = path ?? SettingsStore.directory.appendingPathComponent("inbox.db").path
        if path != ":memory:" {
            try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
        }
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw CocoaError(.fileWriteUnknown)
        }
        db = handle
        try execute("PRAGMA busy_timeout=3000")
        if path != ":memory:" { try execute("PRAGMA journal_mode=WAL") }
        try execute("""
            CREATE TABLE IF NOT EXISTS items (
              id TEXT PRIMARY KEY, dedupe_key TEXT UNIQUE NOT NULL, source TEXT NOT NULL,
              priority INTEGER NOT NULL, title TEXT NOT NULL, summary TEXT NOT NULL,
              context_meta_json TEXT NOT NULL, jump_json TEXT NOT NULL, status TEXT NOT NULL,
              resolved_by TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL,
              last_reminded_at REAL, snooze_until REAL, remind_count INTEGER NOT NULL DEFAULT 0
            )
            """)
        try execute("CREATE INDEX IF NOT EXISTS items_status_priority ON items(status, priority, created_at)")
    }

    deinit { sqlite3_close(db) }

    private var failure: NSError {
        NSError(domain: "DecisionInbox.SQLite", code: Int(sqlite3_errcode(db)),
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    private func query<T>(_ sql: String, _ values: [Any?], map: (Row) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let i = Int32(offset + 1)
            let rc: Int32
            switch value {
            case let text as String:
                rc = sqlite3_bind_text(statement, i, text, Int32(text.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let date as Date: rc = sqlite3_bind_double(statement, i, date.timeIntervalSince1970)
            case let n as Int: rc = sqlite3_bind_int64(statement, i, Int64(n))
            case nil: rc = sqlite3_bind_null(statement, i)
            default: throw CocoaError(.coderInvalidValue)
            }
            guard rc == SQLITE_OK else { throw failure }
        }
        var result = [T]()
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(try map(statement))
            case SQLITE_DONE: return result
            default: throw failure
            }
        }
    }

    private func execute(_ sql: String, _ values: [Any?] = []) throws {
        _ = try query(sql, values) { _ in () }
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try queue.sync {
            try execute("BEGIN IMMEDIATE")
            do {
                let result = try body()
                try execute("COMMIT")
                return result
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
    }

    private func rows(_ sql: String, _ values: [Any?]) throws -> [DecisionItem] {
        try query(sql, values) { row in
            func text(_ i: Int32) -> String {
                let size = Int(sqlite3_column_bytes(row, i))
                guard let ptr = sqlite3_column_text(row, i), size > 0 else { return "" }
                return String(decoding: UnsafeBufferPointer(start: ptr, count: size), as: UTF8.self)
            }
            func date(_ i: Int32) -> Date? {
                sqlite3_column_type(row, i) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(row, i))
            }
            guard let source = ItemSource(rawValue: text(2)),
                  let priority = ItemPriority(rawValue: Int(sqlite3_column_int(row, 3))),
                  let status = ItemStatus(rawValue: text(8)),
                  let created = date(10), let updated = date(11) else { throw CocoaError(.fileReadCorruptFile) }
            return try DecisionItem(
                id: text(0), dedupeKey: text(1), source: source, priority: priority, title: text(4), summary: text(5),
                contextMeta: JSONDecoder().decode([String: String].self, from: Data(text(6).utf8)),
                jump: JSONDecoder().decode(JumpAction.self, from: Data(text(7).utf8)),
                status: status, resolvedBy: sqlite3_column_type(row, 9) == SQLITE_NULL ? nil : text(9),
                createdAt: created, updatedAt: updated, lastRemindedAt: date(12), snoozeUntil: date(13),
                remindCount: Int(sqlite3_column_int64(row, 14)))
        }
    }

    private static let reset = """
        status='pending', resolved_by=NULL, created_at=?, last_reminded_at=NULL, snooze_until=NULL, remind_count=0
        """

    @discardableResult
    public func upsertItem(_ payload: UpsertItemPayload, now: Date = Date()) throws -> UpsertResult {
        try transaction {
            let key = payload.dedupeKey
            let existing = try rows("SELECT * FROM items WHERE dedupe_key=?", [key]).first
            let closed = existing?.status == .resolved || existing?.status == .dismissed
            if let existing, closed && !payload.reopenIfResolved {
                return UpsertResult(item: existing, isNew: false, shouldNotify: false)
            }
            let wake = existing?.status == .snoozed && payload.priority == .p0 && existing?.priority != .p0
            let meta = String(decoding: try JSONEncoder().encode(payload.contextMeta), as: UTF8.self)
            let jump = String(decoding: try JSONEncoder().encode(payload.jump), as: UTF8.self)
            let content: [Any?] = [payload.priority.rawValue, payload.title, payload.summary, meta, jump]
            let result: [DecisionItem]
            if let existing {
                let extra = closed ? ", \(Self.reset)" : wake ? ", status='pending', snooze_until=NULL" : ""
                var args = content + [now]
                if closed { args.append(now) }
                args.append(existing.id)
                result = try rows("""
                    UPDATE items SET priority=?, title=?, summary=?, context_meta_json=?, jump_json=?, updated_at=?
                    \(extra) WHERE id=? RETURNING *
                    """, args)
            } else {
                result = try rows("""
                    INSERT INTO items (id,dedupe_key,source,priority,title,summary,context_meta_json,jump_json,status,created_at,updated_at)
                    VALUES (?,?,?,?,?,?,?,?,'pending',?,?) RETURNING *
                    """, [UUID().uuidString, key, payload.source.rawValue] + content + [now, now])
            }
            guard let item = result.first else { throw failure }
            let isNew = existing == nil || closed
            return UpsertResult(item: item, isNew: isNew, shouldNotify: isNew || wake)
        }
    }

    @discardableResult
    public func resolveItem(id: String? = nil, dedupeKey: String? = nil, resolvedBy: String = "manual",
                            now: Date = Date()) throws -> DecisionItem? {
        let validID = id?.nonBlank
        guard let key = validID ?? dedupeKey?.nonBlank else { return nil }
        let field = validID == nil ? "dedupe_key" : "id"
        return try queue.sync {
            try rows("UPDATE items SET status='resolved', resolved_by=?, snooze_until=NULL, updated_at=? WHERE \(field)=? RETURNING *",
                     [resolvedBy, now, key]).first
        }
    }

    @discardableResult
    public func dismissItem(id: String, now: Date = Date()) throws -> DecisionItem? {
        try queue.sync {
            try rows("UPDATE items SET status='dismissed', resolved_by=NULL, snooze_until=NULL, updated_at=? WHERE id=? RETURNING *",
                     [now,id]).first
        }
    }

    @discardableResult
    public func snoozeItem(id: String, until: Date, now: Date = Date()) throws -> DecisionItem? {
        try queue.sync {
            try rows("UPDATE items SET status='snoozed', snooze_until=?, updated_at=? WHERE id=? AND status IN ('pending','snoozed') RETURNING *",
                     [until,now,id]).first
        }
    }

    @discardableResult
    public func reopenItem(id: String, now: Date = Date()) throws -> DecisionItem? {
        try queue.sync {
            try rows("UPDATE items SET \(Self.reset), updated_at=? WHERE id=? RETURNING *", [now,now,id]).first
        }
    }

    @discardableResult
    public func markReminded(id: String, at: Date = Date()) throws -> DecisionItem? {
        try queue.sync {
            try rows("UPDATE items SET remind_count=remind_count+1, last_reminded_at=? WHERE id=? RETURNING *", [at,id]).first
        }
    }

    public func wakeExpiredSnoozed(now: Date = Date()) throws -> [DecisionItem] {
        try queue.sync {
            try rows("UPDATE items SET status='pending', snooze_until=NULL, updated_at=? WHERE status='snoozed' AND snooze_until<=? RETURNING *",
                     [now,now])
        }
    }

    public func autoResolveMissing(source: ItemSource, activeDedupeKeys: Set<String>, now: Date = Date()) throws -> [DecisionItem] {
        try transaction {
            let active = try rows("SELECT * FROM items WHERE source=? AND status IN ('pending','snoozed')", [source.rawValue])
            return try active.filter { !activeDedupeKeys.contains($0.dedupeKey) }.compactMap {
                try rows("UPDATE items SET status='resolved', resolved_by='auto', updated_at=?, snooze_until=NULL WHERE id=? RETURNING *",
                         [now,$0.id]).first
            }
        }
    }

    public func listItems(filter: InboxFilter = InboxFilter()) throws -> [DecisionItem] {
        try queue.sync {
            var clauses = [String]()
            var args = [Any?]()
            func restrict(_ field: String, _ values: [String]?) {
                guard let values else { return }
                clauses.append("\(field) IN (\(values.map { _ in "?" }.joined(separator: ",")))")
                args.append(contentsOf: values)
            }
            let statuses = filter.status.map { [$0] } ?? filter.statuses
            restrict("status", statuses?.map(\.rawValue))
            restrict("source", (filter.source.map { [$0] } ?? filter.sources)?.map(\.rawValue))
            let history = statuses?.allSatisfy { $0 == .resolved || $0 == .dismissed } == true
            var sql = "SELECT * FROM items"
            if !clauses.isEmpty { sql += " WHERE " + clauses.joined(separator: " AND ") }
            sql += history ? " ORDER BY updated_at DESC" : " ORDER BY priority ASC, created_at ASC"
            if let limit = filter.limit {
                sql += " LIMIT ?"
                args.append(max(0, limit))
            }
            return try rows(sql, args)
        }
    }

    public func item(id: String) throws -> DecisionItem? {
        try queue.sync { try rows("SELECT * FROM items WHERE id=?", [id]).first }
    }

    public func item(dedupeKey: String) throws -> DecisionItem? {
        try queue.sync { try rows("SELECT * FROM items WHERE dedupe_key=?", [dedupeKey]).first }
    }

    public func counts() throws -> (pending: Int, p0Pending: Int, snoozed: Int, resolvedToday: Int) {
        try queue.sync {
            let day = Calendar.current.dateInterval(of: .day, for: Date())!
            return try query("""
                SELECT COALESCE(SUM(status='pending'), 0),
                       COALESCE(SUM(status='pending' AND priority=0), 0),
                       COALESCE(SUM(status='snoozed'), 0),
                       COALESCE(SUM(status='resolved' AND updated_at>=? AND updated_at<?), 0)
                FROM items
                """, [day.start, day.end]) { row in
                    func count(_ i: Int32) -> Int { Int(sqlite3_column_int64(row, i)) }
                    return (count(0), count(1), count(2), count(3))
                }[0]
        }
    }

    @discardableResult
    public func pruneHistory(olderThanDays: Int = 30, now: Date = Date()) throws -> Int {
        try queue.sync {
            let cutoff = now.addingTimeInterval(-Double(max(0, olderThanDays)) * 86400)
            try execute("DELETE FROM items WHERE status IN ('resolved','dismissed') AND updated_at<?", [cutoff])
            return Int(sqlite3_changes(db))
        }
    }
}
