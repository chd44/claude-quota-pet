import Foundation
import QuotaPetCore

/// Codex 重置卡：固定消息、答复解析、找 CLI。全用合成数据，不运行 codex
func checkCodexResetProtocol() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func parse(_ s: String) -> CodexResetProtocol.Reply? { CodexResetProtocol.parse(Data(s.utf8), now: now) }
    func credits(_ body: String) -> CodexResetProtocol.Reply? {
        parse(#"{"id":2,"result":{"accountId":"x","rateLimits":{},"rateLimitResetCredits":\#(body)}}"#)
    }
    func read(_ n: Int, _ e: [Date?]?) -> CodexResetProtocol.Reply {
        .finished(.credits(.init(availableCount: n, expirations: e, checkedAt: now)))
    }
    func card(_ expires: String, _ status: String = "available") -> String {
        #"{"id":"a","grantedAt":1,"resetType":"codexRateLimits","status":"\#(status)","expiresAt":\#(expires)}"#
    }
    let t1 = Date(timeIntervalSince1970: 1_800_100_000), t2 = Date(timeIntervalSince1970: 1_800_200_000)

    check(parse(#"{"id":1,"result":{"userAgent":"x"}}"#) == .ready, "握手成功")
    check(parse(#"{"id":1,"error":{"code":-1,"message":"x"}}"#) == .finished(.failed), "握手失败")
    check(credits(#"{"availableCount":3,"credits":[\#(card("null")),\#(card("1800200000")),\#(card("1800100000"))]}"#)
          == read(3, [t1, t2, nil]), "按到期先后排，不过期的在最后")
    check(credits(#"{"availableCount":2,"credits":null}"#) == read(2, nil), "只知道张数")
    check(credits(#"{"availableCount":0,"credits":[]}"#) == read(0, []), "0 张是有效读数")
    check(credits(#"{"availableCount":5,"credits":[\#(card("1800100000"))]}"#) == read(5, [t1]), "明细被截断")
    check(credits(#"{"availableCount":1,"credits":[\#(card("1800100000", "redeemed")),\#(card("1800200000"))]}"#) == read(1, [t2]), "只取 available")
    check(credits(#"{"availableCount":2,"credits":[{"status":"available"},\#(card("1800100000"))]}"#) == read(2, [t1]), "没写到期时间的不当成不过期")
    check(credits("null") == .finished(.notApplicable), "字段为 null：不适用")
    check(parse(#"{"id":2,"result":{"rateLimits":{}}}"#) == .finished(.notApplicable), "没有字段：不适用")
    for bad in [#"{"availableCount":-1}"#, #"{"availableCount":"2"}"#, #"{"availableCount":true}"#, #"{"credits":[]}"#,
                #"{"availableCount":1,"credits":[\#(card(#""soon""#))]}"#,
                #"{"availableCount":1,"credits":[\#(card("1800100000")),\#(card("1800200000"))]}"#] {
        check(credits(bad) == .finished(.failed), "读不懂或自相矛盾就算没读到：\(bad)")
    }
    check(parse(#"{"id":2,"error":{"code":-32600,"message":"codex account authentication required to read rate limits"}}"#) == .finished(.notApplicable), "未登录：不适用")
    check(parse(#"{"id":2,"error":{"code":-32601,"message":"Method not found"}}"#) == .finished(.notApplicable), "旧 CLI 没有这个接口：不适用")
    check(parse(#"{"id":2,"error":{"code":-32603,"message":"boom"}}"#) == .finished(.failed), "其他错误：没读到")
    for other in ["not json", "", #"{"method":"remoteControl/status/changed","params":{}}"#, #"{"id":2,"method":"item/x","params":{}}"#, #"{"id":9,"result":{}}"#] {
        check(parse(other) == nil, "无关的行忽略：\(other)")
    }

    let mixed = CodexResetCredits(availableCount: 5, expirations: [now, t1, nil], checkedAt: now)
    check(mixed.remaining(at: now) == .init(availableCount: 4, expirations: [t1, nil], checkedAt: now), "刚好到期就去掉，张数同步减少")

    check(CodexResetProtocol.arguments == ["app-server", "--disable", "plugins"], "启动参数固定")
    check(CodexResetProtocol.readLimits == Data((#"{"id":2,"method":"account/rateLimits/read"}"# + "\n").utf8), "读取请求固定")
    check(CodexResetProtocol.initialized == Data((#"{"method":"initialized"}"# + "\n").utf8), "initialized 固定")
    check(CodexResetProtocol.initialize(version: "0.5.0") == Data((#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"quotapet","title":"QuotaPet","version":"0.5.0"}}}"# + "\n").utf8), "初始化请求固定")
    check(CodexResetProtocol.initialize(version: "1\"x") == CodexResetProtocol.initialize(version: "0"), "版本号不合规就写 0")

    let env = CodexCLILocator.environment(inherited: ["HOME": "/h", "PATH": "/usr/bin", "CODEX_HOME": "/c", "OPENAI_API_KEY": "k"],
                                          binary: URL(fileURLWithPath: "/opt/homebrew/bin/codex"))
    check(env == ["HOME": "/h", "PATH": "/opt/homebrew/bin:/usr/bin", "CODEX_HOME": "/c"], "只传白名单变量，CLI 目录放 PATH 最前")
    check(CodexCLILocator.candidates(home: URL(fileURLWithPath: "/h")).map(\.path) == [
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/h/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/h/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"], "查找顺序")
}

/// 独立审阅发现的几种情况
func checkCodexResetReviewFindings() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func t(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }
    func parse(_ json: String) -> CodexResetProtocol.Reply? { CodexResetProtocol.parse(Data(json.utf8), now: now) }

    // 官方 CLI 0.177 对不认识的方法实际返回 -32600 + unknown variant，不是 -32601
    check(parse(#"{"id":2,"error":{"code":-32600,"message":"Invalid request: unknown variant `account/rateLimits/read`, expected one of `initialize`"}}"#) == .finished(.notApplicable),
          "旧 CLI 不认识这个方法：不适用")
    check(parse(#"{"id":2,"error":{"code":-32600,"message":"Invalid request: missing field `x`"}}"#) == .finished(.failed), "其他无效请求：没读到")
    check(parse(#"{"id":2,"result":{"rateLimitResetCredits":{"availableCount":1,"credits":[{"status":"available","expiresAt":null},{"status":"available"}]}}}"#) == .finished(.failed),
          "缺到期时间的卡也算进明细张数：比总数多就是自相矛盾")

    // 查询途中、或刚失败不到 30 秒时网络恢复：满 30 秒就重试，不等 5 分钟
    func failing() -> CodexResetPolicy {
        var policy = CodexResetPolicy()
        policy.enabled = true
        _ = policy.begin(now: now)
        return policy
    }
    var p = failing()
    check(!p.beginOnReconnect(now: t(3)), "正在查：不另开一个")
    p.finish(failed: true, now: t(5))
    check(p.nextDue(now: t(5)) == t(30) && !p.begin(now: t(29)) && p.begin(now: t(30)), "查询途中网络恢复：满 30 秒重试")
    p.finish(failed: true, now: t(40))
    check(p.nextDue(now: t(40)) == t(940), "提前重试只有一次，之后照常退避")
    p = failing()
    p.finish(failed: true, now: t(5))
    check(!p.beginOnReconnect(now: t(10)) && p.nextDue(now: t(10)) == t(30), "刚失败就恢复：满 30 秒重试")
    p = failing()
    _ = p.beginOnReconnect(now: t(3))
    p.finish(failed: false, now: t(5))
    check(p.nextDue(now: t(5)) == t(3600), "查成功了：照常每小时")
}

/// Codex 重置卡：什么时候查、显示什么、文字怎么写。时间全由这里给
func checkCodexResetState() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func t(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }
    func fresh() -> CodexResetPolicy {
        var policy = CodexResetPolicy()
        policy.enabled = true
        return policy
    }

    // 排期
    var off = CodexResetPolicy()
    check(!off.begin(now: now) && off.nextDue(now: now) == nil, "没打开：不查")
    var p = fresh()
    check(p.nextDue(now: now) == now, "刚打开：现在就该查")
    check(p.begin(now: now) && !p.begin(now: now) && !p.beginManual(now: t(60)) && !p.beginOnReconnect(now: t(60)), "同一时间只有一个查询")
    check(p.nextDue(now: now) == nil, "正在查：没有下次")
    p.finish(failed: false, now: t(1))
    check(p.nextDue(now: t(1)) == t(3600) && !p.begin(now: t(3599)), "每小时一次，从开始查的时间算")
    check(p.begin(now: t(3600)), "满一小时再查")

    p = fresh()
    var clock = now
    for gap: TimeInterval in [300, 900, 1800, 3600, 3600] {
        check(p.begin(now: clock), "到时间就查")
        p.finish(failed: true, now: clock.addingTimeInterval(20))
        clock = clock.addingTimeInterval(20 + gap)
        check(p.nextDue(now: clock.addingTimeInterval(-gap)) == clock, "失败后隔 \(Int(gap)) 秒重试")
        check(!p.begin(now: clock.addingTimeInterval(-1)), "没到重试时间不查")
    }
    check(p.begin(now: clock), "重试")
    p.finish(failed: false, now: clock)
    check(p.begin(now: clock.addingTimeInterval(3600)), "成功后回到每小时")
    p.finish(failed: true, now: clock.addingTimeInterval(3600))
    check(p.nextDue(now: clock.addingTimeInterval(3600)) == clock.addingTimeInterval(3900), "成功过一次，重试间隔从头来")

    p = fresh()
    _ = p.begin(now: now); p.finish(failed: false, now: t(1))
    check(!p.beginManual(now: t(29)) && p.beginManual(now: t(30)), "手动刷新隔 30 秒")
    p = fresh()
    _ = p.begin(now: now); p.cancel()
    check(p.begin(now: t(1)), "作废的查询不占用间隔")
    p = fresh(); p.sleeping = true
    check(!p.begin(now: now) && !p.beginManual(now: now) && !p.beginOnReconnect(now: now) && p.nextDue(now: now) == nil, "睡着不查")
    p = fresh(); p.online = false
    check(!p.begin(now: now) && !p.beginManual(now: now) && !p.beginOnReconnect(now: now) && p.nextDue(now: now) == nil, "没网不查")
    p = fresh()
    _ = p.begin(now: now); p.finish(failed: true, now: t(1))
    check(p.beginOnReconnect(now: t(60)), "失败过，网络恢复就查")
    p.finish(failed: false, now: t(61))
    check(!p.beginOnReconnect(now: t(120)) && p.beginOnReconnect(now: t(3660)), "没失败过，网络恢复时到时间才查")
    p = fresh()
    _ = p.begin(now: now); p.finish(failed: false, now: t(1))
    check(p.begin(now: t(-86400)), "系统时间拨回去：照样能查")
    p = fresh()
    _ = p.begin(now: now); p.finish(failed: true, now: t(1))
    check(p.beginManual(now: t(-86400)), "系统时间拨回去：手动也能查")

    // 状态
    func credits(_ count: Int, _ expirations: [Date?]?) -> CodexResetCredits { .init(availableCount: count, expirations: expirations, checkedAt: now) }
    let c = credits(2, [t(86400), nil])
    var s = CodexResetState()
    check(s.display(now: now) == .hidden, "还没查完：不显示")
    s.apply(.failed)
    check(s.display(now: now) == .unknown, "没读到，不当成 0 张")
    s.apply(.credits(c))
    check(s.display(now: now) == .cards(c), "读到了")
    s.apply(.failed)
    check(s.display(now: t(7199)) == .cards(c), "有效期内失败：留着上次的")
    check(s.display(now: t(7200)) == .unknown, "满 2 小时：没读到")
    s.apply(.notApplicable)
    check(s.display(now: now) == .hidden && s.reading == nil, "不适用：立刻替换旧读数")
    s.apply(.credits(credits(0, [])))
    check(s.display(now: now) == .hidden, "0 张：不显示")
    s.apply(.credits(credits(1, [t(60)])))
    check(s.display(now: t(59)) == .cards(credits(1, [t(60)])) && s.display(now: t(60)) == .hidden, "唯一一张在有效期内到期：不显示")
    check(CodexResetState(cached: c, now: t(7199)).reading == c, "有效缓存先用着")
    check(CodexResetState(cached: c, now: t(7200)).reading == nil, "过期缓存不要")
    check(CodexResetState(cached: c, now: t(-60)).reading == nil, "来自未来的缓存不要")
    check(CodexResetState(cached: c, now: t(7200)).display(now: t(7200)) == .hidden, "没有可用缓存、还没查完：不显示")

    // 文字：固定上海时区，和机器时区无关
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
    let today = at(13, 10), d20 = at(20, 18), d25 = at(25, 9), tomorrow = at(14, 18)
    func text(_ count: Int, _ expirations: [Date?]?, _ language: Language = .zhHans) -> CodexResetSummary {
        L10n.language = language
        defer { L10n.language = .zhHans }
        return CodexResetSummary(credits(count, expirations), now: today, calendar: calendar)
    }
    func expect(_ count: Int, _ expirations: [Date?]?, _ zh: (String, String), _ en: (String, String), urgent: Bool = false, line: Int = #line) {
        let a = text(count, expirations), b = text(count, expirations, .en)
        check(a.title == zh.0 && a.detail == zh.1 && a.urgent == urgent, "中文：\(a.title) / \(a.detail)", line: line)
        check(b.title == en.0 && b.detail == en.1 && b.urgent == urgent, "英文：\(b.title) / \(b.detail)", line: line)
    }
    expect(2, [d20, d25], ("重置卡 2 张", "最早 12月20日 18:00 到期"), ("2 resets", "Next expires Dec 20 18:00"))
    check(text(2, [d20, d25]).rows == ["12月20日 18:00 · 还剩 7 天 8 小时", "12月25日 09:00 · 还剩 11 天 23 小时"] && text(2, [d20, d25]).more == nil, "逐张列出")
    check(text(2, [d20, d25], .en).rows.first == "Dec 20 18:00 · 7 days 8 hr left", "英文逐张列出")
    expect(1, [d20], ("重置卡 1 张", "12月20日 18:00 到期"), ("1 reset", "Expires Dec 20 18:00"))
    expect(5, [d20, d25], ("重置卡 5 张", "已知最早 12月20日 18:00 到期"), ("5 resets", "Earliest known: Dec 20 18:00"))
    check(text(5, [d20, d25]).more == "另有 3 张，见官方页" && text(5, [d20, d25], .en).more == "3 more on the official page", "截断时写明还有几张")
    for unknown: [Date?]? in [nil, []] {
        expect(2, unknown, ("重置卡 2 张", "到期时间见官方页"), ("2 resets", "See official page for expiry"))
        check(text(2, unknown).rows.isEmpty && text(2, unknown).more == nil, "没有明细：不能展开")
    }
    expect(2, [nil, nil], ("重置卡 2 张", "不过期"), ("2 resets", "No expiry"))
    check(text(2, [nil, nil]).rows == ["不过期", "不过期"], "不过期的也逐张列")
    expect(2, [d20, nil], ("重置卡 2 张", "最早 12月20日 18:00 到期"), ("2 resets", "Next expires Dec 20 18:00"))
    check(text(2, [d20, nil]).rows.last == "不过期", "不过期的排最后")
    expect(3, [nil], ("重置卡 3 张", "到期时间见官方页"), ("3 resets", "See official page for expiry"))
    check(text(3, [nil]).rows.count == 1 && text(3, [nil]).more == "另有 2 张，见官方页", "只知道一张不过期：可以展开")
    expect(2, [tomorrow, d20], ("重置卡 2 张", "1 张明天 18:00 到期"), ("2 resets", "1 expires tomorrow 18:00"), urgent: true)
    expect(3, [tomorrow, tomorrow, d20], ("重置卡 3 张", "2 张 48 小时内到期"), ("3 resets", "2 expire within 48 hours"), urgent: true)
    check(text(2, [at(13, 18), d20]).detail == "1 张 18:00 到期", "当天到期：数字前留空格")
    check(text(1, [today.addingTimeInterval(48 * 3600)]).urgent && !text(1, [today.addingTimeInterval(48 * 3600 + 1)]).urgent, "48 小时整算快到期，多 1 秒不算")
}
