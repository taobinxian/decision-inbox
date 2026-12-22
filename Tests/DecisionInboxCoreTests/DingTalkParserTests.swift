import XCTest
import DecisionInboxCore

final class DingTalkParserTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1700000000)
    func testOAWithNoticeAndFailures() throws {
        let data = Data("""
        dws notice
        {"_notice":"ignore"}
        {"ok":true,"outcome":"success","data":{"complete":true,"count":2,"instances":[
          {"process_instance_id":"a","subject":"预算审批","createUserName":"张","createdAt":123},
          {"processInstanceId":"b","templateName":"出差","originatorName":"林"}]}}
        """.utf8)
        let oa = try DingTalkParser.parseOAPending(data: data)
        XCTAssertEqual(oa.map(\.dedupeKey), ["dingtalk:oa:a","dingtalk:oa:b"])
        XCTAssertEqual(oa.first?.jump.clipboardHint, "预算审批")
        XCTAssertEqual(oa.last?.priority, .p0)
        XCTAssertThrowsError(try DingTalkParser.parseOAPending(data: Data(#"{"ok":false,"error":{"message":"offline"}}"#.utf8)))
        XCTAssertThrowsError(try DingTalkParser.parseOAPending(data: Data(#"{"ok":true,"data":{"complete":false,"instances":[]}}"#.utf8)))
    }

    func testTodoDeadlinePriorityAndCompletion() throws {
        let data = Data("""
        {"ok":true,"outcome":"success","data":{"count":5,"todos":[
        {"dueTime":null,"finalStatusStage":0,"priority":30,"subject":"月度预算确认单","taskId":"task_demo_001"},
        {"dueTime":1700086400000,"priority":10,"subject":"到期","taskId":"2"},
        {"dueTime":1690086400000,"priority":20,"subject":"逾期","taskId":"3"},
        {"dueTime":1700086400001,"priority":40,"subject":"紧急","taskId":"4"},
        {"finalStatusStage":2,"taskId":"5"}]}}
        """.utf8)
        let items = try DingTalkParser.parseTodos(data: data, now: now)
        XCTAssertEqual(items.map(\.priority), [.p1,.p0,.p0,.p0])
        XCTAssertEqual(items[0].contextMeta, ["taskId":"task_demo_001","priority":"30"])
        XCTAssertEqual(items[1].contextMeta["dueTime"], "1700086400000")
        XCTAssertThrowsError(try DingTalkParser.parseTodos(data: Data(#"{"ok":true,"data":{}}"#.utf8)))
        XCTAssertThrowsError(try DingTalkParser.parseTodos(data: Data(#"{"ok":true,"data":{"todos":[{}]}}"#.utf8)))
    }

    func testMentionFiltersAndMessageFallback() throws {
        let data = Data("""
        {"items":[],"messages":[
        {"conversation":{"name":"核心研发群","openConversationId":"cid"},"conversationId":"id","messageId":"a",
        "messageType":"richText","sender":"Alex","text":"**确认**上线？","time":"2026-12-21 20:44:31"},
        {"conversation":{"name":" QA "},"messageId":"b","text":"确认"},
        {"conversation":{"name":"dev"},"messageId":"c","text":"确认"},
        {"conversation":{"name":"核心研发群"},"messageId":"d","text":"周报"},
        {"conversation":{"name":"核心研发群"},"messageId":"e","text":"【AI助手回复，非本人】确认？"}]}
        """.utf8)
        var settings = AppSettings()
        settings.dingtalkWhitelistGroups = ["核心研发群", "QA"]
        settings.dingtalkBlacklistGroups = [" qa"]
        let items = try DingTalkParser.parseAtMe(data: data, settings: settings)
        XCTAssertEqual(items.map(\.dedupeKey), ["dingtalk:atme:a"])
        XCTAssertEqual(items[0].title, "核心研发群 · Alex")
        XCTAssertEqual(items[0].summary, "确认上线？")
        settings.dingtalkKeywordFilterEnabled = false
        XCTAssertEqual(try DingTalkParser.parseAtMe(data: data, settings: settings).count, 2)
    }

    func testAtMeDropsReceiptsEvenWithoutKeywordFiltering() throws {
        let receipts = ["● 已新开会话并行处理", "● 已收到，沿原会话", "⚡ 已实时补充", "已收到并锁定",
                        "运行中 · 已耗时 15 秒", "已执行 #A15", "MR #2 已合并"]
        let rows = receipts.enumerated().map { ["messageId": String($0.offset), "text": "@阿远 " + $0.element] }
        let data = try JSONSerialization.data(withJSONObject: ["items": rows])
        var settings = AppSettings()
        settings.dingtalkKeywordFilterEnabled = false
        XCTAssertTrue(try DingTalkParser.parseAtMe(data: data, settings: settings).isEmpty)
    }

    func testStrongPromptsOverrideReceiptsAndKeywords() throws {
        var settings = AppSettings()
        settings.dingtalkDecisionKeywords = ["阻塞"]
        let data = Data("""
        {"items":[
          {"messageId":"1","text":"@阿远 **群友发起了一项需你确认的操作 #A26**，直接回复「确认」或「确认 #A26」执行"},
          {"messageId":"2","text":"MR #2 已合并，请确认拍板：是否发布？"},
          {"messageId":"3","text":"@阿远 阻塞 \(String(repeating: "中", count: 170))"},
          {"messageId":"4","text":"周报"}]}
        """.utf8)
        let items = try DingTalkParser.parseAtMe(data: data, settings: settings)
        XCTAssertEqual(items.map(\.priority), [.p0, .p0, .p1])
        XCTAssertEqual(items.first?.summary, "@阿远 群友发起了一项需你确认的操作 #A26，直接回复「确认」或「确认 #A26」执行")
        XCTAssertEqual(items.last?.summary.count, 160)
    }

    func testSelfAliasesAndChatEnvelopes() throws {
        XCTAssertEqual(DingTalkParser.extractSelfAliases(from: "@阿远 收到 @其他人"), ["阿远"])
        XCTAssertEqual(DingTalkParser.extractSelfAliases(from: "@林远(阿远) @数字员工-研发助手 请确认"), ["林远", "阿远"])
        XCTAssertEqual(DingTalkParser.extractSelfAliases(from: "@阿远 @Lin 请确认"), ["阿远", "Lin"])
        XCTAssertEqual(DingTalkParser.extractSelfAliases(from: "正文 @阿远"), [])
        XCTAssertEqual(DingTalkParser.extractSelfAliases(from: "@abcdefghijklmnopqrstuvwxyz 收到"), [])
        XCTAssertEqual(DingTalkParser.parseMeName(data: Data(#"{"ok":true,"data":{"name":"林远","userId":"1"}}"#.utf8)), "林远")
        XCTAssertNil(DingTalkParser.parseMeName(data: Data(#"{"ok":false}"#.utf8)))
        let row = #"{"messageId":"m","createTime":"2026-12-22 12:44:28","sender":"数字员工-研发助手","senderId":"a","text":"已执行 #A26"}"#
        for json in [#"{"messages":[\#(row)]}"#, #"{"data":{"messages":[\#(row)]}}"#, #"{"items":[\#(row)]}"#] {
            let messages = try DingTalkParser.parseChatMessages(data: Data("dws notice\n\(json)".utf8))
            XCTAssertEqual(messages, [ChatMessageLite(messageId: "m", createTime: "2026-12-22 12:44:28",
                                                      sender: "数字员工-研发助手", senderId: "a", text: "已执行 #A26")])
        }
    }

    func testAtMeRequiresLaterEvidenceExceptForOldReceipts() {
        let bot = "数字员工-研发助手"
        let meta = ["time": "2026-12-22 12:44:28", "sender": bot, "messageId": "original"]
        let item = DecisionItem(dedupeKey: "ask", source: .dingtalkAtMe, priority: .p0, title: "审批",
                                summary: "@阿远 请拍板 #A26", contextMeta: meta)
        func resolves(_ sender: String, _ text: String, id: String = "next", senderId: String = "",
                      time: String = "2026-12-22 12:44:29") -> Bool {
            let message = ChatMessageLite(messageId: id, createTime: time, sender: sender, senderId: senderId, text: text)
            return DingTalkParser.findAutoResolvedAtMeIDs(items: [item], messages: [message],
                selfNames: ["阿远", "Lin"], selfSenderIds: ["me"]) == [item.id]
        }
        XCTAssertTrue(resolves("阿远", "确认"))
        XCTAssertTrue(resolves(" 林远(阿远) ", "同意"))
        XCTAssertTrue(resolves("lin", "好"))
        XCTAssertTrue(resolves("另一昵称", "确认", senderId: "me"))
        XCTAssertTrue(resolves("审批助手", "#a26 已执行完成"))
        XCTAssertFalse(resolves("审批助手", "#A260 已执行完成"))
        XCTAssertFalse(resolves("审批助手", "#A26 等待中"))
        XCTAssertTrue(resolves(bot, "● 已收到，沿原会话"))
        XCTAssertFalse(resolves(bot, "● 已收到，请拍板 #A27"))
        XCTAssertFalse(resolves("阿远", "确认", id: "original"))
        XCTAssertFalse(resolves("阿远", "确认", time: "2026-12-22 12:44:28"))
        XCTAssertFalse(resolves("阿远", "确认", time: "2027"))
        let old = DecisionItem(dedupeKey: "old", source: .dingtalkAtMe, priority: .p1, title: "旧回执", summary: "已执行 #A15")
        let todo = DecisionItem(dedupeKey: "todo", source: .dingtalkTodo, priority: .p1, title: "待办", summary: "已执行 #A15")
        XCTAssertEqual(DingTalkParser.findAutoResolvedAtMeIDs(items: [old, old, item, todo], messages: [], selfNames: []), [old.id])
    }

    func testTruncationCannotTurnStrongPromptIntoOldReceipt() throws {
        let text = "@阿远 MR #2 已合并，" + String(repeating: "发布说明", count: 45) + "请拍板"
        let data = try JSONSerialization.data(withJSONObject: ["items": [["messageId": "long", "text": text]]])
        let payloads = try DingTalkParser.parseAtMe(data: data, settings: AppSettings())
        XCTAssertEqual(payloads.map(\.priority), [.p0])
        let db = try InboxStore(path: ":memory:")
        let items = try payloads.map { try db.upsertItem($0).item }
        XCTAssertEqual(items.first?.summary.count, 160)
        XCTAssertEqual(DingTalkParser.findAutoResolvedAtMeIDs(items: items, messages: [], selfNames: []), [])
    }

    actor MentionRunner: CommandRunning {
        var calls = [[String]]()

        func run(executable: String, arguments: [String], timeout: TimeInterval) async throws -> Data {
            calls.append(arguments)
            switch arguments {
            case ["chat", "+at-me", "--days", "2", "--limit", "30", "--format", "json"]:
                return Data("""
                {"items":[
                  {"messageId":"blocked","conversationId":"failed","time":"2026-12-22 12:44:28","text":"发布阻塞，请看下"},
                  {"messageId":"ask","conversationId":"ok","time":"2026-12-22 12:40:00","text":"请拍板：发布吗？"},
                  {"messageId":"receipt","text":"● 已收到，沿原会话确认发布"}]}
                """.utf8)
            case ["contact", "+me", "--format", "json"]:
                return Data(#"{"ok":true,"data":{"name":"林远","userId":"1"}}"#.utf8)
            case ["chat", "+chat-messages", "--group", "ok", "--limit", "20", "--format", "json"]:
                return Data(#"{"messages":[{"messageId":"reply","createTime":"2026-12-22 12:44:29","sender":"林远","text":"确认"}]}"#.utf8)
            default: throw CocoaError(.fileReadUnknown)
            }
        }
    }

    @MainActor
    func testSyncAtMeIsolatesFailedGroupAndRemovesResolvedCards() async throws {
        let db = try InboxStore(path: ":memory:")
        let old = try db.upsertItem(.init(dedupeKey: "old", source: .dingtalkAtMe, priority: .p1,
                                          title: "旧回执", summary: "● 已新开会话并行处理")).item
        try db.snoozeItem(id: old.id, until: .distantFuture)
        try db.upsertItem(.init(dedupeKey: "unseen", source: .dingtalkAtMe, priority: .p1, title: "窗口外阻塞"))
        var settings = AppSettings()
        settings.dingtalkOAEnabled = false
        settings.dingtalkTodoEnabled = false
        let runner = MentionRunner()
        let poller = DingTalkPoller(store: db, settings: settings, runner: runner)
        var added = [DecisionItem]()
        var resolved = [DecisionItem]()
        poller.onItemsChanged = { added += $0; resolved += $1 }
        await withCheckedContinuation { continuation in poller.syncNow { continuation.resume() } }
        let calls = await runner.calls
        XCTAssertEqual(calls.map { $0[1] }, ["+at-me", "+me", "+chat-messages", "+chat-messages"])
        XCTAssertEqual(calls.suffix(2).map { $0[3] }, ["failed", "ok"])
        XCTAssertTrue(poller.status.atMe.ok)
        XCTAssertEqual(poller.status.atMe.lastAutoResolvedCount, 2)
        XCTAssertEqual(added.map(\.dedupeKey), ["dingtalk:atme:blocked"])
        XCTAssertEqual(resolved.map(\.resolvedBy), ["auto_status_filter", "auto_replied"])
        XCTAssertEqual(try db.item(id: old.id)?.resolvedBy, "auto_status_filter")
        XCTAssertEqual(try db.item(dedupeKey: "dingtalk:atme:ask")?.resolvedBy, "auto_replied")
        XCTAssertEqual(try db.item(dedupeKey: "dingtalk:atme:blocked")?.status, .pending)
        XCTAssertEqual(try db.item(dedupeKey: "unseen")?.status, .pending)
        XCTAssertNil(try db.item(dedupeKey: "dingtalk:atme:receipt"))
        await withCheckedContinuation { continuation in poller.syncNow { continuation.resume() } }
        let secondCalls = await runner.calls
        XCTAssertEqual(secondCalls.filter { $0[1] == "+me" }.count, 1)
        XCTAssertEqual(poller.status.atMe.lastAutoResolvedCount, 0)
    }

    struct Mock: CommandRunning {
        var partial = false

        func run(executable: String, arguments: [String], timeout: TimeInterval) async throws -> Data {
            if partial && arguments[0] == "oa" {
                return Data(#"{"ok":true,"data":{"count":12,"instances":[{"id":"new"}]}}"#.utf8)
            }
            if partial && arguments[0] == "todo" {
                return Data(#"{"ok":true,"data":{"hasMore":true,"todos":[{"taskId":"new"}]}}"#.utf8)
            }
            switch arguments[0] {
            case "oa": return Data(#"{"ok":true,"data":{"complete":true,"count":0,"instances":[]}}"#.utf8)
            case "todo": return Data(#"{"ok":false,"error":{"message":"offline"}}"#.utf8)
            default: return Data(#"{"items":[]}"#.utf8)
            }
        }
    }

    func testCompletenessUsesRawRowsBeforeCompletedTasksAreFiltered() throws {
        for flag in [#""complete":false"#, #""hasMore":true"#, #""truncated":true"#, #""count":10"#] {
            let data = Data(#"{"ok":true,"data":{\#(flag),"todos":[{"taskId":"a"}]}}"#.utf8)
            let page = try DingTalkParser.parseTodosSnapshot(data: data)
            XCTAssertFalse(page.isComplete)
            XCTAssertEqual(page.items.map(\.dedupeKey), ["dingtalk:todo:a"])
        }
        let data = Data(#"{"ok":true,"data":{"count":1,"todos":[{"taskId":"a","finalStatusStage":2}]}}"#.utf8)
        let page = try DingTalkParser.parseTodosSnapshot(data: data)
        XCTAssertTrue(page.isComplete && page.items.isEmpty)
    }

    @MainActor
    func testPartialPagesImportNewItemsWithoutResolvingUnseenItems() async throws {
        let db = try InboxStore(path: ":memory:")
        for source in [ItemSource.dingtalkTodo, .dingtalkOA] {
            let item = try db.upsertItem(.init(dedupeKey: source.rawValue, source: source, priority: .p1, title: "old")).item
            if source == .dingtalkTodo { try db.snoozeItem(id: item.id, until: .distantFuture) }
        }
        let poller = DingTalkPoller(store: db, runner: Mock(partial: true))
        await withCheckedContinuation { continuation in
            poller.syncNow { continuation.resume() }
        }
        for status in [poller.status.oa, poller.status.todo] {
            XCTAssertTrue(status.ok)
            XCTAssertEqual(status.lastAddedCount, 1)
            XCTAssertEqual(status.lastAutoResolvedCount, 0)
        }
        XCTAssertEqual(try db.item(dedupeKey: "dingtalk_oa")?.status, .pending)
        XCTAssertEqual(try db.item(dedupeKey: "dingtalk_todo")?.status, .snoozed)
        XCTAssertEqual(try db.item(dedupeKey: "dingtalk:oa:new")?.status, .pending)
        XCTAssertEqual(try db.item(dedupeKey: "dingtalk:todo:new")?.status, .pending)
    }

    @MainActor
    func testFailedSourceNeverResolvesAndSuccessfulSiblingStillSyncs() async throws {
        let db = try InboxStore(path: ":memory:")
        for source in [ItemSource.dingtalkTodo, .dingtalkOA, .dingtalkAtMe] {
            try db.upsertItem(.init(dedupeKey: source.rawValue, source: source, priority: .p1, title: "existing"))
        }
        let poller = DingTalkPoller(store: db, runner: Mock())
        var resolved = [DecisionItem]()
        poller.onItemsChanged = { _, items in resolved += items }
        await withCheckedContinuation { continuation in
            poller.syncNow { continuation.resume() }
        }
        XCTAssertEqual(resolved.map(\.source), [.dingtalkOA])
        XCTAssertTrue(poller.status.oa.ok && poller.status.atMe.ok)
        XCTAssertEqual(poller.status.todo.errorMessage, "offline")
        XCTAssertEqual(try db.counts().pending, 2)
        XCTAssertEqual(try db.item(dedupeKey: "dingtalk_todo")?.status, .pending)
    }

    func testRunnerDrainsLargeOutputAndTimesOut() async throws {
        let runner = SystemCommandRunner()
        let data = try await runner.run(executable: "/bin/sh", arguments: ["-c",
            "printf '%s' \"$http_proxy$https_proxy$all_proxy$HTTP_PROXY$HTTPS_PROXY$ALL_PROXY\"; /usr/bin/head -c 150000 /dev/zero"])
        XCTAssertEqual(data.count, 150000)
        var timedOut = false
        do { _ = try await runner.run(executable: "/bin/sleep", arguments: ["2"], timeout: 0.1) }
        catch { timedOut = true }
        XCTAssertTrue(timedOut)
    }
}
