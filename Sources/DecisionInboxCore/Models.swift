import Foundation

extension String {
    var nonBlank: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}

public enum ItemSource: String, CaseIterable, Codable, Equatable, Sendable {
    case agyDesktop = "agy_desktop"
    case agyCLI = "agy_cli"
    case dingtalkOA = "dingtalk_oa"
    case dingtalkTodo = "dingtalk_todo"
    case dingtalkAtMe = "dingtalk_at_me"
    case manual, webhook

    public var displayName: String {
        switch self {
        case .agyDesktop: return "AGY 桌面"
        case .agyCLI: return "AGY CLI"
        case .dingtalkOA: return "钉钉审批"
        case .dingtalkTodo: return "钉钉待办"
        case .dingtalkAtMe: return "钉钉 @我"
        case .manual: return "手动"
        case .webhook: return "外部推送"
        }
    }

    public var isDingTalk: Bool {
        self == .dingtalkOA || self == .dingtalkTodo || self == .dingtalkAtMe
    }
}

public enum ItemPriority: Int, Comparable, Codable, Equatable, Sendable {
    case p0 = 0, p1, p2

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    public var label: String { "P\(rawValue)" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Int.self), let p = Self(rawValue: n) {
            self = p
        } else if let s = try? c.decode(String.self),
                  let p = [Self.p0, .p1, .p2].first(where: { $0.label == s.uppercased() }) {
            self = p
        } else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid priority")
        }
    }
}

public enum ItemStatus: String, Codable, Equatable, Sendable {
    case pending, snoozed, resolved, dismissed
}

public struct JumpAction: Codable, Equatable, Sendable {
    public var type: String
    public var bundleId: String?
    public var url: String?
    public var clipboardHint: String?
    public var workspacePath: String?
    public var termProgram: String?

    public init(
        type: String = "none",
        bundleId: String? = nil,
        url: String? = nil,
        clipboardHint: String? = nil,
        workspacePath: String? = nil,
        termProgram: String? = nil
    ) {
        self.type = type
        self.bundleId = bundleId
        self.url = url
        self.clipboardHint = clipboardHint
        self.workspacePath = workspacePath
        self.termProgram = termProgram
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let aliases = try decoder.container(keyedBy: Alias.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "none"
        bundleId = try c.decodeIfPresent(String.self, forKey: .bundleId)
            ?? aliases.decodeIfPresent(String.self, forKey: .bundleId)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        clipboardHint = try c.decodeIfPresent(String.self, forKey: .clipboardHint)
            ?? aliases.decodeIfPresent(String.self, forKey: .clipboardHint)
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
            ?? aliases.decodeIfPresent(String.self, forKey: .workspacePath)
        termProgram = try c.decodeIfPresent(String.self, forKey: .termProgram)
            ?? aliases.decodeIfPresent(String.self, forKey: .termProgram)
    }

    private enum Alias: String, CodingKey {
        case bundleId = "bundle_id"
        case clipboardHint = "clipboard_hint"
        case workspacePath = "workspace_path"
        case termProgram = "term_program"
    }
}

public struct DecisionItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var dedupeKey: String
    public var source: ItemSource
    public var priority: ItemPriority
    public var title: String
    public var summary: String
    public var contextMeta: [String: String]
    public var jump: JumpAction
    public var status: ItemStatus
    public var resolvedBy: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var lastRemindedAt: Date?
    public var snoozeUntil: Date?
    public var remindCount: Int

    public init(
        id: String = UUID().uuidString,
        dedupeKey: String,
        source: ItemSource,
        priority: ItemPriority,
        title: String,
        summary: String = "",
        contextMeta: [String: String] = [:],
        jump: JumpAction = JumpAction(),
        status: ItemStatus = .pending,
        resolvedBy: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastRemindedAt: Date? = nil,
        snoozeUntil: Date? = nil,
        remindCount: Int = 0
    ) {
        self.id = id
        self.dedupeKey = dedupeKey
        self.source = source
        self.priority = priority
        self.title = title
        self.summary = summary
        self.contextMeta = contextMeta
        self.jump = jump
        self.status = status
        self.resolvedBy = resolvedBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastRemindedAt = lastRemindedAt
        self.snoozeUntil = snoozeUntil
        self.remindCount = remindCount
    }
}

public struct UpsertItemPayload: Codable, Equatable, Sendable {
    public var dedupeKey: String
    public var source: ItemSource
    public var priority: ItemPriority
    public var title: String
    public var summary: String
    public var contextMeta: [String: String]
    public var jump: JumpAction
    public var reopenIfResolved: Bool

    public init(
        dedupeKey: String,
        source: ItemSource,
        priority: ItemPriority,
        title: String,
        summary: String = "",
        contextMeta: [String: String] = [:],
        jump: JumpAction = JumpAction(),
        reopenIfResolved: Bool = false
    ) {
        self.dedupeKey = dedupeKey
        self.source = source
        self.priority = priority
        self.title = title
        self.summary = summary
        self.contextMeta = contextMeta
        self.jump = jump
        self.reopenIfResolved = reopenIfResolved
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let aliases = try decoder.container(keyedBy: Alias.self)
        dedupeKey = try c.decodeIfPresent(String.self, forKey: .dedupeKey)
            ?? aliases.decode(String.self, forKey: .dedupeKey)
        source = try c.decode(ItemSource.self, forKey: .source)
        priority = try c.decode(ItemPriority.self, forKey: .priority)
        title = try c.decode(String.self, forKey: .title)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        contextMeta = try c.decodeIfPresent([String: String].self, forKey: .contextMeta)
            ?? aliases.decodeIfPresent([String: String].self, forKey: .contextMeta) ?? [:]
        jump = try c.decodeIfPresent(JumpAction.self, forKey: .jump) ?? JumpAction()
        reopenIfResolved = try c.decodeIfPresent(Bool.self, forKey: .reopenIfResolved)
            ?? aliases.decodeIfPresent(Bool.self, forKey: .reopenIfResolved) ?? false
    }

    private enum Alias: String, CodingKey {
        case dedupeKey = "dedupe_key"
        case contextMeta = "context_meta"
        case reopenIfResolved = "reopen_if_resolved"
    }
}

public struct UpsertResult: Codable, Equatable, Sendable {
    public var item: DecisionItem
    public var isNew: Bool
    public var shouldNotify: Bool

    public init(
        item: DecisionItem,
        isNew: Bool,
        shouldNotify: Bool
    ) {
        self.item = item
        self.isNew = isNew
        self.shouldNotify = shouldNotify
    }
}

private func findDWS() -> String {
    let paths = ["/opt/homebrew/opt/node/bin/dws", "/opt/homebrew/bin/dws", "/usr/local/bin/dws"]
    return paths.first { FileManager.default.fileExists(atPath: $0) } ?? paths[0]
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var httpPort: Int = 47890
    public var dingtalkEnabled: Bool = true
    public var dingtalkPollIntervalSec: Int = 90
    public var dingtalkOAEnabled: Bool = true
    public var dingtalkTodoEnabled: Bool = true
    public var dingtalkAtMeEnabled: Bool = true
    public var dingtalkAtMeDays: Int = 2
    public var dingtalkWhitelistGroups: [String] = []
    public var dingtalkBlacklistGroups: [String] = []
    public var dingtalkDecisionKeywords: [String] = ["确认", "拍板", "审批", "同意", "决定", "看一下", "看下", "合吗", "发吗", "上线", "发布", "选哪个", "意见", "评审", "阻塞", "?", "？"]
    public var dingtalkKeywordFilterEnabled: Bool = true
    public var dwsBinaryPath: String = findDWS()
    public var p0NudgeMinutes: Int = 5
    public var p1NudgeMinutes: Int = 30
    public var dailyDigestTimes: [String] = ["11:45", "17:30"]
    public var soundEnabled: Bool = true
    public var suppressWhenSourceFocused: Bool = true
    public var dndUntil: Date? = nil
    public var launchAtLogin: Bool = true

    public init() {}

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        httpPort = try c.decodeIfPresent(Int.self, forKey: .httpPort) ?? httpPort
        dingtalkEnabled = try c.decodeIfPresent(Bool.self, forKey: .dingtalkEnabled) ?? dingtalkEnabled
        dingtalkPollIntervalSec = try c.decodeIfPresent(Int.self, forKey: .dingtalkPollIntervalSec) ?? dingtalkPollIntervalSec
        dingtalkOAEnabled = try c.decodeIfPresent(Bool.self, forKey: .dingtalkOAEnabled) ?? dingtalkOAEnabled
        dingtalkTodoEnabled = try c.decodeIfPresent(Bool.self, forKey: .dingtalkTodoEnabled) ?? dingtalkTodoEnabled
        dingtalkAtMeEnabled = try c.decodeIfPresent(Bool.self, forKey: .dingtalkAtMeEnabled) ?? dingtalkAtMeEnabled
        dingtalkAtMeDays = try c.decodeIfPresent(Int.self, forKey: .dingtalkAtMeDays) ?? dingtalkAtMeDays
        dingtalkWhitelistGroups = try c.decodeIfPresent([String].self, forKey: .dingtalkWhitelistGroups) ?? dingtalkWhitelistGroups
        dingtalkBlacklistGroups = try c.decodeIfPresent([String].self, forKey: .dingtalkBlacklistGroups) ?? dingtalkBlacklistGroups
        dingtalkDecisionKeywords = try c.decodeIfPresent([String].self, forKey: .dingtalkDecisionKeywords) ?? dingtalkDecisionKeywords
        dingtalkKeywordFilterEnabled = try c.decodeIfPresent(Bool.self, forKey: .dingtalkKeywordFilterEnabled) ?? dingtalkKeywordFilterEnabled
        dwsBinaryPath = try c.decodeIfPresent(String.self, forKey: .dwsBinaryPath) ?? dwsBinaryPath
        p0NudgeMinutes = try c.decodeIfPresent(Int.self, forKey: .p0NudgeMinutes) ?? p0NudgeMinutes
        p1NudgeMinutes = try c.decodeIfPresent(Int.self, forKey: .p1NudgeMinutes) ?? p1NudgeMinutes
        dailyDigestTimes = try c.decodeIfPresent([String].self, forKey: .dailyDigestTimes) ?? dailyDigestTimes
        soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? soundEnabled
        suppressWhenSourceFocused = try c.decodeIfPresent(Bool.self, forKey: .suppressWhenSourceFocused) ?? suppressWhenSourceFocused
        dndUntil = try c.decodeIfPresent(Date.self, forKey: .dndUntil)
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? launchAtLogin
    }
}

public struct SettingsStore: Sendable {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DecisionInbox")
    }
    public let url: URL

    public init(url: URL? = nil) {
        self.url = url ?? Self.directory.appendingPathComponent("settings.json")
    }

    public func load() throws -> AppSettings {
        guard FileManager.default.fileExists(atPath: url.path) else { return AppSettings() }
        return try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: url))
    }

    public func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: url, options: .atomic)
    }
}

public struct SubSourceSyncStatus: Codable, Equatable, Sendable {
    public var lastSyncAt: Date?
    public var ok: Bool
    public var errorMessage: String?
    public var fetchedCount: Int
    public var lastAddedCount: Int
    public var lastAutoResolvedCount: Int
    public var isSyncing: Bool

    public init(
        lastSyncAt: Date? = nil,
        ok: Bool = false,
        errorMessage: String? = nil,
        fetchedCount: Int = 0,
        lastAddedCount: Int = 0,
        lastAutoResolvedCount: Int = 0,
        isSyncing: Bool = false
    ) {
        self.lastSyncAt = lastSyncAt
        self.ok = ok
        self.errorMessage = errorMessage
        self.fetchedCount = fetchedCount
        self.lastAddedCount = lastAddedCount
        self.lastAutoResolvedCount = lastAutoResolvedCount
        self.isSyncing = isSyncing
    }
}

public struct DingTalkSyncStatus: Codable, Equatable, Sendable {
    public var oa: SubSourceSyncStatus
    public var todo: SubSourceSyncStatus
    public var atMe: SubSourceSyncStatus

    public init(
        oa: SubSourceSyncStatus = SubSourceSyncStatus(),
        todo: SubSourceSyncStatus = SubSourceSyncStatus(),
        atMe: SubSourceSyncStatus = SubSourceSyncStatus()
    ) {
        self.oa = oa
        self.todo = todo
        self.atMe = atMe
    }
}

public struct InboxFilter: Codable, Equatable, Sendable {
    public var status: ItemStatus?
    public var statuses: [ItemStatus]?
    public var source: ItemSource?
    public var sources: [ItemSource]?
    public var limit: Int?

    public init(
        status: ItemStatus? = nil,
        statuses: [ItemStatus]? = nil,
        source: ItemSource? = nil,
        sources: [ItemSource]? = nil,
        limit: Int? = nil
    ) {
        self.status = status
        self.statuses = statuses
        self.source = source
        self.sources = sources
        self.limit = limit
    }
}
