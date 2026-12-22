import AppKit
import SwiftUI
import DecisionInboxCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case agy
    case dingtalk
    case cli

    var id: String { rawValue }

    var label: String {
        switch self {
        case .general: return "通用与提醒"
        case .agy: return "AGY 接入"
        case .dingtalk: return "钉钉接入"
        case .cli: return "扩展与 CLI"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "bell.badge"
        case .agy: return "sparkles"
        case .dingtalk: return "message.badge"
        case .cli: return "terminal"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: SettingsTab = .general
    @State private var digestTimesText = ""
    @State private var whitelistInput = ""
    @State private var blacklistInput = ""
    @State private var keywordInput = ""
    @State private var checkingDWS = false
    @State private var copiedCLI = false

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Rectangle().fill(InboxTheme.subtleBorder(colorScheme)).frame(height: 0.75)
            ScrollView {
                VStack(spacing: 14) {
                    switch selectedTab {
                    case .general: generalTab
                    case .agy: agyTab
                    case .dingtalk: dingtalkTab
                    case .cli: extensionTab
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
        }
        .frame(width: 560, height: 560)
        .background(InboxTheme.panelBackground(colorScheme))
        .onAppear {
            digestTimesText = state.settings.dailyDigestTimes.joined(separator: ", ")
            state.refreshHookStatus()
        }
    }

    // MARK: - 清晰无异常占位顶栏 Tab Bar

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(SettingsTab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(tab.label)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                    }
                    .foregroundColor(active ? .white : .primary.opacity(0.78))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(colorScheme == .dark ? Color.white.opacity(0.03) : Color.white.opacity(0.85))
    }

    // MARK: - 卡片分组辅助

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(InboxTheme.subtleBorder(colorScheme), lineWidth: 0.75)
            )
        }
    }

    private func rowDivider() -> some View {
        Rectangle()
            .fill(InboxTheme.subtleBorder(colorScheme).opacity(0.8))
            .frame(height: 0.75)
            .padding(.leading, 14)
    }

    private func stepperRow(title: String, value: Binding<Int>, unit: String, range: ClosedRange<Int>, step: Int = 1) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12.5))
            Spacer()
            Text("\(value.wrappedValue) \(unit)")
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundColor(.secondary)
                .monospacedDigit()
            Stepper("", value: value, in: range, step: step)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func toggleRow(title: String, isOn: Binding<Bool>, subtitle: String? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - 通用与提醒

    private var generalTab: some View {
        VStack(spacing: 14) {
            settingsGroup("重提节奏") {
                stepperRow(title: "P0 紧急阻塞重提间隔", value: $state.settings.p0NudgeMinutes, unit: "分钟", range: 1...60)
                    .onChange(of: state.settings.p0NudgeMinutes) { _ in state.saveSettings() }
                rowDivider()
                stepperRow(title: "P1 今日拍板重提间隔", value: $state.settings.p1NudgeMinutes, unit: "分钟", range: 5...240, step: 5)
                    .onChange(of: state.settings.p1NudgeMinutes) { _ in state.saveSettings() }
                rowDivider()
                HStack(spacing: 8) {
                    Text("每日汇总收口时间")
                        .font(.system(size: 12.5))
                    Spacer()
                    TextField("", text: $digestTimesText, prompt: Text("11:45, 17:30"))
                        .frame(width: 148)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit { saveDigestTimes() }
                    Button("应用") { saveDigestTimes() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            settingsGroup("弹窗与音效") {
                toggleRow(title: "新提醒播放提示音", isOn: $state.settings.soundEnabled)
                    .onChange(of: state.settings.soundEnabled) { _ in state.saveSettings(restartServices: false) }
                rowDivider()
                toggleRow(
                    title: "当前正盯着来源应用时静默",
                    isOn: $state.settings.suppressWhenSourceFocused,
                    subtitle: "只更新菜单栏角标，不遮挡正在操作的应用"
                )
                .onChange(of: state.settings.suppressWhenSourceFocused) { _ in state.saveSettings(restartServices: false) }
                rowDivider()
                toggleRow(title: "开机自动启动（LaunchAgent）", isOn: $state.settings.launchAtLogin)
                    .onChange(of: state.settings.launchAtLogin) { _ in state.saveSettings(restartServices: false) }
                rowDivider()
                HStack {
                    Text("全局呼出快捷键")
                        .font(.system(size: 12.5))
                    Spacer()
                    HStack(spacing: 4) {
                        keycap("⌥")
                        keycap("⇧")
                        keycap("D")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            settingsGroup("自检") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("测试右上角悬浮拍板卡")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("不会写入数据库，仅验证显示位置与按钮交互")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("发送测试提醒") {
                        state.sendTestHUD()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    private func keycap(_ symbol: String) -> some View {
        Text(symbol)
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .foregroundColor(.primary)
            .frame(minWidth: 22, minHeight: 21)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color(red: 0.94, green: 0.945, blue: 0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(InboxTheme.subtleBorder(colorScheme), lineWidth: 0.75)
            )
    }

    private func saveDigestTimes() {
        let parsed = digestTimesText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        state.settings.dailyDigestTimes = parsed
        state.saveSettings()
        state.showToast("已更新汇总时间")
    }

    // MARK: - AGY 接入

    private var agyTab: some View {
        VStack(spacing: 14) {
            settingsGroup("本地接收服务") {
                HStack {
                    Text("监听地址")
                        .font(.system(size: 12.5))
                    Spacer()
                    Text("127.0.0.1:\(state.settings.httpPort)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                rowDivider()
                HStack {
                    Text("服务状态")
                        .font(.system(size: 12.5))
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(state.httpRunning ? InboxTheme.success : InboxTheme.p0)
                            .frame(width: 7.5, height: 7.5)
                        Text(state.httpRunning ? "运行中" : (state.httpError ?? "未启动"))
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            settingsGroup("AGY Hook 挂载状态 (~/.gemini/config/hooks.json)") {
                hookRow("decision-inbox 节点", ok: state.hookStatus.exists)
                rowDivider()
                hookRow("PreToolUse (ask_question 阻塞提问)", ok: state.hookStatus.preToolUse)
                rowDivider()
                hookRow("Stop (回复结束 / 待拍板识别)", ok: state.hookStatus.stop)
                rowDivider()
                hookRow("PreInvocation (回复后自动消单)", ok: state.hookStatus.preInvocation)
                rowDivider()
                HStack {
                    Text("自动区分 AGY 桌面端与 AGY CLI 来源")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("重新检测") {
                        state.refreshHookStatus()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    private func hookRow(_ title: String, ok: Bool) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12.5))
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(ok ? InboxTheme.success : InboxTheme.p1)
                Text(ok ? "已挂载" : "未配置")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(ok ? InboxTheme.success : InboxTheme.p1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - 钉钉接入

    private var dingtalkTab: some View {
        VStack(spacing: 14) {
            settingsGroup("同步开关与周期") {
                toggleRow(title: "启用钉钉自动同步", isOn: $state.settings.dingtalkEnabled)
                    .onChange(of: state.settings.dingtalkEnabled) { _ in state.saveSettings() }
                rowDivider()
                toggleRow(title: "OA 待我审批（P0，批完自动消单）", isOn: $state.settings.dingtalkOAEnabled)
                    .onChange(of: state.settings.dingtalkOAEnabled) { _ in state.saveSettings() }
                rowDivider()
                toggleRow(title: "我的未完成待办（钉钉完成自动消单）", isOn: $state.settings.dingtalkTodoEnabled)
                    .onChange(of: state.settings.dingtalkTodoEnabled) { _ in state.saveSettings() }
                rowDivider()
                toggleRow(title: "最近 @我 的消息", isOn: $state.settings.dingtalkAtMeEnabled)
                    .onChange(of: state.settings.dingtalkAtMeEnabled) { _ in state.saveSettings() }
                rowDivider()
                stepperRow(title: "轮询频率", value: $state.settings.dingtalkPollIntervalSec, unit: "秒", range: 30...600, step: 15)
                    .onChange(of: state.settings.dingtalkPollIntervalSec) { _ in state.saveSettings() }
                rowDivider()
                stepperRow(title: "@我 回溯天数", value: $state.settings.dingtalkAtMeDays, unit: "天", range: 1...14)
                    .onChange(of: state.settings.dingtalkAtMeDays) { _ in state.saveSettings() }
            }

            settingsGroup("dws CLI 状态") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("dws 路径", text: $state.settings.dwsBinaryPath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        Button(checkingDWS ? "检测中…" : "检测登录") {
                            checkingDWS = true
                            state.saveSettings()
                            Task {
                                await state.checkDWSHealth()
                                checkingDWS = false
                            }
                        }
                        .disabled(checkingDWS)
                        .controlSize(.small)
                    }
                    HStack(spacing: 6) {
                        Circle()
                            .fill(state.dwsHealthy == true ? InboxTheme.success : (state.dwsHealthy == false ? InboxTheme.p0 : .gray))
                            .frame(width: 7, height: 7)
                        Text(state.dwsHealthText)
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("立即同步一次") {
                            state.triggerDingTalkSync()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            settingsGroup("@我 降噪过滤") {
                toggleRow(title: "仅保留命中拍板关键词的 @我 消息", isOn: $state.settings.dingtalkKeywordFilterEnabled)
                    .onChange(of: state.settings.dingtalkKeywordFilterEnabled) { _ in state.saveSettings(restartServices: false) }
                rowDivider()
                tagEditor(
                    title: "白名单群（留空 = 全部群）",
                    placeholder: "输入群名后回车",
                    items: state.settings.dingtalkWhitelistGroups,
                    input: $whitelistInput,
                    onAdd: { value in
                        if !state.settings.dingtalkWhitelistGroups.contains(value) {
                            state.settings.dingtalkWhitelistGroups.append(value)
                            state.saveSettings(restartServices: false)
                        }
                    },
                    onRemove: { value in
                        state.settings.dingtalkWhitelistGroups.removeAll { $0 == value }
                        state.saveSettings(restartServices: false)
                    }
                )
                rowDivider()
                tagEditor(
                    title: "黑名单群（屏蔽闲聊）",
                    placeholder: "输入要屏蔽的群名",
                    items: state.settings.dingtalkBlacklistGroups,
                    input: $blacklistInput,
                    onAdd: { value in
                        if !state.settings.dingtalkBlacklistGroups.contains(value) {
                            state.settings.dingtalkBlacklistGroups.append(value)
                            state.saveSettings(restartServices: false)
                        }
                    },
                    onRemove: { value in
                        state.settings.dingtalkBlacklistGroups.removeAll { $0 == value }
                        state.saveSettings(restartServices: false)
                    }
                )
                rowDivider()
                tagEditor(
                    title: "拍板关键词",
                    placeholder: "添加关键词（如 评审 / 发版）",
                    items: state.settings.dingtalkDecisionKeywords,
                    input: $keywordInput,
                    onAdd: { value in
                        if !state.settings.dingtalkDecisionKeywords.contains(value) {
                            state.settings.dingtalkDecisionKeywords.append(value)
                            state.saveSettings(restartServices: false)
                        }
                    },
                    onRemove: { value in
                        state.settings.dingtalkDecisionKeywords.removeAll { $0 == value }
                        state.saveSettings(restartServices: false)
                    }
                )
            }
        }
    }

    private func tagEditor(
        title: String,
        placeholder: String,
        items: [String],
        input: Binding<String>,
        onAdd: @escaping (String) -> Void,
        onRemove: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
            HStack(spacing: 6) {
                TextField(placeholder, text: input)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .onSubmit {
                        let v = input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !v.isEmpty { onAdd(v); input.wrappedValue = "" }
                    }
                Button("添加") {
                    let v = input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty { onAdd(v); input.wrappedValue = "" }
                }
                .controlSize(.small)
            }
            if !items.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(items, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text(tag)
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                            Button {
                                onRemove(tag)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - 扩展与 CLI

    private var extensionTab: some View {
        let sample = """
        # 推送一条待拍板事项
        decision-inbox push \\
          --title "确认发布 v2.3" \\
          --summary "测试已全部通过，是否合入 main？" \\
          --priority p0 \\
          --key "release:v2.3"

        # 完成后自动消单
        decision-inbox resolve --key "release:v2.3"

        # 或直接调本地 HTTP API
        curl -X POST http://127.0.0.1:\(state.settings.httpPort)/v1/items \\
          -H "Content-Type: application/json" \\
          -d '{"dedupe_key":"demo:1","source":"webhook","priority":"p0","title":"待拍板"}'
        """
        return VStack(alignment: .leading, spacing: 12) {
            Text("后续接入 Codex、Claude Code、飞书或 Mac mini 定时任务，只需要调同一个本地 CLI 或 HTTP 接口，无需改动客户端。")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(sample)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(InboxTheme.subtleBorder(colorScheme), lineWidth: 0.75)
                )

            HStack {
                Spacer()
                Button(copiedCLI ? "已复制命令" : "复制示例") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sample, forType: .string)
                    copiedCLI = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedCLI = false }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }
}
