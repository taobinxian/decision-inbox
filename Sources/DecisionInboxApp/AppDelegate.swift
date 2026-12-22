import AppKit
import Carbon.HIToolbox
import SwiftUI
import DecisionInboxCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var hudController: FloatingHUDController!
    private var settingsWindow: NSWindow?
    private var state: AppState!
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    private static var sharedForHotKey: AppDelegate?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let previewDir = previewOutputDirectory() {
            renderScreenshotsAndExit(to: previewDir)
            return
        }

        NSApp.setActivationPolicy(.accessory)
        Self.sharedForHotKey = self

        let store: InboxStore
        do {
            store = try InboxStore()
        } catch {
            let alert = NSAlert()
            alert.messageText = "DecisionInbox 初始化本地数据库失败"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        state = AppState(store: store)
        setupPopover()
        setupStatusItem()
        setupHUD()
        bindCallbacks()
        registerGlobalHotKey()
        state.startServices()
        updateStatusItem(pending: state.pendingCount, hasP0: state.p0PendingCount > 0, isDND: state.isDNDActive)
    }

    func applicationWillTerminate(_ notification: Notification) {
        state?.stopServices()
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let eventHandlerRef { RemoveEventHandler(eventHandlerRef) }
    }

    private func setupPopover() {
        let popover = NSPopover()
        popover.contentSize = NSSize(width: 432, height: 560)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: MainPopoverView(state: state))
        self.popover = popover
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }
        self.statusItem = item
    }

    private func setupHUD() {
        hudController = FloatingHUDController(state: state) { [weak self] in
            self?.openPopover()
        }
    }

    private func bindCallbacks() {
        state.onBadgeChanged = { [weak self] pending, hasP0, isDND in
            self?.updateStatusItem(pending: pending, hasP0: hasP0, isDND: isDND)
        }
        state.onHUDChanged = { [weak self] entries in
            self?.hudController.update(entries: entries)
        }
        state.onClosePopover = { [weak self] in
            self?.popover.performClose(nil)
        }
        state.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        state.onRequestQuit = {
            NSApp.terminate(nil)
        }
    }

    private func updateStatusItem(pending: Int, hasP0: Bool, isDND: Bool) {
        guard let button = statusItem?.button else { return }
        let symbolName = isDND ? "moon.fill" : (pending > 0 ? "tray.full.fill" : "checkmark.circle")
        let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: "DecisionInbox")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium))

        if hasP0 && !isDND, let base = baseImage {
            button.image = drawImageWithDot(base: base, dotColor: .systemRed)
            button.image?.isTemplate = false
        } else {
            baseImage?.isTemplate = true
            button.image = baseImage
        }

        if pending > 0 {
            button.title = " \(pending)"
            button.attributedTitle = NSAttributedString(
                string: " \(pending)",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: hasP0 ? .bold : .medium),
                    .foregroundColor: isDND ? NSColor.secondaryLabelColor : (hasP0 ? NSColor.systemRed : NSColor.labelColor)
                ]
            )
        } else {
            button.title = ""
        }
        button.toolTip = pending > 0
            ? "DecisionInbox：\(pending) 项待拍板（快捷键 ⌥⇧D）"
            : "DecisionInbox：当前已清空（快捷键 ⌥⇧D）"
    }

    private func drawImageWithDot(base: NSImage, dotColor: NSColor) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let img = NSImage(size: size)
        img.lockFocus()
        let tint = NSColor.labelColor
        let tinted = NSImage(size: base.size)
        tinted.lockFocus()
        tint.set()
        let srcRect = NSRect(origin: .zero, size: base.size)
        base.draw(in: srcRect)
        srcRect.fill(using: .sourceAtop)
        tinted.unlockFocus()
        tinted.draw(in: NSRect(x: 0, y: 1, width: 16, height: 16))
        dotColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: 12.5, y: 10.5, width: 6.5, height: 6.5)).fill()
        img.unlockFocus()
        return img
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            openPopover()
        }
    }

    func openPopover() {
        guard let button = statusItem.button else { return }
        state.reloadItems()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverWillShow(_ notification: Notification) {
        state.setPopoverVisible(true)
    }

    func popoverDidClose(_ notification: Notification) {
        state.setPopoverVisible(false)
    }

    func openSettingsWindow() {
        popover.performClose(nil)
        if let win = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "DecisionInbox 设置"
        win.center()
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: SettingsView(state: state))
        self.settingsWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    // MARK: - 全局快捷键 ⌥⇧D

    private func registerGlobalHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, _, _ in
            DispatchQueue.main.async {
                AppDelegate.sharedForHotKey?.togglePopover(nil)
            }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType, nil, &eventHandlerRef)
        let hotKeyID = EventHotKeyID(signature: OSType(0x44494258), id: 1) // "DIBX"
        RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(optionKey | shiftKey), hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // MARK: - 离线高清截图渲染（用于独立视觉走查）

    private func previewOutputDirectory() -> URL? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--screenshot-preview"), idx + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[idx + 1], isDirectory: true)
    }

    private func renderScreenshotsAndExit(to dir: URL) {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let store = try InboxStore(path: ":memory:")
            let now = Date()

            // 1) Populated 主面板样本
            let samples: [UpsertItemPayload] = [
                UpsertItemPayload(
                    dedupeKey: "demo:agy-desktop",
                    source: .agyDesktop,
                    priority: .p0,
                    title: "DecisionInbox · 等你确认发布方案",
                    summary: "v1 原生界面已完成编译，是否直接合并到 main 并启用 LaunchAgent？",
                    jump: JumpAction(type: "app", bundleId: "com.google.antigravity")
                ),
                UpsertItemPayload(
                    dedupeKey: "demo:oa",
                    source: .dingtalkOA,
                    priority: .p0,
                    title: "服务器扩容预算审批（¥12,800）",
                    summary: "发起人：张明 · 申请时间 10:15",
                    jump: JumpAction(type: "app", bundleId: "com.alibaba.DingTalkMac")
                ),
                UpsertItemPayload(
                    dedupeKey: "demo:agy-cli",
                    source: .agyCLI,
                    priority: .p1,
                    title: "backend-api · 请确认数据库迁移策略",
                    summary: "发现 2 个旧索引已无引用，是否在本轮 MR 一并删除？",
                    jump: JumpAction(type: "terminal", workspacePath: "/path/to/backend-api", termProgram: "ghostty")
                ),
                UpsertItemPayload(
                    dedupeKey: "demo:todo",
                    source: .dingtalkTodo,
                    priority: .p1,
                    title: "Q4 里程碑方案评审待办",
                    summary: "钉钉待办 · 未设置截止时间",
                    contextMeta: ["taskId": "demo_task_001"],
                    jump: JumpAction(type: "app", bundleId: "com.alibaba.DingTalkMac")
                ),
                UpsertItemPayload(
                    dedupeKey: "demo:atme",
                    source: .dingtalkAtMe,
                    priority: .p1,
                    title: "核心研发群 · Alex",
                    summary: "@你 api-gateway 今晚是否跟版发出去？",
                    jump: JumpAction(type: "app", bundleId: "com.alibaba.DingTalkMac")
                )
            ]
            var createdItems: [DecisionItem] = []
            for (idx, p) in samples.enumerated() {
                let res = try store.upsertItem(p, now: now.addingTimeInterval(-Double((idx + 1) * 420)))
                createdItems.append(res.item)
            }

            let previewState = AppState(store: store, previewMode: true)
            previewState.httpRunning = true
            previewState.hookStatus = AGYHookStatus(exists: true, preToolUse: true, preInvocation: true, stop: true)
            previewState.dingtalkSyncStatus.oa = SubSourceSyncStatus(lastSyncAt: now.addingTimeInterval(-45), ok: true, fetchedCount: 1)
            previewState.dingtalkSyncStatus.todo = SubSourceSyncStatus(lastSyncAt: now.addingTimeInterval(-45), ok: true, fetchedCount: 1)
            previewState.dingtalkSyncStatus.atMe = SubSourceSyncStatus(lastSyncAt: now.addingTimeInterval(-45), ok: true, fetchedCount: 1)
            previewState.dwsHealthText = "dws 可用"
            previewState.dwsHealthy = true
            previewState.reloadItems()
            previewState.selectedItemID = previewState.filteredItems.first?.id

            try renderView(
                MainPopoverView(state: previewState),
                size: NSSize(width: 432, height: 560),
                to: dir.appendingPathComponent("popover_populated.png")
            )

            // 2) HUD 悬浮堆叠预览
            previewState.hudEntries = [
                HUDEntry(id: createdItems[0].id, item: createdItems[0], reason: "new", shownAt: now, autoDismissSeconds: nil),
                HUDEntry(id: createdItems[1].id, item: createdItems[1], reason: "nudge_p0", shownAt: now, autoDismissSeconds: nil),
                HUDEntry(id: createdItems[4].id, item: createdItems[4], reason: "dingtalk", shownAt: now, autoDismissSeconds: 8)
            ]
            try renderView(
                FloatingHUDStackView(state: previewState, onOpenInbox: {})
                    .padding(20)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.14, green: 0.18, blue: 0.28), Color(red: 0.08, green: 0.10, blue: 0.16)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    ),
                size: NSSize(width: 404, height: 480),
                to: dir.appendingPathComponent("hud_stack.png")
            )

            // 3) Settings 窗口预览
            try renderView(
                SettingsView(state: previewState),
                size: NSSize(width: 560, height: 560),
                to: dir.appendingPathComponent("settings.png")
            )

            // 4) 空态预览
            let emptyStore = try InboxStore(path: ":memory:")
            let emptyState = AppState(store: emptyStore, previewMode: true)
            emptyState.httpRunning = true
            emptyState.hookStatus = AGYHookStatus(exists: true, preToolUse: true, preInvocation: true, stop: true)
            emptyState.dingtalkSyncStatus.oa = SubSourceSyncStatus(lastSyncAt: now.addingTimeInterval(-30), ok: true)
            emptyState.reloadItems()
            try renderView(
                MainPopoverView(state: emptyState),
                size: NSSize(width: 432, height: 560),
                to: dir.appendingPathComponent("popover_empty.png")
            )

            print("Rendered screenshots to \(dir.path)")
            exit(0)
        } catch {
            fputs("Screenshot render failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private func renderView<V: View>(_ view: V, size: NSSize, to url: URL) throws {
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, .light))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: url, options: .atomic)
    }
}
