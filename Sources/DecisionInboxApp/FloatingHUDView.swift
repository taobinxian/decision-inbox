import SwiftUI
import DecisionInboxCore

struct FloatingHUDStackView: View {
    @ObservedObject var state: AppState
    var onOpenInbox: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(state.hudEntries) { entry in
                FloatingHUDCardView(
                    entry: entry,
                    now: state.nowTick,
                    onOpen: {
                        if entry.id.hasPrefix("digest:") {
                            state.dismissHUD(id: entry.id)
                            onOpenInbox()
                        } else {
                            state.jumpToItem(entry.item)
                        }
                    },
                    onSnooze: {
                        state.snoozeItem(entry.item, minutes: 15)
                    },
                    onResolve: {
                        state.resolveItem(entry.item)
                    },
                    onCompleteDingTalk: entry.item.source == .dingtalkTodo ? {
                        state.completeOnDingTalkAndResolve(entry.item)
                    } : nil,
                    onClose: {
                        state.dismissHUD(id: entry.id)
                    }
                )
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(10)
        .onHover { hovering in
            state.isHoveringHUD = hovering
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: state.hudEntries.map(\.id))
    }
}

struct FloatingHUDCardView: View {
    let entry: HUDEntry
    let now: Date
    let onOpen: () -> Void
    let onSnooze: () -> Void
    let onResolve: () -> Void
    let onCompleteDingTalk: (() -> Void)?
    let onClose: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let item = entry.item
        let accent = InboxTheme.priorityColor(item.priority)
        let stripe = InboxTheme.prioritySoftColor(item.priority)

        HStack(spacing: 0) {
            // 左侧优先级色条
            RoundedRectangle(cornerRadius: 2)
                .fill(stripe)
                .frame(width: 4)
                .padding(.vertical, 10)
                .padding(.leading, 10)

            VStack(alignment: .leading, spacing: 8) {
                // 头部：来源 + 优先级 + 等待时长 + 关闭
                HStack(spacing: 6) {
                    if entry.id.hasPrefix("digest:") {
                        HStack(spacing: 4) {
                            Image(systemName: "tray.full.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text("收件汇总")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundColor(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(accent.opacity(0.14)))
                    } else {
                        SourceBadge(source: item.source, compact: true)
                    }
                    PriorityPill(priority: item.priority)
                    if entry.reason.hasPrefix("nudge") {
                        Text("二次提醒")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text(InboxTheme.waitDurationText(since: item.createdAt, now: now))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color.primary.opacity(isHovered ? 0.08 : 0.0)))
                    }
                    .buttonStyle(.plain)
                    .help("暂收进菜单栏")
                }

                // 标题与摘要
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primary)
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

                // 操作按钮
                HStack(spacing: 7) {
                    Button(action: onOpen) {
                        HStack(spacing: 4) {
                            Image(systemName: entry.id.hasPrefix("digest:") ? "tray" : "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                            Text(entry.id.hasPrefix("digest:") ? "查看清单" : "去处理")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent))
                    }
                    .buttonStyle(.plain)

                    if !entry.id.hasPrefix("digest:") {
                        Button(action: onSnooze) {
                            HStack(spacing: 4) {
                                Image(systemName: "clock")
                                    .font(.system(size: 10, weight: .medium))
                                Text("延后 15m")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundColor(.primary.opacity(0.86))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.065))
                            )
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 0)

                        Button(action: onResolve) {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                Text("已拍板")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundColor(InboxTheme.success)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(InboxTheme.success.opacity(colorScheme == .dark ? 0.22 : 0.11))
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
        }
        .frame(width: 344)
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        colorScheme == .dark
                        ? Color(white: 0.14).opacity(0.86)
                        : Color.white.opacity(0.92)
                    )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isHovered
                    ? accent.opacity(0.55)
                    : (colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.75)),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.26), radius: 18, x: 0, y: 8)
        .onHover { isHovered = $0 }
        .contextMenu {
            if let onCompleteDingTalk {
                Button("在钉钉同步标记完成", action: onCompleteDingTalk)
            }
            Button("延后 1 小时") { onSnooze() }
            Button("暂收进菜单栏", action: onClose)
        }
    }
}
