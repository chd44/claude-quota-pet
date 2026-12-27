import Foundation

/// 官方 Claude Code CLI 交互式 `/usage` 面板上的一次读数。
/// 只认「Current session / Current week …」标题下明确写着「NN% used」的块；版式变了就是未知，不推算。
public struct ClaudeUsageReading: Equatable, Codable, Sendable {
    public enum Status: String, Codable, Sendable { case available, unknown, signInRequired, confirmationRequired, unavailable }

    public enum Kind: Equatable, Codable, Sendable {
        case session
        case week
        /// 某一类模型单独的每周额度，比如「Current week (Sonnet only)」里的「Sonnet only」
        case weekModel(String)
    }

    public struct Window: Equatable, Codable, Sendable {
        public let kind: Kind
        public let usedPercent: Double
        /// 面板上「Resets …」换算出的时刻；没有这一行或认不出时是 nil
        public let resetsAt: Date?

        public init(kind: Kind, usedPercent: Double, resetsAt: Date?) {
            self.kind = kind
            self.usedPercent = usedPercent
            self.resetsAt = resetsAt
        }
    }

    public let status: Status
    public let windows: [Window]
    public let checkedAt: Date
    public let message: String

    public init(status: Status, windows: [Window] = [], checkedAt: Date = Date(), message: String = "") {
        self.status = status
        self.windows = windows
        self.checkedAt = checkedAt
        self.message = message
    }

    /// 读数多久内算数：和刷新间隔一样，过了就是未知
    public static var freshFor: TimeInterval { AgyRefreshPolicy.interval }
}

/// CLI 现在停在哪个画面。探测程序只在认得的画面上按键，认不得就放弃
public enum ClaudeCLIScreen: Equatable, Sendable {
    case theme
    case securityNotes
    /// 信任文件夹的确认框；yesSelected：光标已经在「Yes, I trust this folder」上
    case trust(yesSelected: Bool)
    case login
    case prompt
    case usageLoading
    case usageReady
    case unknown

    /// CLI 一启动就退出、屏幕上说不认 --session-id（旧版本）：查询要靠这个参数确认会话归属，不能退回去猜
    public static func rejectsSessionID(_ terminal: VirtualTerminal) -> Bool {
        let lower = terminal.normalizedText.lowercased()
        return lower.contains("--session-id")
            && ["unknown option", "unrecognized option", "unknown argument", "unexpected argument", "error"].contains { lower.contains($0) }
    }

    static let loginMarkers = ["select login method", "not logged in", "please run /login", "oauth token has expired", "invalid api key"]

    /// 屏幕上最后出现的是明确的登录提示（在任何「% used」那一行之后，或者根本没有额度文字）：
    /// 旧额度面板的残留文字还在屏幕上时，CLI 最后说的「Not logged in」才是现在的状态
    public static func showsFinalLogin(_ terminal: VirtualTerminal) -> Bool {
        let lines = terminal.normalizedText.lowercased().components(separatedBy: "\n")
        guard let login = lines.lastIndex(where: { line in loginMarkers.contains { line.contains($0) } }) else { return false }
        guard let usage = lines.lastIndex(where: { $0.contains("% used") }) else { return true }
        return login > usage
    }

    /// CLI 已经退出时最后的画面算什么：最后出现的是登录提示就是登录，其余同 classify
    public static func finalScreen(_ terminal: VirtualTerminal) -> ClaudeCLIScreen {
        showsFinalLogin(terminal) ? .login : classify(terminal)
    }

    public static func classify(_ terminal: VirtualTerminal) -> ClaudeCLIScreen {
        let text = terminal.normalizedText
        let lower = text.lowercased()
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if lower.contains("% used") {
            return lower.contains("refreshing") || lower.contains("loading") ? .usageLoading : .usageReady
        }
        if loginMarkers.contains(where: { lower.contains($0) }) { return .login }
        if lower.contains("trust this folder") {
            let yes = lines.contains { $0.hasPrefix("❯") && $0.lowercased().contains("yes, i trust this folder") }
            return .trust(yesSelected: yes)
        }
        if lower.contains("choose the text style") { return .theme }
        if lower.contains("press enter to continue") { return .securityNotes }
        // 输入框：上下两条横线中间一行以 ❯ 开头
        if lines.contains(where: { $0.hasPrefix("❯") }), lines.contains(where: { $0.hasPrefix("────") }) {
            return .prompt
        }
        return .unknown
    }
}

/// 面板是分段画出来的：先画出五小时，每周那块可能晚一点才到。读到的额度种类稳定一小会儿才采用，
/// 免得把半截画面当成完整读数（只剩五小时）。不要求两种都有：有的账户本来就只有其中一种。
public struct ClaudeUsageSettler: Sendable {
    /// 同一组种类至少要维持这么久。比探测里忙时每秒一次的试读短，第二次试读就能采用
    static let settleFor: TimeInterval = 0.8

    private var kinds: [ClaudeUsageReading.Kind] = []
    private var since: TimeInterval = 0

    public init() {}

    /// 交一次读数和读到的时刻（单调时钟），稳定了就返回这次（最新）的读数，还没稳定返回 nil。
    /// 从这组种类第一次出现算起，中途重复读到不重新计时。没读出额度的结果不等，直接返回。
    public mutating func offer(_ reading: ClaudeUsageReading, at time: TimeInterval) -> ClaudeUsageReading? {
        guard reading.status == .available else { return reading }
        let current = reading.windows.map(\.kind)
        guard current == kinds else {
            kinds = current
            since = time
            return nil
        }
        return time - since >= Self.settleFor ? reading : nil
    }

    /// 不会再有新画面了（CLI 退出、查询到点）：种类和之前读到的一样就采用，不再等满时间
    public func last(_ reading: ClaudeUsageReading) -> ClaudeUsageReading? {
        reading.status == .available && reading.windows.map(\.kind) == kinds ? reading : nil
    }
}

public enum ClaudeUsageParser {
    /// 从还原好的屏幕里读额度窗口
    public static func parse(_ terminal: VirtualTerminal, now: Date) -> ClaudeUsageReading {
        parse(lines: terminal.lines, now: now)
    }

    public static func parse(lines raw: [String], now: Date) -> ClaudeUsageReading {
        let lines = raw.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var windows: [ClaudeUsageReading.Window] = []
        var index = 0
        while index < lines.count {
            let title = lines[index]
            guard let kind = kind(of: title) else { index += 1; continue }
            var used: Double?
            var reset: Date?
            var cursor = index + 1
            // 标题后面几行里：进度条那一行带「NN% used」，再下面一行是「Resets …」。遇到下一个标题就停
            while cursor < lines.count, cursor <= index + 4, Self.kind(of: lines[cursor]) == nil {
                let line = lines[cursor]
                if used == nil, let match = line.range(of: "([0-9]{1,3}(?:\\.[0-9]+)?)% used", options: .regularExpression) {
                    used = Double(line[match].replacingOccurrences(of: "% used", with: ""))
                } else if used != nil, line.hasPrefix("Resets ") {
                    reset = resetDate(String(line.dropFirst("Resets ".count)), now: now)
                    break
                }
                cursor += 1
            }
            if let used, used.isFinite, (0...100).contains(used), !windows.contains(where: { $0.kind == kind }) {
                windows.append(.init(kind: kind, usedPercent: used, resetsAt: reset))
            }
            index = max(index + 1, cursor)
        }
        guard !windows.isEmpty else {
            return .init(status: .unknown, checkedAt: now, message: tr("未识别官方 /usage 面板", "Official /usage panel not recognised"))
        }
        return .init(status: .available, windows: windows, checkedAt: now)
    }

    static func kind(of title: String) -> ClaudeUsageReading.Kind? {
        if title == "Current session" { return .session }
        if title == "Current week" || title == "Current week (all models)" { return .week }
        if title.hasPrefix("Current week ("), title.hasSuffix(")") {
            let name = String(title.dropFirst("Current week (".count).dropLast())
            return name.isEmpty ? nil : .weekModel(name)
        }
        return nil
    }

    private static let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
                                 "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]

    /// 「4:20am (Australia/Sydney)」「Nov 22 at 10am (Australia/Sydney)」「Nov 22, 10am (…)」「Jan 2, 2027, 9am (…)」：按面板写的时区换算。
    /// 新版 CLI 会在时区后面接进度说明（如「 · day 3 of 7」「 · 2h of 5h」），认到时区为止，后面的不管。
    /// 只有钟点时排除刚过去、仍可能留在旧面板上的时间。日期无年份时允许跨年。
    static func resetDate(_ text: String, now: Date) -> Date? {
        let pattern = "^(?:([A-Za-z]{3})[a-z]* ([0-9]{1,2})(?:,? ([0-9]{4}))?(?:,| at|, at) )?([0-9]{1,2})(?::([0-9]{2}))? ?(am|pm) \\(([^)]+)\\)[^()]*$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func group(_ i: Int) -> String? {
            Range(match.range(at: i), in: text).map { String(text[$0]) }
        }
        guard let zoneName = group(7), let zone = TimeZone(identifier: zoneName),
              let hourText = group(4), var hour = Int(hourText), (1...12).contains(hour),
              let meridiem = group(6)?.lowercased() else { return nil }
        let minute = group(5).flatMap(Int.init) ?? 0
        guard (0...59).contains(minute) else { return nil }
        if hour == 12 { hour = 0 }
        if meridiem == "pm" { hour += 12 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        // 夏令时回拨时同一钟点会出现两次；春季跳过的钟点和非法日期不能自动顺延。
        func times(on day: Date) -> [Date] {
            let before = calendar.startOfDay(for: day).addingTimeInterval(-1)
            let clock = DateComponents(hour: hour, minute: minute, second: 0)
            return [Calendar.RepeatedTimePolicy.first, .last].compactMap { policy in
                guard let time = calendar.nextDate(after: before, matching: clock, matchingPolicy: .strict, repeatedTimePolicy: policy),
                      calendar.isDate(time, inSameDayAs: day) else { return nil }
                return time
            }
        }
        let result: Date?
        if let monthName = group(1)?.lowercased().prefix(3), let dayText = group(2) {
            guard let month = months[String(monthName)], let day = Int(dayText), let year = today.year else { return nil }
            // 只有没有写明年份的「年底看到一月」才能跨年。
            let inferred = year + (today.month == 12 && month == 1 ? 1 : 0)
            let parts = DateComponents(year: group(3).flatMap(Int.init) ?? inferred, month: month, day: day, hour: 12)
            guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else { return nil }
            result = times(on: date).filter { $0 > now }.min()
        } else {
            // 只写钟点时，最近一个读数有效期内刚过去的重置也可能是昨天深夜。
            let cutoff = now.addingTimeInterval(-ClaudeUsageReading.freshFor)
            if !calendar.isDate(cutoff, inSameDayAs: now), times(on: cutoff).contains(where: { $0 >= cutoff }) {
                return nil
            }
            let matches = times(on: now)
            if let next = matches.filter({ $0 > now }).min() {
                result = next
            } else {
                // 刚过重置时，只有钟点并不能确定下一次是明天。保留百分比，等待下一次官方读数。
                guard let last = matches.max(), last < cutoff,
                      let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return nil }
                result = times(on: tomorrow).min()
            }
        }
        guard let date = result, date > now, date <= now.addingTimeInterval(8 * 86400) else { return nil }
        return date
    }
}

extension ClaudeUsageReading {
    /// 有效期内的读数变成面板和菜单栏用的快照。history：之前的读数（只在内存里），用来算按官方读数的消耗速度
    public func snapshot(now: Date, history: [ClaudeUsageReading] = []) -> UsageSnapshot {
        guard status == .available else {
            return UsageSnapshot(provider: .claude, windows: [], generatedAt: now,
                                 notes: message.isEmpty ? [] : [message], hasData: false)
        }
        guard (0..<Self.freshFor).contains(now.timeIntervalSince(checkedAt)) else {
            let ago = Fmt.ago(checkedAt, now: now)
            return UsageSnapshot(provider: .claude, windows: [], generatedAt: now, officialAt: checkedAt,
                                 notes: [tr("上次用官方 CLI 读到额度是\(ago)，超过 15 分钟的读数不当作现在的额度。",
                                            "The last official CLI reading was \(ago); readings older than 15 minutes aren’t treated as current usage.")],
                                 hasData: false)
        }
        let windows = self.windows.map { window -> UsageWindow in
            let (id, title, duration) = Self.describe(window.kind)
            let lookback: TimeInterval = duration > 86400 ? 86400 : 1800
            // 也要防止旧版缓存里有早于本次读数的重置时间。
            let resetAt = window.resetsAt.flatMap { $0 > checkedAt ? $0 : nil }
            if let reset = resetAt, now >= reset {
                return UsageWindow(id: id, title: title, duration: duration, percent: 0, burnLookback: lookback)
            }
            let start = resetAt?.addingTimeInterval(-duration)
            let series = (history + [self]).compactMap { reading -> UsageSample? in
                guard reading.status == .available, reading.checkedAt <= now,
                      let same = reading.windows.first(where: { $0.kind == window.kind }),
                      Self.sameWindow(same.resetsAt, resetAt) else { return nil }
                return UsageSample(time: reading.checkedAt, value: same.usedPercent)
            }.sorted { $0.time < $1.time }
            return UsageWindow(id: id, title: title, duration: duration, percent: window.usedPercent,
                               official: window.usedPercent, officialAt: checkedAt,
                               startedAt: start, resetsAt: resetAt, scheduleKnown: resetAt != nil,
                               burnPerHour: start.flatMap { CodexProvider.burn(series, windowStart: $0, lookback: lookback, now: now) },
                               burnLookback: lookback)
        }
        return UsageSnapshot(provider: .claude, windows: windows, generatedAt: now, officialAt: checkedAt, notes: [])
    }

    /// 没读到额度时面板标题说的原因（和 agy 一样「额度未知 · 原因」）；读到了（哪怕已过期）时为 nil。
    /// 详细的处理办法在卡片里（message）
    public var problem: String? {
        switch status {
        case .available: return nil
        case .unavailable: return tr("额度未知 · 没找到 Claude Code 命令行", "Quota unknown · Claude Code command line not found")
        case .signInRequired: return tr("额度未知 · 请先登录 Claude Code 命令行", "Quota unknown · Sign in to the Claude Code command line first")
        case .confirmationRequired: return tr("额度未知 · 请在 Claude Code 命令行完成确认", "Quota unknown · Finish the prompt in the Claude Code command line")
        case .unknown: return tr("额度未知 · 没读到可靠的官方读数", "Quota unknown · No reliable official reading")
        }
    }

    /// 下一次界面要变的时刻：读数过期，或某个窗口到了重置时间
    public func nextChange(after now: Date) -> Date? {
        guard status == .available else { return nil }
        return ([checkedAt.addingTimeInterval(Self.freshFor)] + windows.compactMap(\.resetsAt)).filter { $0 > now }.min()
    }

    static func describe(_ kind: Kind) -> (id: String, title: String, duration: TimeInterval) {
        switch kind {
        case .session: return ("five_hour", UsageWindow.title(minutes: 300), 5 * 3600)
        case .week: return ("seven_day", UsageWindow.title(minutes: 10080), 7 * 86400)
        case .weekModel(let name):
            let slug = name.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            return ("seven_day_\(slug)", tr("本周 · \(name)", "Weekly · \(name)"), 7 * 86400)
        }
    }

    /// 两次读数属于同一个窗口：重置时间差不多（面板上的钟点可能只到整点）
    static func sameWindow(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a.timeIntervalSince(b)) < 3600
    }
}

/// 在固定位置找官方 Claude Code CLI，不走 PATH。
public enum ClaudeCLILocator {
    /// 用户自己装的 CLI 常见位置（按顺序）
    public static func installedCandidates(home: URL) -> [URL] {
        [home.appendingPathComponent(".local/bin/claude"), home.appendingPathComponent(".claude/local/claude"),
         URL(fileURLWithPath: "/opt/homebrew/bin/claude"), URL(fileURLWithPath: "/usr/local/bin/claude")]
    }

    /// Claude 桌面端自带的那份：Application Support/Claude/claude-code/<版本>/<校验目录>/claude.app，要有 .verified
    public static func bundledRoot(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Claude/claude-code", isDirectory: true)
    }

    /// 版本号按数字比较，从新到旧（2.1.326 比 2.1.99 新）；不是纯数字版本号的目录不要
    public static func newestFirst(_ versions: [String]) -> [String] {
        let parsed = versions.compactMap { name -> (String, [Int])? in
            let parts = name.split(separator: ".").map { Int($0) }
            guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
            return (name, parts.map { $0! })
        }
        return parsed.sorted { a, b in
            for (x, y) in zip(a.1, b.1) where x != y { return x > y }
            return a.1.count > b.1.count
        }.map(\.0)
    }

    /// 专用检查目录在 ~/.claude/projects 下对应的会话文件夹名（CLI 把路径里不是字母数字的字符都换成 -）
    public static func sessionFolderName(for directory: URL) -> String {
        directory.path.replacingOccurrences(of: "[^A-Za-z0-9]", with: "-", options: .regularExpression)
    }
}
