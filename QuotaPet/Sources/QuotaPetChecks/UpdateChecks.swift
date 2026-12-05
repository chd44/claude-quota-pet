import Foundation
import QuotaPetCore
import QuotaPetLegacy

/// 检查新版本：版本号比较、解析 GitHub 回复、地址只认这个仓库、一天最多查一次。全用合成数据，不联网
func checkAppUpdate() {
    // 版本号
    func v(_ text: String) -> AppVersion? { AppVersion(text) }
    check(v("0.4.10")! > v("0.4.9")! && v("v0.4.5")! > v("0.4.4")! && v("0.4")! == v("0.4.0")!, "版本号按数字逐段比较，v 前缀可有可无")
    check(v("0.5.0-beta") == nil && v("") == nil && v("0..1") == nil && v("1.٣") == nil && v("1.2.3.4.5") == nil,
          "只认纯数字版本号（预发布、空段、非 ASCII 数字都不认）")

    // 一天最多查一次（失败也算一次）；时钟往回拨了也重新查
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    check(AppUpdate.shouldCheck(lastAttempt: nil, now: now), "第一次启动就查")
    check(!AppUpdate.shouldCheck(lastAttempt: now.addingTimeInterval(-3600), now: now), "一小时前查过：不查")
    check(AppUpdate.shouldCheck(lastAttempt: now.addingTimeInterval(-86400), now: now), "满一天：再查")
    check(AppUpdate.shouldCheck(lastAttempt: now.addingTimeInterval(3600), now: now), "上次时间在未来（改过时钟）：重新查")

    // 解析 releases/latest
    let repo = AppUpdate.repository
    let digest = String(repeating: "ab", count: 32)
    func release(tag: String = "v0.4.5", page: String? = nil, asset: String? = nil, name: String? = nil,
                 digest: String?? = .some("sha256:" + String(repeating: "ab", count: 32)), size: Int = 1000,
                 draft: Bool = false, prerelease: Bool = false) -> Data {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let assetName = name ?? "QuotaPet-\(version).zip"
        var assetJSON: [String: Any] = ["name": assetName, "size": size,
                                        "browser_download_url": asset ?? "https://github.com/\(repo)/releases/download/\(tag)/\(assetName)"]
        if let digest = digest { assetJSON["digest"] = digest }
        let json: [String: Any] = ["tag_name": tag, "html_url": page ?? "https://github.com/\(repo)/releases/tag/\(tag)",
                                   "draft": draft, "prerelease": prerelease, "assets": [assetJSON]]
        return try! JSONSerialization.data(withJSONObject: json)
    }
    func offer(_ data: Data, current: String = "0.4.4") -> UpdateOffer? {
        if case .available(let offer)? = AppUpdate.parse(data, current: current) { return offer }
        return nil
    }

    let good = offer(release())
    check(good?.version == "0.4.5" && good?.download?.sha256 == digest && good?.download?.size == 1000
          && good?.download?.url.absoluteString == "https://github.com/\(repo)/releases/download/v0.4.5/QuotaPet-0.4.5.zip",
          "新版本：带安装包地址、指纹和大小")
    check(AppUpdate.parse(release(tag: "v0.4.4"), current: "0.4.4") == .upToDate, "同一版本：已是最新")
    check(AppUpdate.parse(release(tag: "v0.4.3"), current: "0.4.4") == .upToDate, "更旧的版本：不提示")
    check(AppUpdate.parse(release(draft: true), current: "0.4.4") == .upToDate
          && AppUpdate.parse(release(prerelease: true), current: "0.4.4") == .upToDate, "草稿和预发布不算")
    check(AppUpdate.parse(release(tag: "v0.5.0-beta"), current: "0.4.4") == nil, "版本号不是纯数字：当作没查到")
    check(AppUpdate.parse(Data("not json".utf8), current: "0.4.4") == nil, "读不懂的回复：当作没查到")
    check(AppUpdate.parse(release(page: "https://evil.example/\(repo)/releases/tag/v0.4.5"), current: "0.4.4") == nil,
          "发布页不在 github.com 这个仓库：不认")

    // 缺任何一样就只能手动下载（download 为 nil），不自动安装
    check(offer(release(digest: .some(nil)))?.download == nil, "没有 SHA-256 指纹：不自动安装")
    check(offer(release(digest: "md5:abc"))?.download == nil && offer(release(digest: "sha256:xyz"))?.download == nil, "指纹格式不对：不自动安装")
    check(offer(release(asset: "https://evil.example/QuotaPet-0.4.5.zip"))?.download == nil, "安装包不在 github.com：不自动安装")
    check(offer(release(asset: "https://github.com/someone/fork/releases/download/v0.4.5/QuotaPet-0.4.5.zip"))?.download == nil,
          "安装包在别的仓库：不自动安装")
    check(offer(release(name: "QuotaPet-0.4.5.dmg"))?.download == nil, "没有这个版本的 zip：不自动安装")
    check(offer(release(size: 0))?.download == nil, "大小不对：不自动安装")
    check(AppUpdate.isReleasePage(URL(string: "HTTPS://GITHUB.COM/\(repo)/releases/tag/v0.4.5")!)
          && !AppUpdate.isReleasePage(URL(string: "https://github.com/\(repo)/releases/../../someone/evil")!),
          "发布页地址忽略主机大小写，拒绝路径穿越")
    check(AppUpdate.isReleaseAsset(URL(string: "HTTPS://GITHUB.COM/\(repo)/releases/download/v0.4.5/QuotaPet-0.4.5.zip")!,
                                   tag: "v0.4.5", name: "QuotaPet-0.4.5.zip")
          && !AppUpdate.isReleaseAsset(URL(string: "https://github.com/\(repo)/releases/download/v0.4.5/../v0.4.4/QuotaPet-0.4.5.zip")!,
                                       tag: "v0.4.5", name: "QuotaPet-0.4.5.zip"),
          "安装包地址忽略主机大小写，拒绝路径穿越")

    // 下载跳转只跟到 GitHub 的主机
    check(AppUpdate.allowsRedirect(to: URL(string: "https://release-assets.githubusercontent.com/x")!)
          && AppUpdate.allowsRedirect(to: URL(string: "https://objects.githubusercontent.com/x")!), "跳到 GitHub 的文件服务器：可以")
    check(!AppUpdate.allowsRedirect(to: URL(string: "http://objects.githubusercontent.com/x")!)
          && !AppUpdate.allowsRedirect(to: URL(string: "https://githubusercontent.com.evil.example/x")!)
          && !AppUpdate.allowsRedirect(to: URL(string: "https://evil.example/x")!), "http、仿冒的主机：不跟")
    check(AppUpdate.latestReleaseURL.absoluteString == "https://api.github.com/repos/\(repo)/releases/latest",
          "只问这个仓库的最新正式版")

    // 按 HTTP 状态和回复头分类：只有回复头明确说限流才提示，重查时间来自回复头并夹在合理范围内
    func classify(_ status: Int, _ headers: [String: String], body: Data? = nil) -> AppUpdate.Outcome {
        AppUpdate.classify(status: status, header: { headers[$0] }, body: body, current: "0.4.4", now: now)
    }
    let resetIn40 = String(Int(now.timeIntervalSince1970) + 40 * 60)
    check(classify(200, [:], body: release()) == .checked(.available(good!)) && classify(200, [:], body: release(tag: "v0.4.4")) == .checked(.upToDate),
          "200：照常解析")
    check(classify(200, [:], body: Data("x".utf8)) == .failed, "200 但读不懂：当作没查到，不提示")
    check(classify(403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": resetIn40]) == .rateLimited(until: now.addingTimeInterval(40 * 60)),
          "403 且匿名额度用完：限流，按 GitHub 给的恢复时间重查")
    check(classify(429, ["retry-after": "120"]) == .rateLimited(until: now.addingTimeInterval(120)), "429 带 retry-after：按它给的秒数")
    check(classify(403, [:]) == .failed && classify(403, ["x-ratelimit-remaining": "12"]) == .failed && classify(500, ["retry-after": "60"]) == .failed,
          "回复头没说限流的 403、服务器错误：不当作限流")
    check(classify(403, ["x-ratelimit-remaining": "0"]) == .rateLimited(until: now.addingTimeInterval(AppUpdate.rateLimitFallback)),
          "没给恢复时间：按 1 小时")
    check(classify(403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": String(Int(now.timeIntervalSince1970) - 600)])
          == .rateLimited(until: now.addingTimeInterval(AppUpdate.rateLimitFallback))
          && classify(403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": String(Int(now.timeIntervalSince1970) + 86400)])
          == .rateLimited(until: now.addingTimeInterval(AppUpdate.rateLimitFallback)),
          "恢复时间已过去或远在未来（本机时钟不准）：按 1 小时，按钮不会一直锁着")
    check(classify(429, ["retry-after": "0"]) == .rateLimited(until: now.addingTimeInterval(AppUpdate.rateLimitMinimum)),
          "让马上重试时也至少隔一分钟")
    // 次级限流、HTTP-date Retry-After、非法数值、服务端 Date 头抵消本机时钟误差
    check(classify(429, [:]) == .rateLimited(until: now.addingTimeInterval(AppUpdate.rateLimitFallback))
          && classify(429, ["x-ratelimit-remaining": "58"]) == .rateLimited(until: now.addingTimeInterval(AppUpdate.rateLimitFallback)),
          "429 本身就是限流（即使没有 retry-after 且剩余额度非 0，如次级限流）")
    let secondaryBody = Data(#"{"message":"You have exceeded a secondary rate limit. Please wait a few minutes before you try again."}"#.utf8)
    let forbiddenBody = Data(#"{"message":"Forbidden"}"#.utf8)
    let htmlProxyBody = Data("<html>403 Forbidden by corporate proxy - rate limit</html>".utf8)
    check(classify(403, ["x-ratelimit-remaining": "55"], body: secondaryBody) == .rateLimited(until: now.addingTimeInterval(AppUpdate.rateLimitFallback)),
          "403 且 GitHub JSON 写明 secondary rate limit：算限流")
    check(classify(403, ["x-ratelimit-remaining": "55"], body: forbiddenBody) == .failed
          && classify(403, [:], body: htmlProxyBody) == .failed,
          "普通 403 JSON 或代理 HTML 403 页不误判为限流")
    let httpDateFormatter = DateFormatter()
    httpDateFormatter.locale = Locale(identifier: "en_US_POSIX")
    httpDateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
    httpDateFormatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    let serverNow = now.addingTimeInterval(-50 * 60)  // 本机表比真实时间快 50 分钟
    let serverDateHeader = httpDateFormatter.string(from: serverNow)
    let serverReset = String(Int(serverNow.timeIntervalSince1970) + 40 * 60)  // 真实 40 分钟后恢复（比本机 now 早 10 分钟）
    check(classify(403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": serverReset, "date": serverDateHeader])
          == .rateLimited(until: now.addingTimeInterval(40 * 60)),
          "本机时钟比服务端快 50 分钟时，用回复头 Date 抵消误差，仍按真实 40 分钟后重查")
    let retryDateHeader = httpDateFormatter.string(from: serverNow.addingTimeInterval(15 * 60))
    check(classify(429, ["retry-after": retryDateHeader, "date": serverDateHeader])
          == .rateLimited(until: now.addingTimeInterval(15 * 60)),
          "Retry-After 为 HTTP-date 格式时按服务端时间差计算")
    check(classify(403, ["x-ratelimit-remaining": "0", "retry-after": "NaN", "x-ratelimit-reset": resetIn40])
          == .rateLimited(until: now.addingTimeInterval(40 * 60))
          && classify(403, ["x-ratelimit-remaining": "0", "retry-after": "-10", "x-ratelimit-reset": resetIn40])
          == .rateLimited(until: now.addingTimeInterval(40 * 60)),
          "Retry-After 为 NaN 或负数时不顶掉有效的 x-ratelimit-reset")
    check(classify(403, ["retry-after": "NaN"]) == .failed && classify(403, ["retry-after": "-5"]) == .failed,
          "只有无效 Retry-After 的 403 不算限流")
    // 重启后接着显示限流提示：最近一天内、不远于最晚重查时间的才认
    check(AppUpdate.restoredRateLimit(now.addingTimeInterval(1800), now: now) == now.addingTimeInterval(1800)
          && AppUpdate.restoredRateLimit(now.addingTimeInterval(-1800), now: now) == now.addingTimeInterval(-1800),
          "重启后：没到期的接着倒计时，到期的直接给「重新检查」")
    check(AppUpdate.restoredRateLimit(nil, now: now) == nil && AppUpdate.restoredRateLimit(now.addingTimeInterval(-86400), now: now) == nil
          && AppUpdate.restoredRateLimit(now.addingTimeInterval(86400), now: now) == nil, "一天前的、远在未来的限流记录：不恢复")

    // 状态
    let sample = UpdateOffer(version: "0.4.5", pageURL: AppUpdate.releasesPage, download: nil)
    check(UpdateStatus.downloading(sample).busy && UpdateStatus.installing(sample).busy && !UpdateStatus.available(sample).busy
          && UpdateStatus.none.offer == nil && UpdateStatus.failed(sample, "x").offer == sample, "更新状态：下载、安装中算忙")
    let limited = UpdateStatus.rateLimited(until: now)
    check(limited.isVisible && limited.offer == nil && !limited.busy && !UpdateStatus.none.isVisible, "限流：面板和菜单显示提示，但没有可安装的版本")
    check(!limited.canRecheck(now: now.addingTimeInterval(-1)) && limited.canRecheck(now: now) && !UpdateStatus.available(sample).canRecheck(now: now),
          "限流到期前不能重查，到期后能；别的状态不出重查按钮")
    check(UpdateStatus.rateLimited(until: now.addingTimeInterval(3 * 3600)).canRecheck(now: now),
          "运行中系统时钟大幅回拨导致 until 超过 2 小时后，不把按钮锁死")
    check(UpdateStatus.checking.isVisible && UpdateStatus.checking.isChecking && !UpdateStatus.checking.busy
          && UpdateStatus.checking.offer == nil && !UpdateStatus.checking.canRecheck(now: now),
          "手动检查中：可见、不算安装忙、不能连点")
    let failedRecheck = UpdateStatus.recheckFailed(until: now.addingTimeInterval(60))
    check(failedRecheck.isVisible && !failedRecheck.busy && failedRecheck.recheckAt == now.addingTimeInterval(60)
          && !failedRecheck.canRecheck(now: now) && failedRecheck.canRecheck(now: now.addingTimeInterval(60))
          && UpdateStatus.recheckFailed(until: now.addingTimeInterval(3 * 3600)).canRecheck(now: now),
          "手动重查非限流失败：独立状态，冷却到期或时钟大幅回拨后可再试")

    // 两段式检查第一步：解析 releases/latest 的 302 跳转（不消耗 api.github.com 额度）
    check(AppUpdate.classifyRedirect(status: 302, location: "https://github.com/\(repo)/releases/tag/v0.4.4", current: "0.4.4") == .upToDate
          && AppUpdate.classifyRedirect(status: 302, location: "https://github.com/\(repo)/releases/tag/v0.4.3", current: "0.4.4") == .upToDate,
          "跳转指向当前或更旧版本：直接判已是最新，不用再问 API")
    check(AppUpdate.classifyRedirect(status: 302, location: "/\(repo)/releases/tag/v0.4.5", current: "0.4.4")
          == .newer(version: "0.4.5", pageURL: URL(string: "https://github.com/\(repo)/releases/tag/v0.4.5")!),
          "跳转指向新版（含相对路径）：识别出新版本号和发布页地址")
    check(AppUpdate.classifyRedirect(status: 302, location: "https://github.com/\(repo)/releases/tag/v0.5.0-beta", current: "0.4.4") == .inconclusive
          && AppUpdate.classifyRedirect(status: 302, location: "https://evil.example/\(repo)/releases/tag/v0.4.5", current: "0.4.4") == .inconclusive
          && AppUpdate.classifyRedirect(status: 302, location: "https://github.com/\(repo)/releases/tag/v0.4.5/extra", current: "0.4.4") == .inconclusive
          && AppUpdate.classifyRedirect(status: 200, location: "https://github.com/\(repo)/releases/tag/v0.4.5", current: "0.4.4") == .inconclusive
          && AppUpdate.classifyRedirect(status: 302, location: nil, current: "0.4.4") == .inconclusive,
          "预发布、外域、多段路径、非 3xx 或缺 Location：判未决并回退走 API")

    // 界面显示的可重查时刻向上取整到整分钟
    let exactMinute = Date(timeIntervalSince1970: 1_800_000_000)  // 正好整分（可被 60 整除：1800000000 % 60 == 40，下面构造整分）
    let onMinute = Date(timeIntervalSince1970: floor(exactMinute.timeIntervalSince1970 / 60) * 60)
    check(AppUpdate.displayClockDate(for: onMinute) == onMinute
          && AppUpdate.displayClockDate(for: onMinute.addingTimeInterval(1)) == onMinute.addingTimeInterval(60)
          && AppUpdate.displayClockDate(for: onMinute.addingTimeInterval(45)) == onMinute.addingTimeInterval(60),
          "可重查时刻有余秒时向上取整到下一分钟，避免时间已过但按钮仍灰")

    // 纯状态机 AppUpdateMachine：启动、无网不锁一天、限流恢复与跨天不闪烁、手动重查转圈与失败不误导、开关取消与代次丢弃
    do {
        var machine = AppUpdateMachine()
        let g1 = machine.start(enabled: true, now: now)
        check(g1 == 1 && machine.checking && machine.status == .none, "首次启动静默发起自动检查")
        if let g1 { machine.finishFetch(generation: g1, outcome: .offline, enabled: true, now: now.addingTimeInterval(1)) }
        check(!machine.checking && machine.lastAttempt == nil && machine.status == .none,
              "开机瞬间无网返回 offline：不写死 lastAttempt，不锁死 24 小时")
        let g2 = machine.timerTick(enabled: true, now: now.addingTimeInterval(3600))
        check(g2 == 2 && machine.checking, "一小时后恢复联网：定时器重新触发检查")
        let limitUntil = now.addingTimeInterval(3600 + 40 * 60)
        if let g2 { machine.finishFetch(generation: g2, outcome: .rateLimited(until: limitUntil), enabled: true, now: now.addingTimeInterval(3601)) }
        check(machine.status == .rateLimited(until: limitUntil) && machine.rateLimitedUntil == limitUntil
              && machine.lastAttempt == now.addingTimeInterval(3601),
              "自动检查遇限流：同步写入 UI 状态、rateLimitedUntil 与 lastAttempt")

        // 限流期内重启：恢复提示、不发自动请求
        var restarted = AppUpdateMachine(lastAttempt: machine.lastAttempt, rateLimitedUntil: machine.rateLimitedUntil)
        check(restarted.start(enabled: true, now: now.addingTimeInterval(3600 + 10 * 60)) == nil
              && restarted.status == .rateLimited(until: limitUntil),
              "限流期内重启：接着显示限流条，不重发请求")

        // 满一天后重启（距 limitUntil 未满 24h，但距 lastAttempt 已满 24h）：直接自动查，不先闪旧限流条
        var nextDay = AppUpdateMachine(lastAttempt: now, rateLimitedUntil: now.addingTimeInterval(3600))
        let gNext = nextDay.start(enabled: true, now: now.addingTimeInterval(86400 + 1800))
        check(gNext != nil && nextDay.checking && nextDay.status == .none,
              "跨天重启已到自动检查周期：直接静默查询，不先闪现昨天的限流条")

        // 过期或远在未来的限流持久化记录启动时顺手清理
        var stale = AppUpdateMachine(lastAttempt: now, rateLimitedUntil: now.addingTimeInterval(-90000))
        _ = stale.start(enabled: true, now: now.addingTimeInterval(100))
        check(stale.rateLimitedUntil == nil && stale.status == .none, "超过一天的限流记录启动时清理")

        // 手动重查：点击进 checking（转圈）且不脏写 rateLimitedUntil；连点被拦；断网/失败切 recheckFailed 而不是假限流
        let readyTime = limitUntil.addingTimeInterval(5)
        let gManual1 = restarted.recheck(enabled: true, now: readyTime)
        check(gManual1 != nil && restarted.status == .checking && restarted.rateLimitedUntil == limitUntil
              && restarted.recheck(enabled: true, now: readyTime) == nil,
              "点击重新检查：先切 checking（转圈）、不提前脏写持久化，期间防连点")
        if let gManual1 { restarted.finishFetch(generation: gManual1, outcome: .offline, enabled: true, now: readyTime.addingTimeInterval(2)) }
        check(restarted.status == .recheckFailed(until: readyTime.addingTimeInterval(2 + AppUpdate.rateLimitMinimum))
              && restarted.rateLimitedUntil == limitUntil && restarted.lastAttempt == machine.lastAttempt,
              "手动重查断网：切到独立的 recheckFailed（冷却 1 分钟），不冒充 GitHub 限流也不推迟自动检查")

        // 冷却过后再次重查并查到新版：清掉限流记录，切到 available
        let afterCooldown = readyTime.addingTimeInterval(2 + AppUpdate.rateLimitMinimum)
        let gManual2 = restarted.recheck(enabled: true, now: afterCooldown)
        check(gManual2 != nil && restarted.status == .checking, "重查失败冷却结束后可再次点击重新检查")
        if let gManual2 { restarted.finishFetch(generation: gManual2, outcome: .checked(.available(sample)), enabled: true, now: afterCooldown.addingTimeInterval(1)) }
        check(restarted.status == .available(sample) && restarted.rateLimitedUntil == nil,
              "手动重查查到新版：显示新版本并清空限流记录")

        // 检查中关掉再打开开关：旧请求作废，迟到回调不覆盖当前状态
        var toggle = AppUpdateMachine()
        let gOld = toggle.start(enabled: true, now: now)
        let off = toggle.settingChanged(enabled: false, now: now.addingTimeInterval(2))
        check(gOld != nil && off.cancel && off.fetch == nil && !toggle.checking && toggle.status == .none, "检查中关开关：取消在途请求并清空状态")
        if let gOld { toggle.finishFetch(generation: gOld, outcome: .rateLimited(until: now.addingTimeInterval(3600)), enabled: true, now: now.addingTimeInterval(5)) }
        check(toggle.status == .none && toggle.rateLimitedUntil == nil, "已取消旧请求的迟到结果按代次丢弃")

        // 已有安装失败的 offer 时后台遇到限流：不覆盖 UI，也不写脏 rateLimitedUntil
        var failedInstall = AppUpdateMachine(lastAttempt: now.addingTimeInterval(-90000))
        _ = failedInstall.beginDownload(sample)
        failedInstall.failInstall(sample, reason: "下载失败")
        let gBg = failedInstall.timerTick(enabled: true, now: now)
        if let gBg { failedInstall.finishFetch(generation: gBg, outcome: .rateLimited(until: now.addingTimeInterval(3600)), enabled: true, now: now.addingTimeInterval(2)) }
        check(gBg != nil && failedInstall.status == .failed(sample, "下载失败") && failedInstall.rateLimitedUntil == nil,
              "已知有新版（含安装失败）时遇限流：不覆盖提示，也不往设置里写限流时间")

        // 下载中关闭开关不抹掉进度；开始下载会作废正在进行的后台检查
        var installing = AppUpdateMachine(lastAttempt: now.addingTimeInterval(-90000))
        let gPre = installing.timerTick(enabled: true, now: now)
        check(gPre != nil && installing.beginDownload(sample) && !installing.checking && installing.status == .downloading(sample),
              "开始下载作废在途检查")
        let offWhileBusy = installing.settingChanged(enabled: false, now: now.addingTimeInterval(1))
        check(!offWhileBusy.cancel && installing.status == .downloading(sample), "下载中关闭检查开关不打断当前安装")
        if let gPre { installing.finishFetch(generation: gPre, outcome: .checked(.upToDate), enabled: true, now: now.addingTimeInterval(2)) }
        check(installing.status == .downloading(sample), "被下载作废的旧检查结果不会覆盖下载状态")
    }
}

/// Claude 没读到额度时，面板标题像 agy 一样说原因；读到了（哪怕过期）不说
func checkClaudeProblem() {
    check(ClaudeUsageReading(status: .unavailable).problem == "额度未知 · 没找到 Claude Code 命令行", "没找到命令行：标题说出来")
    check(ClaudeUsageReading(status: .signInRequired).problem == "额度未知 · 请先登录 Claude Code 命令行", "没登录：标题说出来")
    check(ClaudeUsageReading(status: .confirmationRequired).problem?.contains("确认") == true
          && ClaudeUsageReading(status: .unknown).problem?.hasPrefix("额度未知") == true, "其他读不到的情况也说额度未知")
    check(ClaudeUsageReading(status: .available, checkedAt: Date(timeIntervalSince1970: 0)).problem == nil, "读到过（哪怕已过期）：标题不说失败原因")
    let missing = ClaudeUsageReading(status: .unavailable, message: "装好 Claude Code 后在终端运行一次 claude")
    check(missing.snapshot(now: Date()).notes == [missing.message] && !missing.snapshot(now: Date()).hasData, "卡片里照样显示怎么办")
}
