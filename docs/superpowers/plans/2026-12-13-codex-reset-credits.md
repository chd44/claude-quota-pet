# Codex 重置卡 实现计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**目标：** Codex 面板显示还有几张重置卡、最早哪天到期，数据由官方 Codex CLI 只读查询得到。

**做法：** Core 里放解析、排期、状态和文字，全部用传入的时间，不碰进程。App 里放查询进程和监视器。面板每 30 秒按当前时间重算显示内容，所以到期和变色不需要额外的定时器。

**技术：** Swift 6 工具链（语言模式 5）、SwiftPM、SwiftUI、Foundation `Process` + `Pipe`、Network、XCTest。不加依赖。

**设计：** [2026-12-13-codex-reset-credits-design.md](../specs/2026-12-13-codex-reset-credits-design.md)。执行前先读，文字和数值以它为准。

## 全局约束

- 启动参数固定 `app-server --disable plugins`；只发 `initialize`、`initialized`、`account/rateLimits/read` 三条。
- 任何产品代码里都不得出现 `rateLimitResetCredit/consume`、`excludeResetCreditDetails`、`supportsLunaReserve`。
- 答复里只取 `availableCount`、`credits[].status`、`credits[].expiresAt`，其他内容不解析、不保存、不写日志。
- 数值：每小时一次；读数有效 2 小时；失败后 5、15、30 分钟重试；手动间隔 30 秒；唤醒等 6 秒；单次 20 秒、1 MB；48 小时内算快到期。
- 重置卡不得影响额度百分比、宠物、菜单栏、自动跟随和活动圆点。
- 测试只用合成数据和临时假程序，不运行真实 `codex`，不读真实 `~/.codex`。
- 界面文字一律 `tr(中文, English)`。
- Swift 命令在 `QuotaPet/` 下运行，下面的路径也都相对 `QuotaPet/`（除非写明仓库根）。
- 在新分支 `codex-reset-credits` 上做，每个任务本地提交一次。不推送、不安装、不发布、不改版本号。提交信息末尾加 `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`。不得用 `--no-verify`。

## 重点防范

设计没有逐条写、但最可能出问题的五种情况，测试已分到对应任务：

1. CLI 在 QuotaPet 写入前就退出：App 不能因 SIGPIPE 崩溃，这次算没读到（任务 3）。
2. 查询途中关掉开关：迟到的结果不能让那一行重新出现，也不能写回缓存（任务 4）。
3. 张数比明细还少，答复自相矛盾：算没读到，不挑一个数字显示（任务 1）。
4. 一条答复分几次才读完，或两条答复一次读到：照样解析正确（任务 3）。
5. 系统时间往回拨：不能因为「上次查询在未来」就不再查（任务 2）。

## 文件

| 文件 | 动作 | 负责 |
|---|---|---|
| `Sources/QuotaPetCore/Codex/CodexResetCredits.swift` | 新建 | 读数、固定消息、解析 |
| `Sources/QuotaPetCore/Codex/CodexResetState.swift` | 新建 | 排期、状态、显示文字 |
| `Sources/QuotaPet/CodexResetProbe.swift` | 新建 | 找 CLI、跑一次查询 |
| `Sources/QuotaPet/CodexResetMonitor.swift` | 新建 | 定时、睡眠、网络、缓存、开关 |
| `Sources/QuotaPet/Views/CodexResetRow.swift` | 新建 | 面板里那一行 |
| `Sources/QuotaPetChecks/CodexResetChecks.swift` | 新建 | Core 自检 |
| `Tests/QuotaPetRuntimeTests/CodexResetProbeTests.swift`、`CodexResetMonitorTests.swift` | 新建 | 运行测试 |
| `OfficialMenuController.swift`、`AppSettings.swift`、`Views/OfficialOverviewView.swift`、`Views/OfficialSettingsView.swift`、`Tools/OfficialPreviews.swift`、`QuotaPetChecks/main.swift` | 修改 | 接线 |

---

### 任务 1：读数和协议解析

**文件：** 新建 `Sources/QuotaPetCore/Codex/CodexResetCredits.swift`、`Sources/QuotaPetChecks/CodexResetChecks.swift`；修改 `Sources/QuotaPetChecks/main.swift`（在 `checkAppUpdate()` 后面调用 `checkCodexResetProtocol()`）。

**对外接口：**

```swift
public struct CodexResetCredits: Equatable, Codable, Sendable {
    public let availableCount: Int
    /// nil：只知道张数。元素为 nil：这张不过期。按到期先后排，不过期的在最后
    public let expirations: [Date?]?
    public let checkedAt: Date
    public init(availableCount: Int, expirations: [Date?]?, checkedAt: Date)
    /// 去掉 now 时已到期的（expiresAt <= now 算到期），张数同步减少，checkedAt 不变
    public func remaining(at now: Date) -> CodexResetCredits
}
public enum CodexResetResult: Equatable, Sendable { case credits(CodexResetCredits), notApplicable, failed }
public enum CodexResetProtocol {
    public static let arguments: [String]
    public static func initialize(version: String) -> Data
    public static let initialized: Data
    public static let readLimits: Data
    public enum Reply: Equatable, Sendable { case ready, finished(CodexResetResult) }
    /// nil：与这次查询无关的行，忽略
    public static func parse(_ line: Data, now: Date) -> Reply?
}
public enum CodexCLILocator {
    public static func candidates(home: URL) -> [URL]
    public static func environment(inherited: [String: String], binary: URL) -> [String: String]
}
```

- [ ] **步骤 1：建分支，先提交设计和计划**

```bash
git switch -c codex-reset-credits
git add ../docs/superpowers && git commit -m "Codex 重置卡：设计和实现计划"
```

- [ ] **步骤 2：写会失败的自检 `checkCodexResetProtocol()`**

```swift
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
```

- [ ] **步骤 3：运行，确认失败**

运行 `swift run QuotaPetChecks`，预期编译失败：找不到 `CodexResetProtocol`。

- [ ] **步骤 4：实现上面的接口**

  - 三条消息用字符串字面量写死。不用 `JSONEncoder`，它会把 `/` 写成 `\/`。`version` 只允许 `[0-9.]+`，否则写 `0`。
  - 带 `method` 的行一律忽略，哪怕 `id` 碰巧是 2：那是 CLI 发来的通知或请求。
  - `JSONSerialization` 会把 `true` 当成数字，`availableCount` 要排除布尔值。
  - 未登录按 `-32600` 且文字含 `authentication required` 判断。
  - PATH 用 CLI 路径本身所在的目录，不解析符号链接：npm 版的 `node` 在链接那一侧。没继承到 PATH 时用 `/usr/bin:/bin:/usr/sbin:/sbin`。

- [ ] **步骤 5：运行，确认通过**

运行 `swift run QuotaPetChecks`，预期没有 `✗`。

- [ ] **步骤 6：提交** `Codex 重置卡：读数和协议解析`

---

### 任务 2：排期、状态和显示文字

**文件：** 新建 `Sources/QuotaPetCore/Codex/CodexResetState.swift`；在 `CodexResetChecks.swift` 加 `checkCodexResetState()`，并从 `main.swift` 调用。

**使用：** 任务 1 的 `CodexResetCredits`、`CodexResetResult`。

**对外接口：**

```swift
public struct CodexResetPolicy: Sendable {
    public static let interval: TimeInterval = 3600
    public static let retries: [TimeInterval] = [300, 900, 1800]
    public static let manualGap: TimeInterval = 30
    public static let wakeDelay: TimeInterval = 6
    public private(set) var inFlight: Bool
    public var enabled: Bool, sleeping: Bool, online: Bool   // 初始 false、false、true
    public init()
    public mutating func begin(now: Date) -> Bool
    public mutating func beginManual(now: Date) -> Bool
    /// 断网恢复：上次没读到，或已经到时间，就立刻查
    public mutating func beginOnReconnect(now: Date) -> Bool
    public mutating func finish(failed: Bool, now: Date)
    /// 睡眠、关开关使查询作废：不算失败，下次 begin 可以马上查
    public mutating func cancel()
    /// 下次该查的时间；现在就该查时返回 now；关着、睡着、断网、正在查时是 nil
    public func nextDue(now: Date) -> Date?
}
public struct CodexResetState: Equatable, Sendable {
    public static let validity: TimeInterval = 7200
    public enum Display: Equatable, Sendable { case hidden, unknown, cards(CodexResetCredits) }
    public private(set) var reading: CodexResetCredits?
    public init(cached: CodexResetCredits? = nil, now: Date = Date())   // 过期的或时间在未来的缓存不要
    public mutating func apply(_ result: CodexResetResult)
    public func display(now: Date) -> Display                           // .cards 里已经去掉到期的
}
public struct CodexResetSummary: Equatable, Sendable {
    public let title: String, detail: String, urgent: Bool
    /// 展开后逐张的文字；空表示不能展开，点了直接去官方页
    public let rows: [String]
    /// 「另有 N 张，见官方页」
    public let more: String?
    public init(_ credits: CodexResetCredits, now: Date, calendar: Calendar = .current)
}
```

- [ ] **步骤 1：写会失败的自检**

排期，`t(x)` 表示 `now + x` 秒：

| 先做 | 断言 |
|---|---|
| 新建、`enabled` 为 false | `begin(now)` 为 false，`nextDue` 为 nil |
| 打开 | `begin(now)` 为 true；再次 `begin`、`beginManual` 都是 false（同一时间只有一个） |
| `finish(failed: false, t(1))` | `begin(t(3599))` 为 false，`begin(t(3600))` 为 true（从开始查的时间算） |
| 连续失败，每次 `finish` 在时刻 `f` | `nextDue` 依次为 `f+300`、`f+900`、`f+1800`、`f+3600`，之后一直 `f+3600` |
| 失败后成功一次，再失败 | `nextDue` 又从 `+300` 开始 |
| `begin(now)` 后正常结束 | `beginManual(t(29))` 为 false，`beginManual(t(30))` 为 true |
| `begin(now)`、`cancel()` | `begin(t(1))` 为 true |
| `sleeping = true` 或 `online = false` | `begin`、`beginManual`、`beginOnReconnect` 都是 false |
| 失败后 | `beginOnReconnect(t(60))` 为 true |
| 成功后 | `beginOnReconnect(t(60))` 为 false，`beginOnReconnect(t(3600))` 为 true |
| `begin(now)` 并成功，时间拨回 1 天 | `begin(now - 86400)` 为 true |

状态（`c` 为 2 张、`checkedAt = now` 的读数）：

```swift
var s = CodexResetState()
check(s.display(now: now) == .hidden, "还没查完：不显示")
s.apply(.failed);            check(s.display(now: now) == .unknown, "没读到，不当成 0 张")
s.apply(.credits(c));        check(s.display(now: now) == .cards(c), "读到了")
s.apply(.failed);            check(s.display(now: now.addingTimeInterval(7199)) == .cards(c), "有效期内失败：留着上次的")
check(s.display(now: now.addingTimeInterval(7200)) == .unknown, "满 2 小时：没读到")
s.apply(.notApplicable);     check(s.display(now: now) == .hidden && s.reading == nil, "不适用：立刻替换旧读数")
s.apply(.credits(zero));     check(s.display(now: now) == .hidden, "0 张：不显示")
s.apply(.credits(expiring)); check(s.display(now: now.addingTimeInterval(60)) == .hidden, "唯一一张在有效期内到期：不显示")
check(CodexResetState(cached: c, now: now.addingTimeInterval(7200)).reading == nil, "过期缓存不要")
check(CodexResetState(cached: c, now: now.addingTimeInterval(-60)).reading == nil, "来自未来的缓存不要")
```

`zero` 为 0 张、空明细；`expiring` 为 1 张、60 秒后到期。

文字。固定 `Asia/Shanghai` 公历日历，`now` 为 2026-12-13 10:00，`d20` 为 12-20 18:00，`d25` 为 12-25 09:00，`tmr` 为明天 18:00：

| 张数，明细 | `title` / `detail`（中文） | 英文 `title` / `detail` | 其他 |
|---|---|---|---|
| 2，[d20, d25] | 重置卡 2 张 / 最早 12月20日 18:00 到期 | 2 resets / Next expires Dec 20 18:00 | `rows.count == 2`，`rows[0] == "12月20日 18:00 · 还剩 7 天 8 小时"`，英文 `Dec 20 18:00 · 7 days 8 hr left` |
| 1，[d20] | 重置卡 1 张 / 12月20日 18:00 到期 | 1 reset / Expires Dec 20 18:00 | |
| 5，[d20, d25] | 重置卡 5 张 / 已知最早 12月20日 18:00 到期 | 5 resets / Earliest known: Dec 20 18:00 | `more == "另有 3 张，见官方页"`，英文 `3 more on the official page` |
| 2，nil 或 [] | 重置卡 2 张 / 到期时间见官方页 | 2 resets / See official page for expiry | `rows` 为空，`more` 为 nil |
| 2，[nil, nil] | 重置卡 2 张 / 不过期 | 2 resets / No expiry | `rows[0] == "不过期"` |
| 2，[d20, nil] | 重置卡 2 张 / 最早 12月20日 18:00 到期 | 同第一行 | 最后一行「不过期」 |
| 3，[nil] | 重置卡 3 张 / 到期时间见官方页 | | 可展开，`more == "另有 2 张，见官方页"` |
| 2，[tmr, d20] | 重置卡 2 张 / 1 张明天 18:00 到期 | 2 resets / 1 expires tomorrow 18:00 | `urgent` |
| 3，[tmr, tmr, d20] | 重置卡 3 张 / 2 张 48 小时内到期 | 3 resets / 2 expire within 48 hours | `urgent` |

边界：到期时间减 `now` 正好 48 小时时 `urgent` 为 true，多 1 秒为 false。测完把 `L10n.language` 改回 `.zhHans`。

- [ ] **步骤 2：运行 `swift run QuotaPetChecks`，确认编译失败**
- [ ] **步骤 3：实现。** 时间文字用 `Fmt.clock` 和 `Fmt.duration`。重试从上次失败结束算起，每小时从上次开始算起；这个时间点在未来时按「现在就该查」处理。
- [ ] **步骤 4：再次运行，预期没有 `✗`**
- [ ] **步骤 5：提交** `Codex 重置卡：排期、状态和文字`

---

### 任务 3：查询进程

**文件：** 新建 `Sources/QuotaPet/CodexResetProbe.swift`、`Tests/QuotaPetRuntimeTests/CodexResetProbeTests.swift`。

**使用：** 任务 1 的 `CodexResetProtocol`、`CodexCLILocator`、`CodexResetResult`。

**对外接口：**

```swift
struct CodexResetProbe: Sendable {
    var binary: URL?
    var codexHome: URL
    var workingDirectory: URL
    var version: String
    var timeout: TimeInterval = 20
    var outputLimit = 1_048_576
    /// 正式用的：候选里第一个可执行的、CodexLogScanner.defaultHome、
    /// ~/Library/Application Support/QuotaPet/CodexResetCheck、App 版本号
    static func live() -> CodexResetProbe
    func read() async -> CodexResetResult
}
```

- [ ] **步骤 1：写测试**

每个测试在临时目录写一个 `/bin/sh` 假 CLI（权限 0o755）。它把自己的 PID、参数和收到的每一行各记到一个文件。基础脚本的主循环：

```sh
while IFS= read -r line; do
  printf '%s\n' "$line" >> "$DIR/in"
  case "$line" in
    *'"id":1,'*) printf '%s\n' '{"id":1,"result":{}}' ;;
    *'"id":2,'*) printf '%s\n' '{"id":2,"result":{"rateLimitResetCredits":{"availableCount":2,"credits":null}}}' ;;
  esac
done
```

（`$DIR` 在生成脚本时直接写成临时目录，因为环境变量不会传进去。）

| 测试 | 断言 |
|---|---|
| `testReadsCreditsAndSendsOnlyThreeFixedMessages` | 结果为 2 张；`in` 的内容逐字节等于三条固定消息相连；参数等于 `CodexResetProtocol.arguments`；返回后进程已结束 |
| `testHandlesSplitAndMergedLines` | `id` 2 的答复拆成两次写、中间 `sleep 0.2`，并和一条通知连在一起写出：结果仍为 2 张 |
| `testSilentCLITimesOutAndIsKilled` | 脚本 `trap '' TERM` 且不答复，`timeout: 1`：4 秒内返回 `.failed`，进程已结束 |
| `testEarlyExitDoesNotCrash` | 脚本直接 `exit 3`，连续查 20 次都是 `.failed`，测试进程没崩 |
| `testOutputLimit` | 脚本不停输出，`outputLimit: 10_000`：`.failed`，进程已结束 |
| `testCancellationEndsProcess` | 查询开始后取消任务：3 秒内返回，进程已结束 |
| `testMissingBinaryOrUnusedCodexIsNotApplicable` | `binary` 为 nil，或 `codexHome` 下没有 `sessions`：`.notApplicable`，且假 CLI 没被启动 |
| `testNonEmptyWorkingDirectoryIsRefused` | 工作目录里有文件：`.failed`，没启动，文件还在 |

「进程已结束」用记下的 PID 判断：`kill(pid, 0)` 返回 -1 且 `errno == ESRCH`，最多等 2 秒。

- [ ] **步骤 2：运行 `swift test --filter CodexResetProbeTests`，确认编译失败**
- [ ] **步骤 3：实现**

  - `Process` 加标准输入、输出两根 `Pipe`，标准错误接 `FileHandle.nullDevice`。
  - 父进程留的两端都设 `FD_CLOEXEC`，否则同时启动的 Claude 或 agy CLI 会继承写端，CLI 收不到结束信号。
  - 写端设 `F_SETNOSIGPIPE`，用 `Darwin.write` 写，返回 `EPIPE` 时算 `.failed`。不用 `FileHandle.write`，它遇到断开的管道会抛异常。
  - 读端设非阻塞，每 20–50 毫秒读一次，按 `\n` 切行，不完整的行留到下次。先看进程是否已退出、再读，退出前写出的内容才不会漏。
  - 收尾顺序固定：关标准输入 → 等 0.5 秒 → `terminate()` → 2 秒后仍在就 `kill(pid, SIGKILL)`。先关输入，是因为 npm 版外面包了一层 node，直接强杀会留下里面真正的 CLI。不用 `waitUntilExit()`，它偶尔不返回。
  - 取消时在 `withTaskCancellationHandler` 的 `onCancel` 里立即关输入并 `terminate()`，这样退出 App 时也来得及。关闭描述符要加锁，保证只关一次。
  - 工作目录的检查照 `ClaudeQuotaProbe.perform()`：权限 0700、属于当前用户、不是符号链接、为空。不改动 `ClaudeQuotaProbe`。

- [ ] **步骤 4：运行 `swift test --filter CodexResetProbeTests`，预期 8 个测试通过**
- [ ] **步骤 5：提交** `Codex 重置卡：通过官方 CLI 只读查询`

---

### 任务 4：监视器和设置开关

**文件：** 新建 `Sources/QuotaPet/CodexResetMonitor.swift`、`Tests/QuotaPetRuntimeTests/CodexResetMonitorTests.swift`；修改 `Sources/QuotaPet/AppSettings.swift`。

**使用：** 任务 2 的 `CodexResetPolicy`、`CodexResetState`。

**对外接口：**

```swift
@MainActor final class CodexResetMonitor {
    static let cacheKey = "lastCodexResetCredits"
    private(set) var state: CodexResetState
    private(set) var querying: Bool
    var onChange: (() -> Void)?
    init(defaults: UserDefaults = .standard, probe: @escaping @Sendable () async -> CodexResetResult)
    /// true：先显示有效缓存并立刻查。false：取消查询、删缓存、state 清空
    func setEnabled(_ enabled: Bool)
    @discardableResult func refreshNow() -> Bool
    func networkChanged(_ satisfied: Bool)   // NWPathMonitor 调它，测试也直接调
    /// 退出用：取消查询和定时器，保留缓存
    func stop()
}
// AppSettings
@Published var showCodexResets: Bool   // 键 "showCodexResets"，默认 true
```

- [ ] **步骤 1：写测试**

用 `TransientDefaults` 和 `QuotaMonitorTests` 里 `PendingProbe` 那样可手动放行的假查询：

| 测试 | 断言 |
|---|---|
| `testEnableShowsCacheAndQueriesOnce` | 预存有效缓存，打开后立刻是 `.cards`，查询次数为 1 |
| `testOnlyCreditsAreCached` | 读到后缓存 JSON 的键只有 `availableCount`、`expirations`、`checkedAt`；`.failed` 不改缓存；`.notApplicable` 删缓存 |
| `testTurningOffMidQueryDiscardsLateResult` | 查询中关掉，再放行 2 张的结果：`state.display` 为 `.hidden`，缓存键不存在 |
| `testTurningBackOnWaitsForCancelledQuery` | 查询中关掉又打开：旧查询结束前次数仍为 1，结束后变为 2 |
| `testSleepCancelsAndWakeRetries` | 发 `willSleepNotification` 后放行旧结果不采用；发 `didWakeNotification` 后 5 秒内不查、8 秒内查第 2 次 |
| `testOfflineDoesNotQueryAndReconnectDoes` | `networkChanged(false)` 后打开：次数 0；`networkChanged(true)` 后次数 1 |
| `testManualRefreshRespectsGapAndInFlight` | 查询中、以及刚查完 30 秒内，`refreshNow()` 都返回 false |
| `testStopKeepsCache` | `stop()` 后缓存仍在，不再查询 |
| `testSettingDefaultsOn` | 新建 `AppSettings` 时 `showCodexResets == true`，改为 false 后重建仍为 false |

- [ ] **步骤 2：运行 `swift test --filter CodexResetMonitorTests`，确认编译失败**
- [ ] **步骤 3：实现。** 每次查询带一个编号，关开关、睡眠、停止时编号加一，编号对不上的结果直接丢掉。旧查询真正结束前不启动新的。定时器按 `policy.nextDue` 只设一个，用 `.common` 模式。睡眠唤醒的监听照 `CLIQuotaMonitor`。设置项照 `checkForUpdates` 的四处写法加。
- [ ] **步骤 4：运行 `swift test --filter CodexResetMonitorTests`，预期 9 个测试通过**
- [ ] **步骤 5：提交** `Codex 重置卡：定时查询、缓存和开关`

---

### 任务 5：面板、设置页和接线

**文件：** 新建 `Sources/QuotaPet/Views/CodexResetRow.swift`；修改 `OfficialMenuController.swift`、`Views/OfficialOverviewView.swift`、`Views/OfficialSettingsView.swift`、`Tools/OfficialPreviews.swift`。

**使用：** 任务 2 的 `CodexResetState`、`CodexResetSummary`；任务 3 的 `CodexResetProbe.live()`；任务 4 的 `CodexResetMonitor`、`showCodexResets`。

**对外接口：**

```swift
struct CodexResetRow: View {
    var state: CodexResetState
    var now: Date
    @Binding var expanded: Bool
    var onOpenOfficial: () -> Void
}
// OfficialOverviewView 新增参数，带默认值，现有调用不用改
var codexResets = CodexResetState()
var resetsExpanded: Binding<Bool> = .constant(false)
// OfficialPanelState 新增
@Published var codexResets = CodexResetState()
@Published var resetsExpanded = false
```

- [ ] **步骤 1：先加预览样本，文件名 `official-codex-resets-<样本>[-en][-dark].png`**

样本：`two`、`one`、`truncated`、`count-only`、`no-expiry`、`urgent`、`unknown`、`expanded`（5 张、明细 2 张，展开）、`stale-quota`（Codex 日志读数 2 小时前，重置卡正常）。数据用任务 2 文字表里的组合，时间相对预览的 `now` 合成。

- [ ] **步骤 2：运行 `swift build`，确认编译失败：没有 `codexResets` 参数**
- [ ] **步骤 3：写 `CodexResetRow`**

  - `.hidden` 时什么都不画，也不占间距。
  - 卡片样式照 `QuotaCard`：内边距 12、圆角 10、`Color.primary.opacity(0.05)`；标题 12pt medium，右侧 11.5pt secondary。图标 `ticket`。
  - `urgent` 时只把图标和右侧文字变成 `systemOrange`。
  - 有 `rows` 时整行是按钮，点击切换 `expanded`，箭头用 `chevron.down` / `chevron.up`。没有 `rows` 时点击调 `onOpenOfficial`，不画箭头。`.unknown` 整行次要色，不可点。
  - 展开内容依次是 `rows`、`more`、「去官方页使用」/「Use on the official page」。
  - 悬停说明：「来源：官方 Codex CLI，每小时查一次，只查看不使用 · 读于 \(Fmt.ago)」/「Source: the official Codex CLI, checked hourly, view only · read \(Fmt.ago)」。`.unknown` 时不带后半句。
  - 旁白：标签为 `title`，值为 `detail` 加「已展开」或「已收起」/「expanded」或「collapsed」。

- [ ] **步骤 4：放进面板。** 在 `OfficialOverviewView.upper` 的 `.claude, .codex` 分支里，整个 `if / else if / else` 之后加这一行，只在 `entry == .codex` 时出现，不放进日志读数变灰的那个容器。
- [ ] **步骤 5：接线 `OfficialMenuController`**

  - `settings.allowsSystemActions` 为 true 时才建监视器；演示、预览和自检都不建。
  - `onChange` 只更新 `state.codexResets`，不调 `updateUsage()`、`updateImage()`、`recordActive`。
  - 启动时按 `settings.showCodexResets` 调 `setEnabled`；开关变化时等新值落定再调，写法同 `checkForUpdates`。
  - `refresh(_:)` 的 `.codex` 分支开头调 `refreshNow()`，忽略返回值，放在 `manualRefreshing` 的 `guard` 之前。页脚提示不变。
  - `updater.prepareExit` 和 `quit()` 里调 `stop()`。
  - `popoverDidClose` 和 `windowDidResignKey` 里把 `state.resetsExpanded` 设回 false。

- [ ] **步骤 6：设置页加开关**，放在「每天检查新版本」上面：

  - 标题：「显示 Codex 重置卡」/「Show Codex resets」
  - 说明：「每小时通过官方 Codex CLI 查一次还有几张、何时到期。只查看，不会使用。」/「Checks hourly through the official Codex CLI how many resets you have and when they expire. View only; it never uses one.」

- [ ] **步骤 7：编译、测试、看图**

```bash
swift build 2>&1 | grep -E "error:|warning:|Build complete"
make check
swift run -c release QuotaPet --render-official-previews build/official-previews
```

预期：`Build complete`，`make check` 四项全过。打开 `two`、`expanded`、`urgent`、`unknown`、`stale-quota` 的中文浅色图，`urgent-dark`，`truncated-en`，以及 `official-settings.png`，核对：文字没被截断，`stale-quota` 里只有额度卡变灰，`official-codex.png` 没有多出空隙。

- [ ] **步骤 8：提交** `Codex 重置卡：面板显示和设置开关`

---

### 任务 6：文档和最后检查

**文件：** 仓库根的 `CLAUDE.md`、`README.md`、`README.en.md`；`QuotaPet/README.md`。

- [ ] **步骤 1：改文档**

  - `CLAUDE.md`：「官方入口与额度规则」加入设计第 9 节拟好的那段。开头产品边界只补一句「Codex 重置卡经官方 CLI 只读查询」，细则不重复。
  - 两份根 README：功能列表加重置卡；「唯一的联网」一条补充：重置卡由官方 Codex CLI 用它自己的登录状态联网查询，QuotaPet 不读凭据，可以关掉。「Codex 取本机会话日志」的说法保留，并写明只指额度。
  - `QuotaPet/README.md`：写明查询参数、三条消息、查找顺序、间隔、缓存内容和新预览图。

- [ ] **步骤 2：检查禁用内容**

```bash
grep -rnE 'ResetCredit/consume|excludeResetCreditDetails|supportsLunaReserve' Sources; echo "exit $?"
```

预期：没有匹配，`exit 1`。

- [ ] **步骤 3：用 `quotapet-verify` 走一遍，`make check` 全过**
- [ ] **步骤 4：提交** `文档：Codex 重置卡的查询规则和开关`

---

### 任务 7：真实账号验收（必须用户在场并同意）

代理不得自行开始。先告诉用户：要退出正在运行的 QuotaPet、打开新构建的版本，它会用用户的 Codex 登录状态查询。得到同意后再做。

- [x] **步骤 1：** 请用户在官方页记下当前张数和到期时间。
- [x] **步骤 2：** 记下 `~/.codex/sessions` 里 `.jsonl` 的文件数（只数文件，不读内容）。用 `make app` 构建，退出旧的 QuotaPet，再从访达双击 `build/QuotaPet.app`。不用 `make run`，这样才能同时验证从访达启动的情况。
- [x] **步骤 3：** 对照面板和官方页：张数一致，到期时间一致。
- [x] **步骤 4：** ChatGPT 桌面端开着，隔 30 秒以上点刷新，共 5 次。之后确认：
  - 官方页张数没变；
  - Codex 圆点没有因查询亮起，期间用户没用 Codex 时 `.jsonl` 文件数没变；
  - 没有残留的 `codex app-server --disable plugins` 进程；
  - `~/Library/Application Support/QuotaPet/CodexResetCheck` 仍是空的（CLI 登录后如果往里写东西，下次查询会被拒绝，一直显示没读到）；
  - 桌面端和终端 `codex` 都还是登录状态。
- [x] **步骤 5：** 在设置里关掉开关，这一行消失；再打开，重新出现。另外在查询途中关开关、合盖各两次，确认没有残留进程，桌面端和终端 `codex` 仍是登录状态（取消会直接结束 CLI，可能正赶上它在刷新令牌）。
- [x] **步骤 6：** 第二天再确认一次登录状态，因为令牌刷新不一定当场发生。

2026-12-13 进度：步骤 1–4 通过；步骤 5 的开关和快速开关已试，合盖还没做；步骤 6 待第二天。

2026-12-13 11:47 复查：用户报告合盖后一切正常；终端 `codex` 仍登录，没有残留进程和崩溃报告。但系统记录里新版启动后没有一次真正的睡眠，11:20 之后只熄屏过一次（11:32–11:35），所以「睡眠打断查询」和「睡眠后恢复」都还没验证到，步骤 5 不勾选。查询只要约 1 秒，手动合盖也很难正好打断；改为用苹果菜单的「睡眠」睡 1 分钟以上再唤醒，确认能恢复查询、没有残留、仍在登录。

2026-12-13 12:55 睡眠补测通过：11:55:19 睡，12:00:22 醒；睡前 11:55:00 的查询已成功，唤醒后按每小时一次的规则在 12:55:00 自动查到，张数没变，没有残留进程和崩溃，桌面端和终端 `codex` 仍登录。步骤 5 按此勾选，但真机上没有确认到「查询途中被取消」（快速开关分不清，睡眠没赶上），这种情况只有自动测试覆盖。只剩步骤 6，2026-12-14 复查登录。

2026-12-14 06:08 步骤 6 通过：桌面端（用户确认）和终端 `codex` 都仍登录；新版连续运行约 29 小时，最近一次自动查询 05:55 成功，没有残留进程和崩溃。任务 7 完成。

张数变了或掉了登录：立即关掉开关，停止，不合并、不发布，把现象告诉用户。

全部通过后，合并、推送、改版本号和发布都另外征得用户同意。
