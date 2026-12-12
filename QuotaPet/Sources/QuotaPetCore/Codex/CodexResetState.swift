import Foundation

/// Codex 重置卡什么时候查。只管时间，由调用方给；不因为 Codex 有活动而加查。
public struct CodexResetPolicy: Sendable {
    public static let interval: TimeInterval = 3600
    /// 没读到之后的重试间隔，用完回到 interval
    public static let retries: [TimeInterval] = [300, 900, 1800]
    /// 手动刷新、断网恢复离上次开始查至少这么久
    public static let manualGap: TimeInterval = 30
    /// 唤醒后先等网络恢复
    public static let wakeDelay: TimeInterval = 6

    public private(set) var inFlight = false
    public var enabled = false { didSet { if !enabled { forget() } } }
    public var sleeping = false
    public var online = true
    private var lastStart: Date?
    private var lastFailure: Date?
    private var failures = 0
    /// 查询途中、或离上次开始不到 manualGap 时网络恢复过：这次没读到的话满 manualGap 就重试
    private var reconnected = false

    public init() {}

    private var canQuery: Bool { enabled && !sleeping && online && !inFlight }

    /// 该查的时间。上次的时间在未来（系统时间往回拨过）就当现在该查
    private func due(now: Date) -> Date {
        if failures > 0, reconnected, let lastStart, lastStart <= now {
            return max(now, lastStart.addingTimeInterval(Self.manualGap))
        }
        let anchor = failures > 0 ? lastFailure : lastStart
        guard let anchor, anchor <= now else { return now }
        let gap = failures > 0 && failures <= Self.retries.count ? Self.retries[failures - 1] : Self.interval
        return max(now, anchor.addingTimeInterval(gap))
    }

    private func gapPassed(now: Date) -> Bool {
        guard let lastStart, lastStart <= now else { return true }
        return now.timeIntervalSince(lastStart) >= Self.manualGap
    }

    private mutating func start(_ allowed: Bool, now: Date) -> Bool {
        guard canQuery, allowed else { return false }
        lastStart = now
        inFlight = true
        reconnected = false
        return true
    }

    public mutating func begin(now: Date) -> Bool { start(due(now: now) <= now, now: now) }

    /// 用户点了刷新：不等定时周期
    public mutating func beginManual(now: Date) -> Bool { start(gapPassed(now: now), now: now) }

    /// 断网恢复：上次没读到，或已经到时间，就立刻查；现在还不能查就记下来
    public mutating func beginOnReconnect(now: Date) -> Bool {
        if start(due(now: now) <= now || (failures > 0 && gapPassed(now: now)), now: now) { return true }
        if inFlight || failures > 0 { reconnected = true }
        return false
    }

    public mutating func finish(failed: Bool, now: Date) {
        inFlight = false
        failures = failed ? failures + 1 : 0
        lastFailure = failed ? now : nil
        if !failed { reconnected = false }
    }

    /// 睡眠、关开关使查询作废：不算失败，也不占用间隔
    public mutating func cancel() {
        inFlight = false
        forget()
    }

    private mutating func forget() {
        lastStart = nil
        lastFailure = nil
        reconnected = false
    }

    /// 下次该查的时间；关着、睡着、断网、正在查时是 nil
    public func nextDue(now: Date) -> Date? { canQuery ? due(now: now) : nil }
}

/// 面板上重置卡那一行现在是什么状态。每次显示时按当时的时间重算，所以到期、变色不用等下次查询
public struct CodexResetState: Equatable, Sendable {
    /// 读数多久内算数
    public static let validity: TimeInterval = 2 * 3600

    public enum Display: Equatable, Sendable {
        /// 0 张、不适用，或者还没查完
        case hidden
        /// 没读到，也没有有效的上次读数
        case unknown
        /// 还有卡，已经去掉到期的
        case cards(CodexResetCredits)
    }

    public private(set) var reading: CodexResetCredits?
    private var failed = false

    /// cached：上次运行存下的读数；过期的、时间在未来的不要
    public init(cached: CodexResetCredits? = nil, now: Date = Date()) {
        if let cached, Self.isValid(cached, now: now) { reading = cached }
    }

    private static func isValid(_ reading: CodexResetCredits, now: Date) -> Bool {
        (0..<validity).contains(now.timeIntervalSince(reading.checkedAt))
    }

    public mutating func apply(_ result: CodexResetResult) {
        switch result {
        case .credits(let credits): (reading, failed) = (credits, false)
        case .notApplicable: (reading, failed) = (nil, false)
        case .failed: failed = true  // 有效期内的上次读数照常显示
        }
    }

    public func display(now: Date) -> Display {
        guard let reading, Self.isValid(reading, now: now) else { return failed || reading != nil ? .unknown : .hidden }
        let remaining = reading.remaining(at: now)
        return remaining.availableCount > 0 ? .cards(remaining) : .hidden
    }
}

/// 那一行和展开后的文字
public struct CodexResetSummary: Equatable, Sendable {
    /// 这么久以内到期算快到期
    public static let urgentWithin: TimeInterval = 48 * 3600

    public let title: String
    public let detail: String
    public let urgent: Bool
    /// 展开后逐张的文字；空表示不能展开，点了直接去官方页
    public let rows: [String]
    /// 官方没给明细的还有几张
    public let more: String?

    /// credits 要先去掉已到期的（CodexResetState.display 给的就是）
    public init(_ credits: CodexResetCredits, now: Date, calendar: Calendar = .current) {
        let count = credits.availableCount, known = credits.expirations ?? []
        let dates = known.compactMap { $0 }
        let missing = count - known.count
        func clock(_ date: Date) -> String { Fmt.clock(date, now: now, calendar: calendar) }

        title = tr("重置卡 \(count) 张", count == 1 ? "1 reset" : "\(count) resets")
        rows = known.map { date in
            guard let date else { return tr("不过期", "No expiry") }
            let left = Fmt.duration(date.timeIntervalSince(now))
            return tr("\(clock(date)) · 还剩 \(left)", "\(clock(date)) · \(left) left")
        }
        more = known.isEmpty || missing <= 0 ? nil : tr("另有 \(missing) 张，见官方页", "\(missing) more on the official page")

        let soon = dates.filter { $0.timeIntervalSince(now) <= Self.urgentWithin }
        urgent = !soon.isEmpty
        if soon.count > 1 {
            detail = tr("\(soon.count) 张 48 小时内到期", "\(soon.count) expire within 48 hours")
        } else if let first = soon.first {
            let when = clock(first)
            detail = tr("1 张\(when.first?.isNumber == true ? " " : "")\(when) 到期", "1 expires \(when)")
        } else if let first = dates.first {
            if missing > 0 {
                detail = tr("已知最早 \(clock(first)) 到期", "Earliest known: \(clock(first))")
            } else if count == 1 {
                detail = tr("\(clock(first)) 到期", "Expires \(clock(first))")
            } else {
                detail = tr("最早 \(clock(first)) 到期", "Next expires \(clock(first))")
            }
        } else if missing > 0 {
            detail = tr("到期时间见官方页", "See official page for expiry")
        } else {
            detail = tr("不过期", "No expiry")
        }
    }
}
