import Foundation

/// 只认纯数字的版本号（0.4.4、v0.4.5），按段比较：0.4.10 比 0.4.9 新，0.4 和 0.4.0 一样
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    public let parts: [Int]
    public let description: String

    public init?(_ text: String) {
        let trimmed = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let pieces = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !pieces.isEmpty, pieces.count <= 4,
              pieces.allSatisfy({ !$0.isEmpty && $0.count <= 6 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else { return nil }
        parts = pieces.map { Int($0)! }
        description = trimmed
    }

    private func padded(_ count: Int) -> [Int] { parts + Array(repeating: 0, count: max(0, count - parts.count)) }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        return lhs.padded(count).lexicographicallyPrecedes(rhs.padded(count))
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        return lhs.padded(count) == rhs.padded(count)
    }
}

/// GitHub 上发布的新版本。download 为 nil 时（没有安装包、缺指纹、地址不对）只能打开发布页手动下载
public struct UpdateOffer: Equatable, Sendable {
    public struct Download: Equatable, Sendable {
        public let url: URL
        /// 小写十六进制的 SHA-256，来自 GitHub 给安装包算的 digest
        public let sha256: String
        public let size: Int

        public init(url: URL, sha256: String, size: Int) {
            self.url = url
            self.sha256 = sha256
            self.size = size
        }
    }

    public let version: String
    public let pageURL: URL
    public let download: Download?

    public init(version: String, pageURL: URL, download: Download?) {
        self.version = version
        self.pageURL = pageURL
        self.download = download
    }
}

/// 检查新版本：每天问一次 GitHub 上 QuotaPet 仓库的最新正式版（没拿到 GitHub 答复时有限次退避重试）。
/// 只发两段式的这两个请求，不带任何本机信息；仓库和主机写死在这里，不能用设置或参数改到别处
public enum AppUpdate {
    public static let repository = "chd44/claude-quota-pet"
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/\(repository)/releases/latest")!
    public static let checkInterval: TimeInterval = 86400
    /// 定时器多久看一眼到没到时间（只比本机时间，不联网）；要比最短的重试间隔短，退避才生效
    public static let tickInterval: TimeInterval = 15 * 60
    /// 电脑唤醒后等多久补查一次（等 Wi-Fi 连上，免得刚醒没网白耗一次重试）；补查照样受当天窗口和退避限制
    public static let wakeCheckDelay: TimeInterval = 60
    /// 网络从断开变成连上后等多久补查一次（让 DNS、公共 Wi-Fi 登录页之类先就绪）；同样受当天窗口和退避限制
    public static let networkRecoveryCheckDelay: TimeInterval = 15
    /// 没拿到 GitHub 答复（超时、DNS、连不上、TLS、连接中断、5xx）后的重试间隔：依次 15 分钟、30 分钟、1 小时、2 小时；
    /// 再失败就算这天查过了，明天再查。所以一个 24 小时窗口里最多自动检查 1 + 4 轮（每轮两段式，一到两个请求）
    public static let transientBackoff: [TimeInterval] = [15 * 60, 30 * 60, 3600, 2 * 3600]
    /// 点「更新」后确认最新版最多等这么久：网络卡住时不让人干等，超时按「没拿到结果」装面板上那版
    public static let installCheckTimeout: TimeInterval = 10

    /// 上次有结果（查到、被限流、或明天多半还一样的失败）满一天才再查；上次的时间在未来（改过系统时钟）也重新查
    public static func shouldCheck(lastAttempt: Date?, now: Date) -> Bool {
        guard let lastAttempt else { return true }
        let elapsed = now.timeIntervalSince(lastAttempt)
        return elapsed >= checkInterval || elapsed < -300
    }

    /// 暂时性失败后的重试时间到没到；记下的时间比最长退避还远（改过系统时钟）就不当真
    public static func retryDue(retryAt: Date?, now: Date) -> Bool {
        guard let retryAt else { return true }
        return now >= retryAt || retryAt.timeIntervalSince(now) > (transientBackoff.last ?? 0) + 300
    }

    public enum Result: Equatable, Sendable {
        case upToDate
        case available(UpdateOffer)
    }

    /// 一次查询的结果：
    /// - checked：查到了（占当天窗口）
    /// - rateLimited：GitHub 答复说限流了，附可以再查的时间（占当天窗口）
    /// - offline：本机没有可用网络，请求根本没发出去（不占窗口、不计重试次数，下一跳再查）
    /// - transient：发出去了但没拿到 GitHub 的有效答复（超时、DNS、连不上、TLS、连接中断、5xx）。不占窗口，按退避有限次重试；
    ///   附带的 offer 是跳转已确认的新版本（缺安装包信息，只能去发布页），先把按钮显示出来，重试时再补安装包信息
    /// - failed：GitHub 答复了但明天多半还一样（404、非限流 403、读不懂的回复、被拦的跳转）：不提示，占当天窗口
    public enum Outcome: Equatable, Sendable {
        case checked(Result)
        case rateLimited(until: Date)
        case offline
        case transient(UpdateOffer?)
        case failed
    }

    /// 用户点了「更新」后先重查一次，按重查结果决定装哪一版：始终装 GitHub 现在的最新版，而不是面板上早先查到的那版
    public enum InstallPlan: Equatable, Sendable {
        /// 带安装包信息：自动下载、核对并替换
        case install(UpdateOffer)
        /// 最新版没有可核对的安装包信息：打开它的发布页手动下载
        case openPage(UpdateOffer)
        /// GitHub 说正在用的就是最新版（之前看到的那版已被撤下）：不装，收起按钮
        case upToDate
    }

    /// - 重查拿到了最新版：比面板上的新就装最新的；版本相同就用带安装包信息的那份
    /// - 重查没拿到结果（没网、超时、限流、读不懂）：确认不了有没有更新的，按面板上那版装
    public static func installPlan(shown: UpdateOffer, fresh: Outcome) -> InstallPlan {
        let latest: UpdateOffer?
        switch fresh {
        case .checked(.upToDate): return .upToDate
        case .checked(.available(let offer)): latest = offer
        case .transient(let offer): latest = offer
        case .rateLimited, .offline, .failed: latest = nil
        }
        var chosen = latest ?? shown
        if let latest, latest.download == nil, shown.download != nil, isSameVersion(latest, shown) {
            chosen = shown
        }
        return chosen.download != nil ? .install(chosen) : .openPage(chosen)
    }

    /// 重启后接着显示已经查到的新版本：只认比正在用的新的。不带安装包信息，点「更新」时再向 GitHub 要
    public static func rememberedOffer(version: String?, current: String?) -> UpdateOffer? {
        guard let version = version.flatMap({ AppVersion($0) }), let current = current.flatMap({ AppVersion($0) }),
              version > current else { return nil }
        return UpdateOffer(version: version.description, pageURL: releasesPage, download: nil)
    }

    public static func isSameVersion(_ a: UpdateOffer, _ b: UpdateOffer) -> Bool {
        guard let x = AppVersion(a.version), let y = AppVersion(b.version) else { return a.version == b.version }
        return x == y
    }

    public static func isNewer(_ a: UpdateOffer, than b: UpdateOffer) -> Bool {
        guard let x = AppVersion(a.version), let y = AppVersion(b.version) else { return false }
        return x > y
    }

    /// 网络层错误归类（URLError 的 code）：本机没网、暂时连不上、还是别的
    public enum TransportFailure: Equatable, Sendable {
        case offline
        case transient
        case other
    }

    public static func classifyTransport(urlErrorCode code: Int) -> TransportFailure {
        switch URLError.Code(rawValue: code) {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return .offline
        case .timedOut, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost,
             .secureConnectionFailed, .cannotLoadFromNetwork, .resourceUnavailable,
             .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRequired:
            // 证书类错误多半是公共 Wi-Fi 的登录页或代理在中间拦截，换个网络就好，也按暂时性处理（有重试上限）
            return .transient
        default:
            return .other
        }
    }

    /// 两段式检查的第一步：看 github.com/<repo>/releases/latest 的 302 跳转目标，不消耗 api.github.com 匿名额度
    public enum RedirectProbe: Equatable, Sendable {
        case upToDate
        case newer(version: String, pageURL: URL)
        /// 无法从跳转确定（非 3xx、非本仓库正式版 tag 等），回退走 API
        case inconclusive
    }

    public static func classifyRedirect(status: Int, location: String?, current: String) -> RedirectProbe {
        guard (300...399).contains(status),
              let rawLocation = location?.trimmingCharacters(in: .whitespacesAndNewlines), !rawLocation.isEmpty,
              let running = AppVersion(current),
              let url = URL(string: rawLocation, relativeTo: releasesPage)?.absoluteURL,
              isReleasePage(url),
              url.query == nil, url.fragment == nil else { return .inconclusive }
        let prefix = "/\(repository)/releases/tag/"
        let path = url.standardized.path
        guard path.hasPrefix(prefix) else { return .inconclusive }
        let tag = String(path.dropFirst(prefix.count))
        guard !tag.isEmpty, !tag.contains("/"), let latest = AppVersion(tag) else { return .inconclusive }
        guard latest > running else { return .upToDate }
        return .newer(version: latest.description, pageURL: url)
    }

    /// 界面显示可重查时刻时向上取整到整分钟（避免 14:05:45 显示「14:05 后可重查」却在 14:05 按钮还不能点）
    public static func displayClockDate(for until: Date) -> Date {
        let seconds = until.timeIntervalSince1970
        guard seconds.isFinite else { return until }
        return Date(timeIntervalSince1970: ceil(seconds / 60) * 60)
    }

    /// 限流时最早多久后、最晚多久后允许手动重查：GitHub 匿名额度按小时恢复；
    /// 回复里的时间缺失、已经过去或远在未来（本机时钟不准）时，按 1 小时算
    public static let rateLimitFallback: TimeInterval = 3600
    public static let rateLimitMinimum: TimeInterval = 60
    public static let rateLimitMaximum: TimeInterval = 2 * 3600

    /// 按 HTTP 状态和回复头分类。429、403 且回复头明确说额度用完（x-ratelimit-remaining 为 0）
    /// 或要求稍后再试（retry-after），或 GitHub JSON 回复体写明 rate limit（次级限流）时算限流；
    /// 5xx 和 408 是 GitHub 那边暂时出问题，算暂时性失败（有限次重试）；
    /// 其他失败照旧不提示。header 按小写名字查；带服务端 Date 头时用服务端时间差抵消本机时钟偏差
    public static func classify(status: Int, header: (String) -> String?, body: Data?, current: String, now: Date) -> Outcome {
        if status == 200, let body, body.count < 2_000_000, let result = parse(body, current: current) {
            return .checked(result)
        }
        if status == 408 || (500...599).contains(status) { return .transient(nil) }
        guard status == 403 || status == 429 else { return .failed }
        let referenceNow = header("date").flatMap(parseHTTPDate) ?? now
        let remaining = header("x-ratelimit-remaining")?.trimmingCharacters(in: .whitespaces)
        let retryWait: TimeInterval? = header("retry-after").flatMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if let seconds = TimeInterval(trimmed) {
                return (seconds.isFinite && seconds >= 0) ? seconds : nil
            }
            if let date = parseHTTPDate(trimmed) {
                return date.timeIntervalSince(referenceNow)
            }
            return nil
        }
        let isRateLimited = (status == 429) || remaining == "0" || retryWait != nil || isRateLimitJSON(body)
        guard isRateLimited else { return .failed }
        var wait = rateLimitFallback
        if let retryWait, retryWait >= 0, retryWait <= rateLimitMaximum {
            wait = retryWait
        } else if let resetRaw = header("x-ratelimit-reset")?.trimmingCharacters(in: .whitespaces),
                  let reset = TimeInterval(resetRaw), reset.isFinite {
            let candidate = Date(timeIntervalSince1970: reset).timeIntervalSince(referenceNow)
            if candidate >= 0, candidate <= rateLimitMaximum { wait = candidate }
        }
        return .rateLimited(until: now.addingTimeInterval(max(wait, rateLimitMinimum)))
    }

    /// 解析 HTTP 回复头里的日期（RFC 9110 / RFC 1123），用于 Date 与 HTTP-date 形式的 Retry-After
    private static func parseHTTPDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    /// 只认 GitHub 风格的 JSON 错误体里明确写着 rate limit（如 secondary rate limit），避免把代理 HTML 403 页误判为限流
    private static func isRateLimitJSON(_ body: Data?) -> Bool {
        guard let body, body.count < 65_536,
              let error = try? JSONDecoder().decode(ErrorBody.self, from: body),
              let message = error.message?.lowercased() else { return false }
        return message.contains("rate limit")
    }

    private struct ErrorBody: Decodable {
        let message: String?
    }

    /// 重启后要不要接着显示上次的限流提示：只认最近一天内记下、且不远于最晚重查时间的
    public static func restoredRateLimit(_ until: Date?, now: Date) -> Date? {
        guard let until, until.timeIntervalSince(now) <= rateLimitMaximum, now.timeIntervalSince(until) < checkInterval else { return nil }
        return until
    }

    /// 解析 releases/latest 的回复。读不懂的回复返回 nil（当作这次没查到，明天再查）
    public static func parse(_ data: Data, current: String) -> Result? {
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              let running = AppVersion(current) else { return nil }
        if release.draft == true || release.prerelease == true { return .upToDate }
        guard let latest = AppVersion(release.tag_name) else { return nil }
        guard latest > running else { return .upToDate }
        guard let page = URL(string: release.html_url), isReleasePage(page) else { return nil }
        let name = "QuotaPet-\(latest.description).zip"
        let download = release.assets.first { $0.name == name }.flatMap { asset -> UpdateOffer.Download? in
            guard let url = URL(string: asset.browser_download_url), isReleaseAsset(url, tag: release.tag_name, name: name),
                  let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
            let hex = String(digest.dropFirst("sha256:".count)).lowercased()
            guard hex.count == 64, hex.allSatisfy(\.isHexDigit), asset.size > 0, asset.size < 200_000_000 else { return nil }
            return UpdateOffer.Download(url: url, sha256: hex, size: asset.size)
        }
        return .available(UpdateOffer(version: latest.description, pageURL: page, download: download))
    }

    /// 发布页只能是这个仓库在 github.com 上的页面
    public static func isReleasePage(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.user == nil, url.port == nil,
              !url.pathComponents.contains("..") else { return false }
        return url.standardized.path.hasPrefix("/\(repository)/releases/")
    }

    /// 安装包只能是这个仓库这个版本的那个 zip
    public static func isReleaseAsset(_ url: URL, tag: String, name: String) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.user == nil, url.port == nil, url.query == nil,
              !tag.contains("/"), !name.contains("/"),
              !url.pathComponents.contains("..") else { return false }
        return url.standardized.path == "/\(repository)/releases/download/\(tag)/\(name)"
    }

    /// 下载时 GitHub 会跳到它自己的文件服务器；只跟着跳到 GitHub 的主机
    public static func allowsRedirect(to url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.port == nil, let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    private struct Release: Decodable {
        let tag_name: String
        let html_url: String
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]
    }

    private struct Asset: Decodable {
        let name: String
        let size: Int
        let digest: String?
        let browser_download_url: String
    }
}

/// 面板和菜单里更新按钮的状态
public enum UpdateStatus: Equatable, Sendable {
    case none
    /// 用户手动点击「重新检查」进行中（后台自动检查不切到这里）
    case checking
    case available(UpdateOffer)
    /// 点了「更新」：先向 GitHub 确认现在的最新版，再决定下载哪一版
    case preparing(UpdateOffer)
    case downloading(UpdateOffer)
    case installing(UpdateOffer)
    /// 自动更新没成功：说明原因，按钮改成打开发布页
    case failed(UpdateOffer, String)
    /// GitHub 限制了同一网络的匿名查询，没查到有没有新版：说明原因、给发布页，到时间后可以手动重查
    case rateLimited(until: Date)
    /// 用户手动重查时遇到非限流失败（断网、超时、服务异常）：如实说明原因、给发布页，冷却后可再试
    case recheckFailed(until: Date)

    public var offer: UpdateOffer? {
        switch self {
        case .none, .checking, .rateLimited, .recheckFailed: return nil
        case .available(let offer), .preparing(let offer), .downloading(let offer), .installing(let offer), .failed(let offer, _): return offer
        }
    }

    /// 面板和菜单里要不要出现更新这一条
    public var isVisible: Bool {
        if case .none = self { return false }
        return true
    }

    public var isChecking: Bool {
        if case .checking = self { return true }
        return false
    }

    /// 限流或重查失败时下一次允许手动重查的时间
    public var recheckAt: Date? {
        switch self {
        case .rateLimited(let until), .recheckFailed(let until): return until
        default: return nil
        }
    }

    /// 限流或重查失败冷却到期了（或运行中本机时钟被大幅回拨导致 until 远在未来）：可以手动重新检查
    public func canRecheck(now: Date) -> Bool {
        guard let until = recheckAt else { return false }
        return now >= until || until.timeIntervalSince(now) > AppUpdate.rateLimitMaximum
    }

    public var busy: Bool {
        switch self {
        case .preparing, .downloading, .installing: return true
        default: return false
        }
    }
}

/// 检查更新的纯状态机：统一维护 UI 状态、在途请求代次与需要持久化的时间戳，保证内存与 UserDefaults 同源
public struct AppUpdateMachine: Equatable, Sendable {
    public private(set) var status: UpdateStatus = .none
    public private(set) var lastAttempt: Date?
    public private(set) var rateLimitedUntil: Date?
    /// 暂时性失败后，下一次自动重试最早的时间；和失败次数一起存在本机设置里，重启（含桌面联动反复带起）后照样生效
    public private(set) var retryAt: Date?
    /// 这个 24 小时窗口里已经连续暂时性失败的次数；超过退避表长度就算这天查过了
    public private(set) var transientFailures = 0
    /// 已经查到、还没装的新版本；版本号存在本机设置里，重启后（当天不再重查）按钮还在
    public private(set) var known: UpdateOffer?
    public private(set) var checking = false
    public private(set) var generation = 0
    private var manualInFlight = false

    public init(lastAttempt: Date? = nil, rateLimitedUntil: Date? = nil, retryAt: Date? = nil, transientFailures: Int = 0,
                known: UpdateOffer? = nil) {
        self.lastAttempt = lastAttempt
        self.known = known
        self.rateLimitedUntil = rateLimitedUntil
        // 设置里读出来的次数不合理（负数、超出退避表）就当没有，按最保守的「从头退避」处理不会多发请求
        if (1...AppUpdate.transientBackoff.count).contains(transientFailures), retryAt != nil {
            self.retryAt = retryAt
            self.transientFailures = transientFailures
        }
    }

    /// 自动检查（启动、定时、重新打开开关）能不能现在发请求：满一天，且不在暂时性失败的退避期里
    private mutating func autoCheckDue(now: Date) -> Bool {
        guard AppUpdate.shouldCheck(lastAttempt: lastAttempt, now: now) else { return false }
        // 退避记录已经是一天前的（比如退避期间退出了 App，几天后才打开）：重新从头算次数
        if let retryAt, now.timeIntervalSince(retryAt) >= AppUpdate.checkInterval { clearRetry() }
        // 退避时间已到，或记下的时间远在未来（改过时钟，不当真）；失败次数保留，上限照算
        return AppUpdate.retryDue(retryAt: retryAt, now: now)
    }

    private mutating func clearRetry() {
        retryAt = nil
        transientFailures = 0
    }

    /// 启动或重新打开检查开关时：先显示已经查到的新版本；再清掉过期 / 异常的限流记录；已到自动检查周期（且不在退避期）就直接静默查询，
    /// 否则在还没有其他状态时恢复限流提示（不盖掉已查到的新版本）
    public mutating func start(enabled: Bool, now: Date) -> Int? {
        let validLimit = AppUpdate.restoredRateLimit(rateLimitedUntil, now: now)
        if validLimit == nil { rateLimitedUntil = nil }
        guard enabled, !status.busy else { return nil }
        if status == .none, let known { status = .available(known) }
        if !checking, autoCheckDue(now: now) {
            return beginFetch(manual: false)
        }
        if status == .none, let until = validLimit {
            status = .rateLimited(until: until)
        }
        return nil
    }

    public mutating func settingChanged(enabled: Bool, now: Date) -> (fetch: Int?, cancel: Bool) {
        if enabled {
            return (start(enabled: true, now: now), false)
        }
        let hadCheck = checking
        if checking {
            checking = false
            manualInFlight = false
            generation += 1
        }
        if !status.busy { status = .none }
        return (nil, hadCheck)
    }

    public mutating func timerTick(enabled: Bool, now: Date) -> Int? {
        let validLimit = AppUpdate.restoredRateLimit(rateLimitedUntil, now: now)
        if validLimit == nil { rateLimitedUntil = nil }
        guard enabled, !checking, !status.busy, autoCheckDue(now: now) else { return nil }
        return beginFetch(manual: false)
    }

    public mutating func recheck(enabled: Bool, now: Date) -> Int? {
        guard enabled, !checking, !status.busy, status.canRecheck(now: now) else { return nil }
        status = .checking
        return beginFetch(manual: true)
    }

    public mutating func finishFetch(generation: Int, outcome: AppUpdate.Outcome, enabled: Bool, now: Date) {
        guard generation == self.generation, checking else { return }
        let wasManual = manualInFlight
        checking = false
        manualInFlight = false
        guard enabled, !status.busy else { return }
        switch outcome {
        case .checked(let result):
            lastAttempt = now
            rateLimitedUntil = nil
            clearRetry()
            if case .available(let offer) = result {
                status = .available(offer)
                known = offer
            } else {
                status = .none
                known = nil
            }
        case .rateLimited(let until):
            lastAttempt = now
            clearRetry()
            if status.offer == nil {
                rateLimitedUntil = until
                status = .rateLimited(until: until)
            }
        case .failed:
            lastAttempt = now
            clearRetry()
            if wasManual {
                status = .recheckFailed(until: now.addingTimeInterval(AppUpdate.rateLimitMinimum))
            }
        case .offline:
            // 本机无网（如登录自启时 Wi-Fi 尚未就绪）：请求没发出去，不消耗 24 小时自动检查窗口，也不计重试次数
            if wasManual {
                status = .recheckFailed(until: now.addingTimeInterval(AppUpdate.rateLimitMinimum))
            }
        case .transient(let offer):
            // 跳转已确认有新版、只是 API 没答复：先把按钮显示出来（去发布页），重试时再补安装包信息
            if let offer, status.offer.map({ AppUpdate.isNewer(offer, than: $0) }) ?? true {
                status = .available(offer)
                known = offer
            } else if wasManual, status.offer == nil {
                status = .recheckFailed(until: now.addingTimeInterval(AppUpdate.rateLimitMinimum))
            }
            // 手动重查不动自动重试的记账；自动检查按退避重试，用完次数就算这天查过了
            guard !wasManual else { return }
            transientFailures += 1
            if transientFailures > AppUpdate.transientBackoff.count {
                lastAttempt = now
                clearRetry()
            } else {
                retryAt = now.addingTimeInterval(AppUpdate.transientBackoff[transientFailures - 1])
            }
        }
    }

    @discardableResult
    public mutating func beginDownload(_ offer: UpdateOffer) -> Bool {
        guard !status.busy else { return false }
        if checking {
            checking = false
            manualInFlight = false
            generation += 1
        }
        status = .downloading(offer)
        return true
    }

    /// 点了「更新」：先作废在途的后台检查，进入「确认最新版」状态（busy，后台检查和开关都不会改它）
    @discardableResult
    public mutating func beginPreparing(_ offer: UpdateOffer) -> Bool {
        guard !status.busy else { return false }
        if checking {
            checking = false
            manualInFlight = false
            generation += 1
        }
        status = .preparing(offer)
        return true
    }

    /// 点「更新」后的重查回来了：定下装哪一版。重查成功也算这天查过了（和手动重查一样记账）；手动重查不动自动重试的退避次数
    public mutating func finishPreparing(_ shown: UpdateOffer, fresh: AppUpdate.Outcome, now: Date) -> AppUpdate.InstallPlan? {
        guard case .preparing = status else { return nil }
        if case .checked = fresh {
            lastAttempt = now
            rateLimitedUntil = nil
            clearRetry()
        }
        let plan = AppUpdate.installPlan(shown: shown, fresh: fresh)
        switch plan {
        case .install(let offer):
            status = .downloading(offer)
            known = offer
        case .openPage(let offer):
            status = .available(offer)
            known = offer
        case .upToDate:
            status = .none
            known = nil
        }
        return plan
    }

    public mutating func beginInstalling(_ offer: UpdateOffer) {
        status = .installing(offer)
    }

    public mutating func failInstall(_ offer: UpdateOffer, reason: String) {
        status = .failed(offer, reason)
    }

    private mutating func beginFetch(manual: Bool) -> Int {
        checking = true
        manualInFlight = manual
        generation += 1
        return generation
    }
}
