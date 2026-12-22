import Foundation

private struct DWSError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

public struct ChatMessageLite: Equatable, Sendable {
    public var messageId: String
    public var createTime: String
    public var sender: String
    public var senderId: String
    public var text: String

    public init(messageId: String, createTime: String, sender: String, senderId: String, text: String) {
        self.messageId = messageId
        self.createTime = createTime
        self.sender = sender
        self.senderId = senderId
        self.text = text
    }
}

public enum DingTalkParser {
    fileprivate typealias Object = [String: Any]

    private static func value(_ object: Object, _ keys: String...) -> String? {
        for key in keys {
            if let s = object[key] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
            if let n = object[key] as? NSNumber { return n.stringValue }
        }
        return nil
    }

    fileprivate static func response(_ data: Data) throws -> Object {
        // dws may print notices (including a separate JSON line) before its final object.
        var slice = data[...]
        while !slice.isEmpty {
            if let object = try? JSONSerialization.jsonObject(with: slice) as? Object {
                if object["ok"] as? Bool == false || ["failure", "error", "failed"].contains(object["outcome"] as? String ?? "") {
                    let error = object["error"] as? Object ?? [:]
                    throw DWSError(value(error, "message") ?? value(object, "message", "error", "errorMessage") ?? "dws 请求失败")
                }
                return object
            }
            guard let end = slice.firstIndex(of: 10) else { break }
            slice = slice.dropFirst(slice.distance(from: slice.startIndex, to: end) + 1)
        }
        throw DWSError("dws 未返回有效 JSON")
    }

    private static func snapshot(_ data: Data, key: String) throws -> (rows: [Object], isComplete: Bool) {
        let root = try response(data)
        guard root["ok"] as? Bool == true, let body = root["data"] as? Object,
              let rows = body[key] as? [Object] else {
            throw DWSError("dws \(key) 列表缺失或格式错误")
        }
        let isComplete = body["complete"] as? Bool != false && body["hasMore"] as? Bool != true
            && body["truncated"] as? Bool != true && (body["count"] as? Int ?? rows.count) == rows.count
        return (rows, isComplete)
    }

    private static func jump(_ hint: String) -> JumpAction {
        JumpAction(type: "app", bundleId: "com.alibaba.DingTalkMac", url: "dingtalk://", clipboardHint: hint)
    }

    public static func parseOAPending(data: Data, now: Date = Date()) throws -> [UpsertItemPayload] {
        let page = try parseOAPendingSnapshot(data: data, now: now)
        guard page.isComplete else { throw DWSError("dws instances 列表不完整") }
        return page.items
    }

    public static func parseOAPendingSnapshot(data: Data, now: Date = Date()) throws
        -> (items: [UpsertItemPayload], isComplete: Bool) {
        let page = try snapshot(data, key: "instances")
        let items = try page.rows.map { entry in
            guard let id = value(entry, "id", "processInstanceId", "instanceId", "process_instance_id") else {
                throw DWSError("审批缺少实例 ID")
            }
            let title = value(entry, "title", "subject", "formName", "templateName") ?? "钉钉审批"
            let name = value(entry, "originatorName", "originator", "createUserName")
            var meta = ["instanceId": id]
            meta["originatorName"] = name
            meta["createTime"] = value(entry, "createTime", "createdAt")
            return UpsertItemPayload(dedupeKey: "dingtalk:oa:\(id)", source: .dingtalkOA, priority: .p0,
                                     title: title, summary: name ?? "", contextMeta: meta, jump: jump(title))
        }
        return (items, page.isComplete)
    }

    public static func parseTodos(data: Data, now: Date = Date()) throws -> [UpsertItemPayload] {
        let page = try parseTodosSnapshot(data: data, now: now)
        guard page.isComplete else { throw DWSError("dws todos 列表不完整") }
        return page.items
    }

    public static func parseTodosSnapshot(data: Data, now: Date = Date()) throws
        -> (items: [UpsertItemPayload], isComplete: Bool) {
        let page = try snapshot(data, key: "todos")
        let deadline = Int64(now.timeIntervalSince1970 * 1000) + 86_400_000
        let items = try page.rows.compactMap { entry -> UpsertItemPayload? in
            if value(entry, "finalStatusStage") == "2" { return nil }
            guard let id = value(entry, "taskId") else { throw DWSError("待办缺少 taskId") }
            let priority = Int(value(entry, "priority") ?? "") ?? 0
            let due = value(entry, "dueTime").flatMap(Int64.init)
            let urgent = priority >= 40 || (due.map { $0 <= deadline } ?? false)
            let title = value(entry, "subject") ?? "钉钉待办"
            var meta = ["taskId": id, "priority": String(priority)]
            meta["dueTime"] = due.map(String.init)
            return UpsertItemPayload(dedupeKey: "dingtalk:todo:\(id)", source: .dingtalkTodo,
                                     priority: urgent ? .p0 : .p1, title: title, contextMeta: meta, jump: jump(title))
        }
        return (items, page.isComplete)
    }

    public static func isStrongDecisionPrompt(_ text: String) -> Bool {
        ["需你确认的操作", "直接回复「确认」", "直接回复『确认』", "请确认拍板", "请拍板", "如确认卡住",
         "回复「确认」", "回复『确认』", "待你确认", "请你确认", "等你拍板"].contains(where: text.contains)
    }

    public static func isNonActionableStatusMessage(_ text: String) -> Bool {
        guard !isStrongDecisionPrompt(text) else { return false }
        return ["● 已收到", "● 已新开会话", "● 已接续至", "⚡ 已实时补充", "运行中 · 已耗时", "已收到并锁定",
                "已生效：", "已生效:", "已执行 #", "已执行完成", "已合并", "已取消 #", "明白，已收窄",
                "收到。本群后续", "已开始处理"].contains(where: text.contains)
    }

    fileprivate static func isOldReceipt(_ item: DecisionItem) -> Bool {
        item.contextMeta["strongDecisionPrompt"] != "true" && isNonActionableStatusMessage(item.summary)
    }

    private static func nameParts(_ name: String) -> [String] {
        name.components(separatedBy: CharacterSet(charactersIn: "()（）"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func extractSelfAliases(from text: String) -> [String] {
        var names = [String]()
        for token in text.split(whereSeparator: \.isWhitespace) {
            guard token.hasPrefix("@") else { break }
            let name = token.dropFirst().prefix { !"，,：:。！？!?".contains($0) }
            guard !name.contains("数字员工"), !name.contains("机器人"),
                  name.wholeMatch(of: #/[\w·.-]+(?:[(（][\w·.-]+[)）])?/#) != nil else { continue }
            names += nameParts(String(name)).filter { $0.count <= 16 }
        }
        return names
    }

    public static func parseMeName(data: Data) -> String? {
        guard let root = try? response(data), let body = root["data"] as? Object else { return nil }
        return value(body, "name")
    }

    public static func parseChatMessages(data: Data) throws -> [ChatMessageLite] {
        let root = try response(data)
        let body = root["data"] as? Object ?? root
        guard let rows = body["messages"] as? [Object] ?? body["items"] as? [Object] else {
            throw DWSError("缺少群消息列表")
        }
        return rows.map { row in
            ChatMessageLite(messageId: value(row, "messageId") ?? "", createTime: value(row, "createTime") ?? "",
                            sender: value(row, "sender") ?? "", senderId: value(row, "senderId") ?? "",
                            text: value(row, "text") ?? "")
        }
    }

    private static func approvalIDs(_ text: String) -> Set<String> {
        Set(text.matches(of: #/#[Aa]\d+/#).map { $0.output.uppercased() })
    }

    public static func findAutoResolvedAtMeIDs(items: [DecisionItem], messages: [ChatMessageLite],
                                                selfNames: Set<String>, selfSenderIds: Set<String> = []) -> [String] {
        let names = Set(selfNames.flatMap(nameParts).map { $0.lowercased() })
        let completed = ["已执行", "已取消", "已放弃", "已完成", "已合并"]
        let progress = ["● 已收到", "● 已新开会话", "⚡ 已实时补充", "已收到并锁定", "已执行", "已合并", "已生效", "运行中"]
        var seen = Set<String>()
        return items.compactMap { item in
            guard item.source == .dingtalkAtMe, seen.insert(item.id).inserted else { return nil }
            if isOldReceipt(item) { return item.id }
            guard let time = item.contextMeta["time"], !time.isEmpty else { return nil }
            let messageId = item.contextMeta["messageId"] ?? ""
            let sender = item.contextMeta["sender"] ?? ""
            let approvals = approvalIDs(item.summary)
            for msg in messages where msg.messageId != messageId && msg.createTime.count >= 16 && msg.createTime > time {
                if (!msg.senderId.isEmpty && selfSenderIds.contains(msg.senderId)) ||
                    nameParts(msg.sender).contains(where: { names.contains($0.lowercased()) }) {
                    return item.id
                }
                if !approvals.isEmpty && completed.contains(where: msg.text.contains) &&
                    !approvals.isDisjoint(with: approvalIDs(msg.text)) {
                    return item.id
                }
                if !sender.isEmpty && msg.sender == sender && !isStrongDecisionPrompt(msg.text) &&
                    progress.contains(where: msg.text.contains) {
                    return item.id
                }
            }
            return nil
        }
    }

    public static func parseAtMe(data: Data, settings: AppSettings, now: Date = Date()) throws -> [UpsertItemPayload] {
        let root = try response(data)
        let body = root["data"] as? Object ?? root
        var items = body["items"] as? [Object]
        if items?.isEmpty != false { items = body["messages"] as? [Object] ?? items }
        guard let items else { throw DWSError("缺少 @我 消息列表") }
        func normalize(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let blocked = Set(settings.dingtalkBlacklistGroups.map(normalize))
        let allowed = Set(settings.dingtalkWhitelistGroups.map(normalize))
        return items.compactMap { entry in
            guard let text = value(entry, "text"), !text.contains("【AI助手回复，非本人】") else { return nil }
            let conversation = entry["conversation"] as? Object ?? [:]
            let group = value(conversation, "name") ?? "钉钉"
            let name = normalize(group)
            guard !blocked.contains(name), allowed.isEmpty || allowed.contains(name) else { return nil }
            if isNonActionableStatusMessage(text) { return nil }
            let priority: ItemPriority = isStrongDecisionPrompt(text) ? .p0 : .p1
            if priority == .p1 && settings.dingtalkKeywordFilterEnabled &&
                !settings.dingtalkDecisionKeywords.contains(where: { text.range(of: $0, options: .caseInsensitive) != nil }) {
                return nil
            }
            guard let id = value(entry, "messageId") else { return nil }
            let sender = value(entry, "sender") ?? "未知发送人"
            var meta = ["messageId": id, "groupName": group, "sender": sender]
            meta["conversationId"] = value(entry, "conversationId")
            meta["openConversationId"] = value(conversation, "openConversationId")
            meta["time"] = value(entry, "time")
            let cleaned = text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = String(cleaned.prefix(160))
            // A receipt can precede a decision prompt beyond the summary cutoff.
            if priority == .p0 && isNonActionableStatusMessage(summary) { meta["strongDecisionPrompt"] = "true" }
            return UpsertItemPayload(dedupeKey: "dingtalk:atme:\(id)", source: .dingtalkAtMe, priority: priority,
                                     title: "\(group) · \(sender)", summary: summary,
                                     contextMeta: meta, jump: jump(group))
        }
    }
}

public protocol CommandRunning {
    func run(executable: String, arguments: [String], timeout: TimeInterval) async throws -> Data
}

public struct SystemCommandRunner: CommandRunning {
    public init() {}

    public func run(executable: String, arguments: [String], timeout: TimeInterval = 20) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executable)
                    process.arguments = arguments
                    var env = ProcessInfo.processInfo.environment
                    for key in ["http_proxy","https_proxy","all_proxy","HTTP_PROXY","HTTPS_PROXY","ALL_PROXY"] {
                        env.removeValue(forKey: key)
                    }
                    env["PATH"] = "/opt/homebrew/opt/node/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                    process.environment = env
                    process.standardInput = FileHandle.nullDevice

                    // Anonymous files avoid pipe backpressure and keep stderr separate from JSON.
                    func output() throws -> FileHandle {
                        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        guard FileManager.default.createFile(atPath: url.path, contents: nil,
                                                             attributes: [.posixPermissions: 0o600]) else {
                            throw CocoaError(.fileWriteUnknown)
                        }
                        let handle = try FileHandle(forUpdating: url)
                        try FileManager.default.removeItem(at: url)
                        return handle
                    }
                    let stdout = try output()
                    defer { try? stdout.close() }
                    let stderr = try output()
                    defer { try? stderr.close() }
                    process.standardOutput = stdout
                    process.standardError = stderr
                    let finished = DispatchSemaphore(value: 0)
                    process.terminationHandler = { _ in finished.signal() }
                    try process.run()
                    if finished.wait(timeout: .now() + timeout) == .timedOut {
                        if process.isRunning { process.terminate() }
                        if finished.wait(timeout: .now() + 0.2) == .timedOut && process.isRunning {
                            kill(process.processIdentifier, SIGKILL)
                        }
                        throw DWSError("dws 执行超时")
                    }
                    guard process.terminationStatus == 0 else {
                        try stderr.seek(toOffset: 0)
                        let message = String(decoding: try stderr.read(upToCount: 1024) ?? Data(), as: UTF8.self)
                        throw DWSError(message.isEmpty ? "dws 退出码 \(process.terminationStatus)" : message)
                    }
                    try stdout.seek(toOffset: 0)
                    return try stdout.readToEnd() ?? Data()
                })
            }
        }
    }
}

@MainActor
public final class DingTalkPoller {
    public var onStatusChanged: ((DingTalkSyncStatus) -> Void)?
    public var onItemsChanged: (([DecisionItem], [DecisionItem]) -> Void)?
    public private(set) var status = DingTalkSyncStatus()
    private let store: InboxStore
    private let settingsProvider: () -> AppSettings
    private let runner: CommandRunning
    private var timer: Timer?
    private var syncing = false
    private var cachedMeName: String?
    private var completions = [() -> Void]()

    public init(store: InboxStore, settingsProvider: @escaping () -> AppSettings,
                runner: CommandRunning = SystemCommandRunner()) {
        self.store = store
        self.settingsProvider = settingsProvider
        self.runner = runner
    }

    public convenience init(store: InboxStore, settings: AppSettings = AppSettings(),
                            runner: CommandRunning = SystemCommandRunner()) {
        self.init(store: store, settingsProvider: { settings }, runner: runner)
    }

    public func start() {
        stop()
        let interval = TimeInterval(max(1, settingsProvider().dingtalkPollIntervalSec))
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncNow() }
        }
        syncNow()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    deinit { timer?.invalidate() }

    private func run(_ settings: AppSettings, _ arguments: [String]) async throws -> Data {
        try await runner.run(executable: settings.dwsBinaryPath, arguments: arguments + ["--format", "json"], timeout: 20)
    }

    public func completeTodo(taskId: String) async throws {
        let data = try await run(settingsProvider(), ["todo", "+complete", "--task-id", taskId])
        _ = try DingTalkParser.response(data)
    }

    public func checkHealth() async -> (ok: Bool, message: String) {
        do {
            let data = try await run(settingsProvider(), ["auth", "status"])
            let root = try DingTalkParser.response(data)
            let body = root["data"] as? [String: Any] ?? root
            if body["authenticated"] as? Bool == false || body["loggedIn"] as? Bool == false {
                return (false, "dws 未登录")
            }
            return (true, "dws 可用")
        } catch { return (false, error.localizedDescription) }
    }

    public func syncNow(completion: (() -> Void)? = nil) {
        if let completion { completions.append(completion) }
        guard !syncing else { return }
        syncing = true
        Task {
            await sync(settingsProvider())
            syncing = false
            let callbacks = completions
            completions.removeAll()
            callbacks.forEach { $0() }
        }
    }

    private func sync(_ settings: AppSettings) async {
        guard settings.dingtalkEnabled else { return }
        let now = Date()
        let end = Int64(now.timeIntervalSince1970 * 1000)
        if settings.dingtalkOAEnabled {
            await fetch(.dingtalkOA, \.oa, settings: settings) {
                let data = try await run(settings, ["oa", "+list-pending", "--start", String(end - 2_592_000_000), "--end", String(end)])
                return try DingTalkParser.parseOAPendingSnapshot(data: data, now: now)
            }
        }
        if settings.dingtalkTodoEnabled {
            await fetch(.dingtalkTodo, \.todo, settings: settings) {
                let data = try await run(settings, ["todo", "+get-my-tasks", "--status", "false", "--all", "--max-pages", "5"])
                return try DingTalkParser.parseTodosSnapshot(data: data, now: now)
            }
        }
        if settings.dingtalkAtMeEnabled {
            await fetch(.dingtalkAtMe, \.atMe, settings: settings) {
                let data = try await run(settings, ["chat", "+at-me", "--days", String(settings.dingtalkAtMeDays), "--limit", "30"])
                return (try DingTalkParser.parseAtMe(data: data, settings: settings, now: now), false)
            }
        }
    }

    private func reconcileAtMe(settings: AppSettings, resolved: inout [DecisionItem]) async throws {
        let filter = InboxFilter(statuses: [.pending, .snoozed], source: .dingtalkAtMe)
        var pending = [DecisionItem]()
        for item in try store.listItems(filter: filter) {
            if DingTalkParser.isOldReceipt(item) {
                if let closed = try store.resolveItem(id: item.id, resolvedBy: "auto_status_filter") {
                    resolved.append(closed)
                }
            } else {
                pending.append(item)
            }
        }
        guard !pending.isEmpty else { return }
        if cachedMeName == nil, let data = try? await run(settings, ["contact", "+me"]) {
            cachedMeName = DingTalkParser.parseMeName(data: data)
        }
        var names = Set(pending.flatMap { DingTalkParser.extractSelfAliases(from: $0.summary) })
        if let cachedMeName { names.insert(cachedMeName) }

        let groups = Dictionary(grouping: pending) { $0.contextMeta["conversationId"] ?? "" }
        let latest = groups.mapValues { $0.compactMap { $0.contextMeta["time"] }.max() ?? "" }
        let recent = latest.filter { $0.key.nonBlank != nil }.sorted { $0.value > $1.value }
        for (cid, _) in recent.prefix(8) {
            let args = ["chat", "+chat-messages", "--group", cid, "--limit", "20"]
            guard let data = try? await run(settings, args),
                  let messages = try? DingTalkParser.parseChatMessages(data: data) else { continue }
            let ids = DingTalkParser.findAutoResolvedAtMeIDs(items: groups[cid] ?? [], messages: messages, selfNames: names)
            for id in ids {
                // A manual action may have closed the card while the chat request was in flight.
                guard let current = try store.item(id: id), current.status == .pending || current.status == .snoozed else { continue }
                if let closed = try store.resolveItem(id: id, resolvedBy: "auto_replied") {
                    resolved.append(closed)
                }
            }
        }
    }

    private func fetch(_ source: ItemSource, _ key: WritableKeyPath<DingTalkSyncStatus, SubSourceSyncStatus>,
                       settings: AppSettings,
                       load: () async throws -> (items: [UpsertItemPayload], isComplete: Bool)) async {
        status[keyPath: key].isSyncing = true
        onStatusChanged?(status)
        var added = [DecisionItem]()
        var resolved = [DecisionItem]()
        var result = SubSourceSyncStatus()
        do {
            let (payloads, isComplete) = try await load()
            result.fetchedCount = payloads.count
            for payload in payloads {
                let change = try store.upsertItem(payload)
                if change.isNew || change.shouldNotify { added.append(change.item) }
            }
            // Mentions are a time window. Only complete OA and Todo lists prove absence.
            if isComplete && (source == .dingtalkOA || source == .dingtalkTodo) {
                resolved = try store.autoResolveMissing(source: source, activeDedupeKeys: Set(payloads.map(\.dedupeKey)))
            } else if source == .dingtalkAtMe {
                try await reconcileAtMe(settings: settings, resolved: &resolved)
            }
            result.ok = true
        } catch {
            result.errorMessage = error.localizedDescription
        }
        if source == .dingtalkAtMe && !resolved.isEmpty {
            let closed = Set(resolved.map(\.id))
            added.removeAll { closed.contains($0.id) }
        }
        result.lastSyncAt = Date()
        result.lastAddedCount = added.count
        result.lastAutoResolvedCount = resolved.count
        status[keyPath: key] = result
        onStatusChanged?(status)
        if !added.isEmpty || !resolved.isEmpty { onItemsChanged?(added, resolved) }
    }
}
