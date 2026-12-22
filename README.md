# DecisionInbox

原生 macOS 菜单栏「拍板收件箱」（SwiftUI + AppKit），把分散在 **Antigravity 桌面端**、**Antigravity CLI** 与 **钉钉** 中等待你确认、审批、拍板的事项聚合到桌面，支持右上角不抢焦点悬浮卡片提醒、一键直达目标应用，以及处理后自动消单。

## 核心能力

- **三大来源开箱即用**：
  - **AGY 桌面端 (`com.google.antigravity`)**：通过 `~/.gemini/config/hooks.json` 实时捕获 `ask_question` 阻塞提问（`P0`）与 `Stop` 轮次结束（仅提取真实 `PLANNER_RESPONSE`，跳过工具输出 `GENERIC`）；你在对话里发出下一条消息（`PreInvocation`）即自动消单。
  - **AGY CLI**：与桌面端共用同一套非阻塞 Hook，按 `transcriptPath` 自动区分来源，点击「去处理」唤起对应终端并复制工作区路径。
  - **钉钉 (`dws` CLI)**：自动清除代理直连轮询三类子源——OA 待我审批（`P0`，批完自动消单）、我的未完成待办（钉钉完成自动消单，支持右键回写完成）、以及群聊/私聊 `@我` 消息。
- **降噪与自动消单**：
  - `@我` 自动放行强待拍板指令（如「需你确认的操作」「请确认拍板」「待你确认」）并升为 `P0`，过滤数字员工纯回执与运行进度播报。
  - 定期核对对应群的后续消息：检测到本人已回复、同一审批号已执行/已合并，或同发送人已推进回执时自动消单并收起悬浮卡。
  - 支持白名单群、黑名单群、拍板关键词编辑；正盯着来源应用时默认静默仅更新角标。
- **原生轻量体验**：
  - 零外部 SPM 依赖，纯系统原生框架（`Foundation` / `SQLite3` / `Network` / `SwiftUI` / `AppKit`）。
  - 右上角不抢焦点的半透明悬浮拍板卡（支持首次单击直达）：`P0` 常驻停留并定期重提，`P1` 8 秒后收进菜单栏。
  - 支持勿扰模式（30m）、每日定时收口汇总（默认 `11:45` / `17:30`）、以及开机自启 LaunchAgent。

## 架构简图

```text
Antigravity Desktop / CLI (hooks.json) ──► scripts/agy-hook.mjs ──┐
DingTalk (dws CLI poller) ────────────────────────────────────────┼──► LocalHTTPServer (127.0.0.1:47890)
Other AI Tools / Scripts ──────────────► decision-inbox CLI ──────┘            │
                                                                               ▼
                                                                   InboxStore (SQLite WAL)
                                                                               │
                                                                               ▼
                                                     SwiftUI + AppKit Menu Bar & Floating HUD
```

## 快速构建与安装

前置要求：macOS 13+、Command Line Tools（Swift 5.9+）、Node.js（用于 AGY Hook 与 CLI）。如需同步钉钉，请先安装并登录 `dws` CLI。

```bash
git clone https://github.com/taobinxian/decision-inbox.git
cd decision-inbox
bash scripts/build-app.sh
bash scripts/install.sh
```

安装脚本会自动完成：
1. 将 `DecisionInbox.app` 安装到 `/Applications/DecisionInbox.app` 并本地 ad-hoc 签名；
2. 将 `scripts/decision-inbox` 软链到 `~/.local/bin/decision-inbox`；
3. 备份并幂等合并 `decision-inbox` 节点到 `~/.gemini/config/hooks.json`（保留原有其他 Hook）；
4. 注册并启动开机自启 LaunchAgent（`com.taobinxian.decision-inbox`）。

## 日常快捷键

| 快捷键 | 动作 |
| :--- | :--- |
| `⌥⇧D` | 全局呼出 / 收起主面板 |
| `↑` / `↓` | 上下切换事项 |
| `Enter` | 去处理（切回目标应用并复制关键词或路径） |
| `Space` | 标记已拍板 |
| `S` | 延后 15 分钟 |
| `⌘N` | 手动新增事项 |
| `⌘,` | 打开偏好设置 |

## 扩展接口（CLI / HTTP）

后续接入 Codex、Claude Code、飞书或定时任务，只需调用本地 CLI 或 HTTP API（`127.0.0.1:47890`）：

```bash
# 检查服务健康状态
decision-inbox health

# 推送一条待拍板事项
decision-inbox push \
  --title "确认发布 v2.3" \
  --summary "回归检查已通过，是否合入 main？" \
  --priority p0 \
  --key "release:v2.3"

# 自动消单
decision-inbox resolve --key "release:v2.3"

# 立即触发一次钉钉同步
decision-inbox sync
```

HTTP 端点：
- `GET /v1/health`
- `GET /v1/items?status=pending&source=all&limit=100`
- `POST /v1/items`
- `POST /v1/items/resolve`
- `POST /v1/items/snooze`
- `POST /v1/sync/dingtalk`

## 验证

```bash
# 编译核心库
swift build --target DecisionInboxCore

# 验证 AGY Hook 输出契约与 CLI
node Tests/agy-hook.test.mjs

# 离线渲染 4 张 2x Retina 界面预览图
/Applications/DecisionInbox.app/Contents/MacOS/DecisionInboxApp --screenshot-preview /tmp/di-preview
```

## License

MIT
