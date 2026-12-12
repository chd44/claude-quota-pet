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
