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
