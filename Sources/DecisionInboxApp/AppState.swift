import AppKit
import Combine
import Foundation
import DecisionInboxCore

enum SourceFilterTab: String, CaseIterable, Identifiable {
    case all
    case agyDesktop
    case agyCLI
    case dingtalk
    case manual

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "全部"
        case .agyDesktop: return "AGY 桌面"
        case .agyCLI: return "AGY CLI"
        case .dingtalk: return "钉钉"
        case .manual: return "手动"
        }
    }

    func matches(_ source: ItemSource) -> Bool {
        switch self {
        case .all: return true
        case .agyDesktop: return source == .agyDesktop
        case .agyCLI: return source == .agyCLI
        case .dingtalk: return source.isDingTalk
        case .manual: return source == .manual || source == .webhook
        }
    }
}

enum InboxViewMode: String, CaseIterable, Identifiable {
    case pending
    case history

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pending: return "待处理"
        case .history: return "已拍板"
        }
    }
}

struct HUDEntry: Identifiable, Equatable {
    let id: String
    let item: DecisionItem
    let reason: String
    let shownAt: Date
    let autoDismissSeconds: Double?
}

@MainActor
final class AppState: ObservableObject {
    @Published var allPendingItems: [DecisionItem] = []
    @Published var historyItems: [DecisionItem] = []
    @Published var hudEntries: [HUDEntry] = []
    @Published var settings: AppSettings
    @Published var dingtalkSyncStatus = DingTalkSyncStatus()
    @Published var hookStatus = AGYHookStatus()
    @Published var httpRunning = false
    @Published var httpError: String?
    @Published var dwsHealthText: String = "未检测"
    @Published var dwsHealthy: Bool?

    @Published var selectedTab: SourceFilterTab = .all
    @Published var viewMode: InboxViewMode = .pending
    @Published var selectedItemID: String?
    @Published var showNewItemSheet = false
    @Published var toastMessage: String?
    @Published var nowTick = Date()
    @Published var isHoveringHUD = false
    @Published var isPreviewMode = false

    let store: InboxStore
    let settingsStore: SettingsStore
    private(set) var httpServer: LocalHTTPServer?
    private(set) var dingtalkPoller: DingTalkPoller?
    private(set) var scheduler: ReminderScheduler?

    var onBadgeChanged: ((_ pending: Int, _ hasP0: Bool, _ isDND: Bool) -> Void)?
    var onHUDChanged: (([HUDEntry]) -> Void)?
    var onClosePopover: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onRequestQuit: (() -> Void)?

    private var clockTimer: Timer?
    private var hudCleanupTimer: Timer?
    private var isPopoverVisible = false
    private var lastBadgeState: (pending: Int, hasP0: Bool, isDND: Bool)?
    private var toastTask: Task<Void, Never>?

    init(store: InboxStore, settingsStore: SettingsStore = SettingsStore(), previewMode: Bool = false) {
        self.store = store
        self.settingsStore = settingsStore
        self.isPreviewMode = previewMode
        self.settings = (try? settingsStore.load()) ?? AppSettings()
        self.hookStatus = HookInspector.checkAGYHookStatus()
        reloadItems()
    }

    var filteredItems: [DecisionItem] {
        let base = viewMode == .pending ? allPendingItems : historyItems
        return base.filter { selectedTab.matches($0.source) }
    }

    var pendingCount: Int { allPendingItems.count }
    var p0PendingCount: Int { allPendingItems.filter { $0.priority == .p0 }.count }
    var isDNDActive: Bool {
        if let until = settings.dndUntil { return until > Date() }
        return false
    }

    func count(for tab: SourceFilterTab) -> Int {
        allPendingItems.filter { tab.matches($0.source) }.count
    }

    func startServices() {
        guard !isPreviewMode else { return }
        startHTTPServer()
        startDingTalkPoller()
        startScheduler()
        startInternalTimers()
        refreshHookStatus()
        Task { await checkDWSHealth() }
        _ = try? store.pruneHistory(olderThanDays: 30)
    }

    func stopServices() {
        httpServer?.stop()
        dingtalkPoller?.stop()
        scheduler?.stop()
        clockTimer?.invalidate()
        clockTimer = nil
        hudCleanupTimer?.invalidate()
        hudCleanupTimer = nil
    }

    func setPopoverVisible(_ visible: Bool) {
        isPopoverVisible = visible
        if visible {
            nowTick = Date()
        }
        syncTimers()
    }

    private func startHTTPServer() {
        let server = LocalHTTPServer(store: store, port: UInt16(clamping: settings.httpPort))
        server.onItemUpserted = { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.reloadItems()
                if result.shouldNotify {
                    self.presentPopup(for: result.item, reason: "new")
                }
            }
        }
        server.onItemResolved = { [weak self] item in
            Task { @MainActor in
                guard let self else { return }
                self.dismissHUD(id: item.id)
                self.reloadItems()
            }
        }
        server.onItemSnoozed = { [weak self] item in
            Task { @MainActor in
                guard let self else { return }
                self.dismissHUD(id: item.id)
                self.reloadItems()
            }
        }
        server.onSyncDingTalkRequested = { [weak self] in
            Task { @MainActor in self?.triggerDingTalkSync() }
        }
        server.onError = { [weak self] error in
            Task { @MainActor in
                self?.httpRunning = false
                self?.httpError = error.localizedDescription
            }
        }
        do {
            try server.start()
            httpServer = server
            httpRunning = true
            httpError = nil
        } catch {
            httpRunning = false
            httpError = error.localizedDescription
        }
    }

    private func startDingTalkPoller() {
        let poller = DingTalkPoller(store: store, settingsProvider: { [weak self] in
            self?.settings ?? AppSettings()
        })
        poller.onStatusChanged = { [weak self] status in
            Task { @MainActor in self?.dingtalkSyncStatus = status }
        }
        poller.onItemsChanged = { [weak self] added, resolved in
            Task { @MainActor in
                guard let self else { return }
                for item in resolved { self.dismissHUD(id: item.id) }
                self.reloadItems()
                for item in added {
                    self.presentPopup(for: item, reason: "dingtalk")
                }
            }
        }
        dingtalkPoller = poller
        if settings.dingtalkEnabled {
            poller.start()
        }
    }

    private func startScheduler() {
        let sched = ReminderScheduler(store: store, settingsProvider: { [weak self] in
            self?.settings ?? AppSettings()
        })
        sched.onRemind = { [weak self] item, reason in
            Task { @MainActor in
                guard let self else { return }
                self.reloadItems()
                self.presentPopup(for: item, reason: reason)
            }
        }
        sched.onDigest = { [weak self] items, reason in
            Task { @MainActor in
                guard let self else { return }
                self.reloadItems()
                self.presentDigest(items: items, reason: reason)
            }
        }
        scheduler = sched
        sched.start(interval: 15)
    }

    private func startInternalTimers() {
        syncTimers()
    }

    private func syncTimers() {
        guard !isPreviewMode else { return }

        let needsClock = isPopoverVisible || !hudEntries.isEmpty || settings.dndUntil != nil
        if needsClock {
            if clockTimer == nil {
                let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        let now = Date()
                        if self.isPopoverVisible || !self.hudEntries.isEmpty {
                            self.nowTick = now
                        }
                        if let until = self.settings.dndUntil, until <= now {
                            self.settings.dndUntil = nil
                            self.saveSettings(restartServices: false)
                        }
                    }
                }
                timer.tolerance = 5.0
                clockTimer = timer
            }
        } else {
            clockTimer?.invalidate()
            clockTimer = nil
        }

        let needsHUDCleanup = hudEntries.contains { $0.autoDismissSeconds != nil }
        if needsHUDCleanup {
            if hudCleanupTimer == nil {
                let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, !self.isHoveringHUD else { return }
                        let now = Date()
                        let before = self.hudEntries.count
                        self.hudEntries.removeAll { entry in
                            guard let ttl = entry.autoDismissSeconds else { return false }
                            return now.timeIntervalSince(entry.shownAt) >= ttl
                        }
                        if self.hudEntries.count != before {
                            self.onHUDChanged?(self.hudEntries)
                        }
                        self.syncTimers()
                    }
                }
                timer.tolerance = 0.25
                hudCleanupTimer = timer
            }
        } else {
            hudCleanupTimer?.invalidate()
            hudCleanupTimer = nil
        }
    }

    func reloadItems() {
        do {
            allPendingItems = try store.listItems(filter: InboxFilter(status: .pending, limit: 200))
            historyItems = try store.listItems(filter: InboxFilter(statuses: [.resolved, .dismissed], limit: 100))
            // 清理已经不再处于 pending 的 HUD 卡片
            let pendingIDs = Set(allPendingItems.map(\.id))
            let before = hudEntries.count
            hudEntries.removeAll { entry in
                entry.item.source != .webhook || !entry.id.hasPrefix("digest:")
                    ? !pendingIDs.contains(entry.item.id)
                    : false
            }
            if hudEntries.count != before {
                onHUDChanged?(hudEntries)
            }
            syncTimers()
            // 校正选中项
            if let current = selectedItemID, !filteredItems.contains(where: { $0.id == current }) {
                selectedItemID = filteredItems.first?.id
            } else if selectedItemID == nil {
                selectedItemID = filteredItems.first?.id
            }
            pushBadge()
        } catch {
            showToast("读取本地数据失败：\(error.localizedDescription)")
        }
    }

    func pushBadge() {
        let next = (pending: pendingCount, hasP0: p0PendingCount > 0, isDND: isDNDActive)
        if let last = lastBadgeState, last == next { return }
        lastBadgeState = next
        onBadgeChanged?(next.pending, next.hasP0, next.isDND)
    }

    func refreshHookStatus() {
        hookStatus = HookInspector.checkAGYHookStatus()
    }

    func checkDWSHealth() async {
        guard let poller = dingtalkPoller else {
            dwsHealthText = "未启动"
            dwsHealthy = false
            return
        }
        let result = await poller.checkHealth()
        dwsHealthy = result.ok
        dwsHealthText = result.message
    }

    func triggerDingTalkSync() {
        guard settings.dingtalkEnabled else {
            showToast("钉钉接入当前已关闭")
            return
        }
        guard let poller = dingtalkPoller else {
            showToast("钉钉同步器未启动")
            return
        }
        showToast("正在同步钉钉...")
        poller.syncNow { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.reloadItems()
                let hasErr = [self.dingtalkSyncStatus.oa, self.dingtalkSyncStatus.todo, self.dingtalkSyncStatus.atMe]
                    .contains { $0.errorMessage != nil }
                self.showToast(hasErr ? "钉钉部分同步失败，点击底栏查看" : "钉钉同步完成")
            }
        }
    }

    // MARK: - 提醒展示

    func presentPopup(for item: DecisionItem, reason: String) {
        if isDNDActive && reason != "test" { return }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if reason != "test" && reason != "snooze_expired" &&
            ReminderScheduler.shouldSuppressPopup(for: item, frontmostBundleId: frontmost, settings: settings) {
            return
        }
        let ttl: Double? = item.priority == .p0 ? nil : 8.0
        let entry = HUDEntry(id: item.id, item: item, reason: reason, shownAt: Date(), autoDismissSeconds: ttl)
        hudEntries.removeAll { $0.id == item.id }
        hudEntries.insert(entry, at: 0)
        if hudEntries.count > 3 {
            hudEntries = Array(hudEntries.prefix(3))
        }
        if settings.soundEnabled && !isPreviewMode {
            playAlertSound(priority: item.priority)
        }
        onHUDChanged?(hudEntries)
        syncTimers()
    }

    private func presentDigest(items: [DecisionItem], reason: String) {
        guard !items.isEmpty else { return }
        let p0Count = items.filter { $0.priority == .p0 }.count
        let title = reason == "dnd_ended" ? "勿扰已结束 · \(items.count) 项待拍板" : "定时收口提醒 · \(items.count) 项未处理"
        let summary = p0Count > 0 ? "其中 \(p0Count) 项紧急阻塞，点击查看并处理" : "点开收件箱集中拍板清空"
        let pseudo = DecisionItem(
            id: "digest:\(Int(Date().timeIntervalSince1970))",
            dedupeKey: "digest:\(reason)",
            source: .webhook,
            priority: p0Count > 0 ? .p0 : .p1,
            title: title,
            summary: summary
        )
        let entry = HUDEntry(id: pseudo.id, item: pseudo, reason: reason, shownAt: Date(), autoDismissSeconds: 10)
        hudEntries.removeAll { $0.id.hasPrefix("digest:") }
        hudEntries.insert(entry, at: 0)
        if hudEntries.count > 3 { hudEntries = Array(hudEntries.prefix(3)) }
        if settings.soundEnabled && !isPreviewMode {
            playAlertSound(priority: pseudo.priority)
        }
        onHUDChanged?(hudEntries)
        syncTimers()
    }

    func dismissHUD(id: String) {
        let before = hudEntries.count
        hudEntries.removeAll { $0.id == id }
        if hudEntries.count != before {
            onHUDChanged?(hudEntries)
        }
        syncTimers()
    }

    private func playAlertSound(priority: ItemPriority) {
        let name = priority == .p0 ? "Glass" : "Pop"
        NSSound(named: NSSound.Name(name))?.play()
    }

    // MARK: - 真实用户动作

    func jumpToItem(_ item: DecisionItem) {
        dismissHUD(id: item.id)

        if item.source == .manual && item.jump.type == "none" {
            let text = item.summary.isEmpty ? item.title : "\(item.title)\n\(item.summary)"
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            showToast("已复制事项内容")
            return
        }

        if let hint = item.jump.clipboardHint, !hint.isEmpty {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(hint, forType: .string)
        } else if item.source == .agyCLI, let cwd = item.jump.workspacePath ?? item.contextMeta["cwd"], !cwd.isEmpty {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(cwd, forType: .string)
        }

        onClosePopover?()

        switch item.jump.type {
        case "url":
            if let urlStr = item.jump.url, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
                showToast("已打开链接")
                return
            }
        case "terminal":
            let bundleId = item.jump.bundleId ?? TerminalAppMapper.bundleId(for: item.jump.termProgram)
            if activateApp(bundleId: bundleId) {
                showToast("已切回终端，路径已复制")
                return
            }
            if ["com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal"]
                .contains(where: { activateApp(bundleId: $0) }) {
                showToast("已唤起终端，路径已复制")
                return
            }
        case "app":
            if activateApp(bundleId: item.jump.bundleId) {
                let note = item.source.isDingTalk ? "已切到钉钉，关键词已复制" : "已切回目标应用"
                showToast(note)
                return
            }
            if let urlStr = item.jump.url, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
                return
            }
        default:
            break
        }
        // Fallback 按来源兜底
        if item.source == .agyDesktop {
            _ = activateApp(bundleId: "com.google.antigravity")
        } else if item.source.isDingTalk {
            _ = activateApp(bundleId: "com.alibaba.DingTalkMac")
        }
    }

    @discardableResult
    private func activateApp(bundleId: String?) -> Bool {
        guard let bundleId, !bundleId.isEmpty else { return false }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first

        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            if let running, #available(macOS 14.0, *) {
                NSApp.yieldActivation(to: running)
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.hidesOthers = false
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { [weak self] _, error in
                if error != nil {
                    DispatchQueue.main.async {
                        self?.fallbackActivateApp(bundleId: bundleId, running: running)
                    }
                }
            }
            return true
        }

        return fallbackActivateApp(bundleId: bundleId, running: running)
    }

    @discardableResult
    private func fallbackActivateApp(bundleId: String, running: NSRunningApplication?) -> Bool {
        if let running {
            if #available(macOS 14.0, *) {
                NSApp.yieldActivation(to: running)
            }
            if running.activate(options: [.activateAllWindows, .activateIgnoringOtherApps]) {
                return true
            }
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-b", bundleId]
        do {
            try proc.run()
            return true
        } catch {
            return false
        }
    }

    func resolveItem(_ item: DecisionItem) {
        if item.id.hasPrefix("digest:") {
            dismissHUD(id: item.id)
            return
        }
        do {
            _ = try store.resolveItem(id: item.id, resolvedBy: "manual")
            dismissHUD(id: item.id)
            reloadItems()
            showToast("已标记拍板完成")
        } catch {
            showToast("操作失败：\(error.localizedDescription)")
        }
    }

    func completeOnDingTalkAndResolve(_ item: DecisionItem) {
        guard item.source == .dingtalkTodo, let taskId = item.contextMeta["taskId"], !taskId.isEmpty else {
            resolveItem(item)
            return
        }
        guard let poller = dingtalkPoller else {
            showToast("钉钉同步器未就绪")
            return
        }
        showToast("正在同步钉钉完成状态...")
        Task {
            do {
                try await poller.completeTodo(taskId: taskId)
                _ = try store.resolveItem(id: item.id, resolvedBy: "dingtalk_complete")
                dismissHUD(id: item.id)
                reloadItems()
                showToast("钉钉待办已同步完成")
            } catch {
                showToast("钉钉回写失败：\(error.localizedDescription)")
            }
        }
    }

    func snoozeItem(_ item: DecisionItem, minutes: Int) {
        let until = Date().addingTimeInterval(Double(minutes) * 60)
        snoozeItem(item, until: until, label: "\(minutes) 分钟")
    }

    func snoozeItem(_ item: DecisionItem, until: Date, label: String) {
        if item.id.hasPrefix("digest:") {
            dismissHUD(id: item.id)
            return
        }
        do {
            _ = try store.snoozeItem(id: item.id, until: until)
            dismissHUD(id: item.id)
            reloadItems()
            showToast("已延后 \(label)")
        } catch {
            showToast("延后失败：\(error.localizedDescription)")
        }
    }

    func dismissItem(_ item: DecisionItem) {
        do {
            _ = try store.dismissItem(id: item.id)
            dismissHUD(id: item.id)
            reloadItems()
            showToast("已忽略")
        } catch {
            showToast("忽略失败：\(error.localizedDescription)")
        }
    }

    func reopenItem(_ item: DecisionItem) {
        do {
            _ = try store.reopenItem(id: item.id)
            reloadItems()
            showToast("已重新打开")
        } catch {
            showToast("重开失败：\(error.localizedDescription)")
        }
    }

    func addManualItem(title: String, summary: String, priority: ItemPriority) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        let payload = UpsertItemPayload(
            dedupeKey: "manual:\(UUID().uuidString)",
            source: .manual,
            priority: priority,
            title: cleanTitle,
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        do {
            _ = try store.upsertItem(payload)
            showNewItemSheet = false
            viewMode = .pending
            reloadItems()
            showToast("已加入拍板清单")
        } catch {
            showToast("新增失败：\(error.localizedDescription)")
        }
    }

    func toggleDND(minutes: Int = 30) {
        if isDNDActive {
            settings.dndUntil = nil
            showToast("已结束勿扰模式")
        } else {
            settings.dndUntil = Date().addingTimeInterval(Double(minutes) * 60)
            showToast("已开启勿扰 \(minutes) 分钟")
        }
        saveSettings(restartServices: false)
        pushBadge()
    }

    func saveSettings(restartServices: Bool = true) {
        do {
            try settingsStore.save(settings)
            if restartServices && !isPreviewMode {
                dingtalkPoller?.stop()
                if settings.dingtalkEnabled {
                    dingtalkPoller?.start()
                }
                scheduler?.stop()
                scheduler?.start(interval: 15)
            }
            syncTimers()
            pushBadge()
        } catch {
            showToast("保存设置失败：\(error.localizedDescription)")
        }
    }

    func sendTestHUD() {
        let demo = DecisionItem(
            id: "test:\(UUID().uuidString)",
            dedupeKey: "test:\(UUID().uuidString)",
            source: .agyDesktop,
            priority: .p0,
            title: "DecisionInbox · 测试悬浮拍板提醒",
            summary: "这是一条测试卡片，不会写入正式待办数据库。点击「已拍板」即可收起。",
            jump: JumpAction(type: "app", bundleId: "com.google.antigravity")
        )
        presentPopup(for: demo, reason: "test")
    }

    func moveSelection(delta: Int) {
        let list = filteredItems
        guard !list.isEmpty else { return }
        if let current = selectedItemID, let idx = list.firstIndex(where: { $0.id == current }) {
            let next = max(0, min(list.count - 1, idx + delta))
            selectedItemID = list[next].id
        } else {
            selectedItemID = list.first?.id
        }
    }

    var selectedItem: DecisionItem? {
        guard let id = selectedItemID else { return filteredItems.first }
        return filteredItems.first(where: { $0.id == id }) ?? filteredItems.first
    }

    func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled {
                self.toastMessage = nil
            }
        }
    }
}
