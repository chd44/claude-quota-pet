import Foundation

/// Codex 的重置卡（官方叫 banked reset）：还有几张可用、各自什么时候到期。
/// 只有数量和时间，不带账号、卡的编号和说明。
public struct CodexResetCredits: Equatable, Codable, Sendable {
    public let availableCount: Int
    /// nil：官方只给了张数。元素为 nil：这张不过期。按到期先后排，不过期的在最后；可能比 availableCount 短（官方会截断）
    public let expirations: [Date?]?
    public let checkedAt: Date

    public init(availableCount: Int, expirations: [Date?]?, checkedAt: Date) {
        self.availableCount = availableCount
        self.expirations = expirations?.sorted { ($0 ?? .distantFuture) < ($1 ?? .distantFuture) }
        self.checkedAt = checkedAt
    }

    /// 去掉 now 时已经到期的，张数同步减少：不用等下次查询
    public func remaining(at now: Date) -> CodexResetCredits {
        guard let expirations else { return self }
        let kept = expirations.filter { $0.map { $0 > now } ?? true }
        return CodexResetCredits(availableCount: max(0, availableCount - (expirations.count - kept.count)),
                                 expirations: kept, checkedAt: checkedAt)
    }
}

/// 一次查询的结果
public enum CodexResetResult: Equatable, Sendable {
    case credits(CodexResetCredits)
    /// 明确没有这个功能：没装 CLI、没用过 Codex、没登录、CLI 或账号不提供重置卡
    case notApplicable
    /// 没读到：超时、断网、答复读不懂。不等于 0 张
    case failed
}

/// 和官方 `codex app-server` 的对话：只有这三条固定消息，只查看，没有使用重置卡的入口。
public enum CodexResetProtocol {
    /// 关掉插件：否则 CLI 启动时会去同步插件市场
    public static let arguments = ["app-server", "--disable", "plugins"]

    /// 字面量写死（JSONEncoder 会把方法名里的 / 写成 \/）
    public static func initialize(version: String) -> Data {
        let valid = !version.isEmpty && version.allSatisfy { $0 == "." || ("0"..."9").contains($0) }
        return line(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"quotapet","title":"QuotaPet","version":"\#(valid ? version : "0")"}}}"#)
    }
    public static let initialized = line(#"{"method":"initialized"}"#)
    public static let readLimits = line(#"{"id":2,"method":"account/rateLimits/read"}"#)

    private static func line(_ text: String) -> Data { Data((text + "\n").utf8) }

    public enum Reply: Equatable, Sendable {
        /// 握手完成，可以发后两条了
        case ready
        case finished(CodexResetResult)
    }

    /// CLI 输出的一行。nil：和这次查询无关（通知、CLI 反过来发的请求、不是 JSON），忽略
    public static func parse(_ line: Data, now: Date) -> Reply? {
        guard let json = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              json["method"] == nil, let id = integer(json["id"]) else { return nil }
        switch id {
        case 1: return json["result"] is [String: Any] ? .ready : .finished(.failed)
        case 2: return .finished(result(json, now: now))
        default: return nil
        }
    }

    private static func result(_ json: [String: Any], now: Date) -> CodexResetResult {
        if let error = json["error"] as? [String: Any] {
            let code = integer(error["code"]), message = error["message"] as? String ?? ""
            let signedOut = code == -32600 && message.contains("authentication required")
            // 旧 CLI 没有这个接口：官方 CLI 实际答 -32600 unknown variant，-32601 是 JSON-RPC 的标准写法
            let unsupported = code == -32601 || (code == -32600 && message.contains("unknown variant"))
            return signedOut || unsupported ? .notApplicable : .failed
        }
        guard let result = json["result"] as? [String: Any] else { return .failed }
        // 只看这一个字段；账号、额度、推广内容都不取
        guard let field = result["rateLimitResetCredits"], !(field is NSNull) else { return .notApplicable }
        guard let summary = field as? [String: Any],
              let count = integer(summary["availableCount"]), count >= 0 else { return .failed }
        guard let details = summary["credits"], !(details is NSNull) else {
            return .credits(CodexResetCredits(availableCount: count, expirations: nil, checkedAt: now))
        }
        guard let cards = details as? [[String: Any]] else { return .failed }
        let available = cards.filter { $0["status"] as? String == "available" }
        // 明细比张数还多：答复自相矛盾，不挑一个数字显示
        guard available.count <= count else { return .failed }
        var expirations: [Date?] = []
        for card in available {
            // 没写到期时间的不能当成「不过期」：不算进明细，按「另有几张」处理
            guard let expires = card["expiresAt"] else { continue }
            if expires is NSNull {
                expirations.append(nil)
            } else if let seconds = integer(expires) {
                expirations.append(Date(timeIntervalSince1970: TimeInterval(seconds)))
            } else {
                return .failed
            }
        }
        return .credits(CodexResetCredits(availableCount: count, expirations: expirations, checkedAt: now))
    }

    /// 整数。JSONSerialization 会把 true 也读成数字，要排除
    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }
}

/// 官方 Codex CLI 在哪、带哪些环境变量启动
public enum CodexCLILocator {
    /// 桌面端自带的在前：它是原生程序；npm 装的要靠 node。不加载 shell 配置，不搜当前项目目录
    public static func candidates(home: URL) -> [URL] {
        let bundled = "Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        return [URL(fileURLWithPath: "/" + bundled), home.appendingPathComponent(bundled),
                home.appendingPathComponent(".local/bin/codex"),
                URL(fileURLWithPath: "/opt/homebrew/bin/codex"), URL(fileURLWithPath: "/usr/local/bin/codex")]
    }

    /// 只给普通的系统环境变量。从访达启动时 PATH 里没有 node，把 CLI 所在的目录（不解析符号链接，node 在链接那一侧）放到最前
    public static func environment(inherited: [String: String], binary: URL) -> [String: String] {
        var environment: [String: String] = [:]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL", "CODEX_HOME"] { environment[key] = inherited[key] }
        environment["PATH"] = binary.deletingLastPathComponent().path + ":" + (inherited["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        return environment
    }
}
