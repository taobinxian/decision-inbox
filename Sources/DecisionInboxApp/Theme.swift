import AppKit
import SwiftUI
import DecisionInboxCore

enum InboxTheme {
    // 语义优先级色（徽标与色条）
    static let p0 = Color(red: 0.863, green: 0.149, blue: 0.149) // #DC2626 珊瑚红
    static let p1 = Color(red: 0.780, green: 0.416, blue: 0.000) // #C76A00 深琥珀（白字对比度 ≥ 4.5:1）
    static let p2 = Color(red: 0.145, green: 0.388, blue: 0.922) // #2563EB 靛蓝

    static let p0Soft = Color(red: 0.937, green: 0.267, blue: 0.267)
    static let p1Soft = Color(red: 0.961, green: 0.620, blue: 0.043)
    static let p2Soft = Color(red: 0.231, green: 0.510, blue: 0.965)

    // 语义画布与卡片（浅色清爽明亮、深色通透克制）
    static func panelBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.13) : Color(red: 0.965, green: 0.969, blue: 0.976)
    }

    static func cardBackground(_ scheme: ColorScheme, hovered: Bool = false, selected: Bool = false) -> Color {
        if selected {
            return Color.accentColor.opacity(scheme == .dark ? 0.18 : 0.08)
        }
        if scheme == .dark {
            return Color.white.opacity(hovered ? 0.10 : 0.065)
        }
        return hovered ? Color.white : Color.white.opacity(0.96)
    }

    static func subtleBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.085)
    }

    static let success = Color(red: 0.055, green: 0.525, blue: 0.310) // #0E864F 高对比绿

    // 来源色
    static let agyDesktop = Color(red: 0.486, green: 0.365, blue: 0.980) // 靛紫
    static let agyCLI = Color(red: 0.078, green: 0.722, blue: 0.651)     // 青绿
    static let dingtalk = Color(red: 0.055, green: 0.486, blue: 0.988)   // 钉钉蓝
    static let dingtalkOA = Color(red: 0.898, green: 0.282, blue: 0.302) // 审批红
    static let dingtalkAt = Color(red: 0.055, green: 0.647, blue: 0.914) // 天蓝
    static let manual = Color.secondary

    static func priorityColor(_ priority: ItemPriority) -> Color {
        switch priority {
        case .p0: return p0
        case .p1: return p1
        case .p2: return p2
        }
    }

    static func prioritySoftColor(_ priority: ItemPriority) -> Color {
        switch priority {
        case .p0: return p0Soft
        case .p1: return p1Soft
        case .p2: return p2Soft
        }
    }

    static func sourceColor(_ source: ItemSource) -> Color {
        switch source {
        case .agyDesktop: return agyDesktop
        case .agyCLI: return agyCLI
        case .dingtalkOA: return dingtalkOA
        case .dingtalkTodo: return dingtalk
        case .dingtalkAtMe: return dingtalkAt
        case .manual, .webhook: return manual
        }
    }

    static func sourceSymbol(_ source: ItemSource) -> String {
        switch source {
        case .agyDesktop: return "sparkles"
        case .agyCLI: return "terminal.fill"
        case .dingtalkOA: return "checkmark.seal.fill"
        case .dingtalkTodo: return "checklist"
        case .dingtalkAtMe: return "at"
        case .manual: return "pin.fill"
        case .webhook: return "paperplane.fill"
        }
    }

    static func waitDurationText(since date: Date, now: Date = Date()) -> String {
        let elapsed = max(0, Int(now.timeIntervalSince(date)))
        if elapsed < 60 { return "刚刚" }
        let minutes = elapsed / 60
        if minutes < 60 { return "已等 \(minutes)m" }
        let hours = minutes / 60
        let remMin = minutes % 60
        if hours < 24 {
            return remMin == 0 ? "已等 \(hours)h" : "已等 \(hours)h \(remMin)m"
        }
        let days = hours / 24
        return "已等 \(days)d"
    }

    static func shortTime(_ date: Date?) -> String {
        guard let date else { return "从未" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: date)
    }

    static func tomorrowMorning() -> Date {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return cal.date(bySettingHour: 9, minute: 30, second: 0, of: tomorrow) ?? tomorrow
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    init(
        material: NSVisualEffectView.Material = .popover,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct SourceBadge: View {
    let source: ItemSource
    var compact: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = InboxTheme.sourceColor(source)
        HStack(spacing: 4) {
            Image(systemName: InboxTheme.sourceSymbol(source))
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
            Text(source.displayName)
                .font(.system(size: compact ? 10 : 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundColor(color)
        .padding(.horizontal, compact ? 6 : 7)
        .padding(.vertical, 2.5)
        .background(
            Capsule()
                .fill(color.opacity(colorScheme == .dark ? 0.20 : 0.11))
        )
    }
}

struct PriorityPill: View {
    let priority: ItemPriority
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let fg = InboxTheme.priorityColor(priority)
        let bg = InboxTheme.prioritySoftColor(priority)
        Text(priority.label)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundColor(fg)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(bg.opacity(colorScheme == .dark ? 0.22 : 0.13))
            )
    }
}
