import SwiftUI
import DecisionInboxCore

struct MainPopoverView: View {
    @ObservedObject var state: AppState
    @State private var newTitle = ""
    @State private var newSummary = ""
    @State private var newPriority: ItemPriority = .p1
    @FocusState private var titleFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                headerBar
                Rectangle().fill(InboxTheme.subtleBorder(colorScheme)).frame(height: 0.75)
                filterBar
                if state.showNewItemSheet {
                    newItemDrawer
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                contentArea
                Rectangle().fill(InboxTheme.subtleBorder(colorScheme)).frame(height: 0.75)
                statusFooter
            }
            if let toast = state.toastMessage {
                Text(toast)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .padding(.bottom, 42)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: 432, height: 560)
        .background(InboxTheme.panelBackground(colorScheme))
        .animation(.easeInOut(duration: 0.16), value: state.showNewItemSheet)
        .animation(.easeInOut(duration: 0.18), value: state.toastMessage)
        .background(keyboardShortcutsBridge)
    }

    // MARK: - 顶栏

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(state.p0PendingCount > 0 ? InboxTheme.p0 : Color.accentColor)
                Text("拍板收件箱")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
            }

            if state.pendingCount > 0 {
                Text("\(state.pendingCount) 待拍板")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(state.p0PendingCount > 0 ? InboxTheme.p0 : InboxTheme.p1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill((state.p0PendingCount > 0 ? InboxTheme.p0 : InboxTheme.p1).opacity(0.14))
                    )
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                state.toggleDND(minutes: 30)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: state.isDNDActive ? "moon.fill" : "moon")
                        .font(.system(size: 11, weight: .medium))
                    if state.isDNDActive {
                        Text("勿扰中")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                }
                .foregroundColor(state.isDNDActive ? InboxTheme.agyDesktop : .secondary)
                .padding(.horizontal, state.isDNDActive ? 7 : 5)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(state.isDNDActive ? InboxTheme.agyDesktop.opacity(0.14) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .help(state.isDNDActive ? "点击结束勿扰" : "开启勿扰 30 分钟")

            Button {
                state.triggerDingTalkSync()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("立即同步钉钉")

            Button {
                state.showNewItemSheet.toggle()
                if state.showNewItemSheet {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        titleFocused = true
                    }
                }
            } label: {
                Image(systemName: state.showNewItemSheet ? "xmark.circle" : "plus.circle")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(state.showNewItemSheet ? .secondary : .primary.opacity(0.75))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("手动新增拍板事项 (⌘N)")

            Button {
                state.onOpenSettings?()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("偏好设置 (⌘,)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - 筛选条

    private var filterBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(SourceFilterTab.allCases) { tab in
                    let active = state.selectedTab == tab
                    let count = state.viewMode == .pending ? state.count(for: tab) : 0
                    Button {
                        state.selectedTab = tab
                        state.selectedItemID = state.filteredItems.first?.id
                    } label: {
                        HStack(spacing: 3) {
                            Text(tab.label)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundColor(active ? .white.opacity(0.95) : .secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 0.5)
                                    .background(
                                        Capsule().fill(active ? Color.white.opacity(0.24) : Color.primary.opacity(0.08))
                                    )
                            }
                        }
                        .foregroundColor(active ? .white : .primary.opacity(0.78))
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(active ? Color.accentColor : Color.primary.opacity(0.05))
                        )
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            HStack {
                Picker("", selection: $state.viewMode) {
                    ForEach(InboxViewMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 156)

                Spacer()

                if !state.filteredItems.isEmpty {
                    Text(state.viewMode == .pending ? "↑↓ 切换 · ↵ 去处理 · Space 已拍板" : "保留最近 30 天记录")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.02))
    }

    // MARK: - 快速新建抽屉

    private var newItemDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("要拍板什么？（必填）", text: $newTitle)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .focused($titleFocused)
                .onSubmit { submitNewItem() }

            TextField("补充上下文或选项（可选）", text: $newSummary)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))

            HStack(spacing: 8) {
                Picker("优先级", selection: $newPriority) {
                    Text("P0 紧急").tag(ItemPriority.p0)
                    Text("P1 今日").tag(ItemPriority.p1)
                    Text("P2 常规").tag(ItemPriority.p2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 185)

                Spacer()

                Button("取消") {
                    newTitle = ""
                    newSummary = ""
                    state.showNewItemSheet = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("加入清单") {
                    submitNewItem()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.06))
        .overlay(Divider().opacity(0.6), alignment: .bottom)
    }

    private func submitNewItem() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        state.addManualItem(title: title, summary: newSummary, priority: newPriority)
        newTitle = ""
        newSummary = ""
        newPriority = .p1
    }

    // MARK: - 主列表 / 空态

    private var contentArea: some View {
        let items = state.filteredItems
        return Group {
            if items.isEmpty {
                emptyStateView
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(items) { item in
                                InboxItemRowView(
                                    item: item,
                                    isSelected: state.selectedItemID == item.id,
                                    isHistory: state.viewMode == .history,
                                    now: state.nowTick,
                                    onSelect: { state.selectedItemID = item.id },
                                    onJump: { state.jumpToItem(item) },
                                    onResolve: { state.resolveItem(item) },
                                    onCompleteDingTalk: item.source == .dingtalkTodo ? {
                                        state.completeOnDingTalkAndResolve(item)
                                    } : nil,
                                    onSnooze15: { state.snoozeItem(item, minutes: 15) },
                                    onSnooze60: { state.snoozeItem(item, minutes: 60) },
                                    onSnoozeTomorrow: {
                                        state.snoozeItem(item, until: InboxTheme.tomorrowMorning(), label: "至明早 09:30")
                                    },
                                    onDismiss: { state.dismissItem(item) },
                                    onReopen: { state.reopenItem(item) }
                                )
                                .id(item.id)
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: state.selectedItemID) { newID in
                        if let newID {
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [
                            InboxTheme.panelBackground(colorScheme).opacity(0),
                            InboxTheme.panelBackground(colorScheme).opacity(0.95)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 18)
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(red: 0.08, green: 0.62, blue: 0.36).opacity(0.12))
                    .frame(width: 56, height: 56)
                Image(systemName: state.viewMode == .pending ? "checkmark.circle.fill" : "clock.arrow.circlepath")
                    .font(.system(size: 26))
                    .foregroundColor(state.viewMode == .pending ? Color(red: 0.08, green: 0.62, blue: 0.36) : .secondary)
            }
            Text(state.viewMode == .pending ? "当前没有待拍板事项" : "暂无已拍板记录")
                .font(.system(size: 14, weight: .semibold))
            Text(state.viewMode == .pending ? "AGY 提问、结束回复或钉钉新审批/待办到来时\n会自动汇总到这里并弹出提醒。" : "处理过的事项会自动归档到这里，方便晚间复盘。")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)

            if state.viewMode == .pending {
                HStack(spacing: 8) {
                    Button {
                        state.sendTestHUD()
                    } label: {
                        Label("测试悬浮提醒", systemImage: "bell.badge")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        state.triggerDingTalkSync()
                    } label: {
                        Label("同步钉钉", systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 底栏状态条

    private var statusFooter: some View {
        let hookOK = state.hookStatus.exists && state.hookStatus.preToolUse && state.hookStatus.preInvocation && state.hookStatus.stop
        let dtErrors = [state.dingtalkSyncStatus.oa, state.dingtalkSyncStatus.todo, state.dingtalkSyncStatus.atMe]
            .compactMap(\.errorMessage)
        let lastDTSync = [state.dingtalkSyncStatus.oa.lastSyncAt, state.dingtalkSyncStatus.todo.lastSyncAt, state.dingtalkSyncStatus.atMe.lastSyncAt]
            .compactMap { $0 }
            .max()
        let dtSyncing = state.dingtalkSyncStatus.oa.isSyncing || state.dingtalkSyncStatus.todo.isSyncing || state.dingtalkSyncStatus.atMe.isSyncing

        return HStack(spacing: 10) {
            statusDot(
                color: (state.httpRunning && hookOK) ? Color(red: 0.08, green: 0.65, blue: 0.38) : InboxTheme.p1,
                text: hookOK ? "AGY Hook" : "Hook 未完备"
            )
            .help("API: \(state.httpRunning ? "运行中 (127.0.0.1:\(state.settings.httpPort))" : (state.httpError ?? "未启动")) | PreToolUse: \(state.hookStatus.preToolUse) PreInvocation: \(state.hookStatus.preInvocation) Stop: \(state.hookStatus.stop)")

            statusDot(
                color: !state.settings.dingtalkEnabled ? .gray : (dtErrors.isEmpty ? (dtSyncing ? InboxTheme.p2 : Color(red: 0.08, green: 0.65, blue: 0.38)) : InboxTheme.p0),
                text: !state.settings.dingtalkEnabled ? "钉钉已停用" : (dtSyncing ? "钉钉同步中…" : (dtErrors.isEmpty ? "钉钉 \(InboxTheme.shortTime(lastDTSync))" : "钉钉异常"))
            )
            .help(dtErrors.isEmpty ? "上次同步：\(InboxTheme.shortTime(lastDTSync))" : dtErrors.joined(separator: "\n"))

            Spacer()

            Button("退出") {
                state.onRequestQuit?()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5))
            .foregroundColor(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.03))
    }

    private func statusDot(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: - 键盘流

    private var keyboardShortcutsBridge: some View {
        Group {
            Button("") { state.moveSelection(delta: -1) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { state.moveSelection(delta: 1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") {
                if let item = state.selectedItem { state.jumpToItem(item) }
            }.keyboardShortcut(.return, modifiers: [])
            Button("") {
                if state.viewMode == .pending, let item = state.selectedItem { state.resolveItem(item) }
            }.keyboardShortcut(.space, modifiers: [])
            Button("") {
                if state.viewMode == .pending, let item = state.selectedItem { state.snoozeItem(item, minutes: 15) }
            }.keyboardShortcut("s", modifiers: [])
            Button("") {
                state.showNewItemSheet = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { titleFocused = true }
            }.keyboardShortcut("n", modifiers: .command)
            Button("") { state.onOpenSettings?() }.keyboardShortcut(",", modifiers: .command)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }
}

private struct InboxItemRowView: View {
    let item: DecisionItem
    let isSelected: Bool
    let isHistory: Bool
    let now: Date
    let onSelect: () -> Void
    let onJump: () -> Void
    let onResolve: () -> Void
    let onCompleteDingTalk: (() -> Void)?
    let onSnooze15: () -> Void
    let onSnooze60: () -> Void
    let onSnoozeTomorrow: () -> Void
    let onDismiss: () -> Void
    let onReopen: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let accent = InboxTheme.priorityColor(item.priority)
        let stripe = InboxTheme.prioritySoftColor(item.priority)
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(isHistory ? Color.secondary.opacity(0.35) : stripe)
                .frame(width: 3.5)
                .padding(.vertical, 9)
                .padding(.leading, 8)

            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        SourceBadge(source: item.source, compact: true)
                        PriorityPill(priority: item.priority)
                        Spacer(minLength: 4)
                        Text(isHistory ? resolvedLabel : InboxTheme.waitDurationText(since: item.createdAt, now: now))
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    Text(item.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(isHistory ? .secondary : .primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if !item.summary.isEmpty {
                        Text(item.summary)
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { onSelect() }

                HStack(spacing: 6) {
                    if isHistory {
                        Spacer()
                        Button(action: onReopen) {
                            Label("重新打开", systemImage: "arrow.uturn.backward")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        if !(item.source == .manual && item.jump.type == "none") {
                            Button(action: onJump) {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text("去处理")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent))
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        Menu {
                            Button("延后 15 分钟", action: onSnooze15)
                            Button("延后 1 小时", action: onSnooze60)
                            Button("延后至明早 09:30", action: onSnoozeTomorrow)
                            Divider()
                            if let onCompleteDingTalk {
                                Button("在钉钉同步标记完成", action: onCompleteDingTalk)
                            }
                            Button("忽略此条", role: .destructive, action: onDismiss)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "clock")
                                    .font(.system(size: 9.5, weight: .medium))
                                Text("延后")
                                    .font(.system(size: 11, weight: .medium))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .foregroundColor(.primary.opacity(0.84))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06)))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()

                        Spacer(minLength: 4)

                        Button(action: onResolve) {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                Text("已拍板")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(InboxTheme.success)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(InboxTheme.success.opacity(colorScheme == .dark ? 0.22 : 0.11))
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(InboxTheme.cardBackground(colorScheme, hovered: isHovered, selected: isSelected))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.58) : InboxTheme.subtleBorder(colorScheme),
                    lineWidth: isSelected ? 1.2 : 0.8
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.20 : 0.04), radius: 4, x: 0, y: 1.5)
        .onHover { isHovered = $0 }
    }

    private var resolvedLabel: String {
        let prefix: String
        if item.status == .dismissed {
            prefix = "已忽略"
        } else if item.resolvedBy == "auto" {
            prefix = "自动消单"
        } else if item.resolvedBy == "dingtalk_complete" {
            prefix = "钉钉同步完成"
        } else {
            prefix = "已拍板"
        }
        return "\(prefix) · \(InboxTheme.shortTime(item.updatedAt))"
    }
}
