import AppKit
import AVFoundation
import SwiftUI
import QuotaPetCore

/// QuotaPet --demo-panel：在单独的小窗口里循环演示正常模式的额度面板。
/// QuotaPet --record-panel-demo <文件.mp4>：把同一段演示录成视频后退出（只画自己的窗口，不需要屏幕录制权限）。
/// 界面用的是正常模式那套（OfficialPanelRoot、MenuBarLayout），读数全部合成：
/// 不建 OfficialMenuController，不运行任何 CLI，不联网，不读本机设置、日志或自定义图片，也不碰正在运行的 QuotaPet。
@MainActor
final class PanelDemo: ObservableObject {
    /// 剧本里的一步：Claude 五小时窗口走到多少，以及半小时前是多少（决定烧得快不快）
    struct Step: Equatable {
        var used: Double
        var halfHourAgo: Double?
    }
    static let calm = Step(used: 42, halfHourAgo: 40)
    static let steps = [Step(used: 53, halfHourAgo: 48), Step(used: 69, halfHourAgo: 52), Step(used: 79, halfHourAgo: 62),
                        Step(used: 96, halfHourAgo: 79), Step(used: 100, halfHourAgo: 88)]
    static let afterReset = Step(used: 2, halfHourAgo: nil)

    static let stageSize = CGSize(width: 420, height: 640)
    static let menuBarHeight: CGFloat = 30
    static let panelOrigin = CGPoint(x: 64, y: 38)
    /// 面板最高这么多，再高就在里面滚动
    static let panelLimit = stageSize.height - panelOrigin.y - 14

    let state = OfficialPanelState()
    let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
    let customPets = CustomPetStore(directory: nil)

    @Published private(set) var menuImage = NSImage()
    @Published private(set) var panelHeight: CGFloat = 420
    @Published private(set) var open = false
    @Published private(set) var cursor = CGPoint(x: 210, y: 420)
    @Published private(set) var pressed = false

    private let start = Date()
    /// 菜单栏的时钟：和面板里「几点重置」用同一个现在，不然会穿帮
    @Published private(set) var clock = ""
    private static let clockFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm"
        return format
    }()
    private var window: NSWindow?
    private var recorder: PanelDemoRecorder?

    init(language: Language?) {
        settings.language = language
        // README 和官网同款：猫耳、极客、棱镜礼装
        settings.selectOfficialPet(.antigravity)
        settings.selectOfficialPet(OfficialPetChoice(rawValue: PetStyle.geek.rawValue)!)
        settings.selectOfficialPet(OfficialPetChoice(rawValue: PetStyle.neko.rawValue)!)
        state.maxHeight = Self.panelLimit
        state.onHeightChange = { [weak self] height in
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.32)) { self?.panelHeight = height } }
        }
        state.reading = Self.agy(now: start)
        let week = start.addingTimeInterval(633_600)
        state.codexResets = CodexResetState(cached: CodexResetCredits(availableCount: 2, expirations: [week, week.addingTimeInterval(432_000)],
                                                                      checkedAt: start.addingTimeInterval(-60)), now: start)
        apply(Self.calm)
    }

    /// 合成的 Claude 读数
    static func claude(_ step: Step, reset: Date, week: Date, now: Date) -> UsageSnapshot {
        func reading(_ used: Double, ago: TimeInterval) -> ClaudeUsageReading {
            ClaudeUsageReading(status: .available, windows: [
                .init(kind: .session, usedPercent: used, resetsAt: reset),
                .init(kind: .week, usedPercent: 13, resetsAt: week),
            ], checkedAt: now.addingTimeInterval(-ago))
        }
        var history: [ClaudeUsageReading] = []
        if let before = step.halfHourAgo { history.append(reading(before, ago: 1800)) }
        return reading(step.used, ago: 5).snapshot(now: now, history: history)
    }

    /// 合成的 agy 读数：剩余取整数，免得「已用」和「剩余」各自进位后加起来是 101%
    static func agy(now: Date) -> AgyQuotaReading {
        let sample = OfficialPreviews.sampleReading(now: now)
        let windows = sample.windows.map {
            AgyQuotaReading.Window(group: $0.group, window: $0.window, remainingPercent: $0.remainingPercent.rounded(.down), resetsAt: $0.resetsAt)
        }
        return AgyQuotaReading(status: sample.status, remainingPercent: sample.remainingPercent, groupName: sample.groupName,
                               checkedAt: now, message: "", groupTitle: sample.groupTitle, windowTitle: sample.windowTitle,
                               resetsAt: sample.resetsAt, windows: windows)
    }

    private func apply(_ step: Step) {
        let now = Date()
        // 用完前那个窗口还剩 2 小时 40 分，重置后是新的 5 小时；每周的 5 天 19 小时后重置
        let untilReset: TimeInterval = step == Self.afterReset ? 18000 : 9600
        let reset = start.addingTimeInterval(untilReset)
        let week = start.addingTimeInterval(500_400)
        let codex = OfficialPreviews.sampleUsage(now: now).filter { $0.provider == .codex }
        state.usage = codex + [Self.claude(step, reset: reset, week: week, now: now)]
        updateMenuBar()
    }

    private func select(_ entry: OfficialQuotaEntry) {
        settings.selectOfficialEntry(entry, manually: false)
        state.activeEntries = [entry]
        updateMenuBar()
    }

    /// 菜单栏那一小块：和 OfficialMenuController.updateImage 同一套排版和颜色
    private func updateMenuBar() {
        let now = Date(), choice = settings.officialPetChoice, entry = choice.entry
        clock = Self.clockFormat.string(from: now)
        let snapshot = state.usage.first { $0.provider == (entry == .claude ? .claude : .codex) }
        let mood = OfficialOverviewView.artMood(entry: entry, snapshot: entry == .antigravity ? nil : snapshot,
                                                agyReading: state.reading, agyHistory: [], refreshing: false, now: now)
        let text: String?, level: Double
        if entry == .antigravity {
            let used = AgyQuotaPresentation(reading: state.reading, now: now).primaryUsedPercent
            (text, level) = (MenuBarPercent.text(usedPercent: used), used ?? 0)
        } else {
            let made = MenuBarText.make(snapshot, mode: .session, now: now)
            (text, level) = (made.text, made.level)
        }
        var color: NSColor?
        if (75..<100).contains(level) { color = level >= 90 ? .systemRed : .systemOrange }
        menuImage = MenuBarLayout.image(pet: Self.artwork(choice.file(mood: mood, panel: false), points: 22),
                                        text: text, color: color, width: MenuBarLayout.width(mode: .session))
    }

    private static func artwork(_ requested: String, points: CGFloat) -> NSImage {
        let file = OfficialPetChoice.resolved(requested, exists: OfficialMenuController.artExists)
        let image = PaintedArt.root.flatMap { NSImage(contentsOf: $0.appendingPathComponent(file)) }
            ?? NSImage(systemSymbolName: "pawprint", accessibilityDescription: nil)!
        image.size = NSSize(width: points, height: points)
        return image
    }

    // MARK: - 播放

    /// 打开窗口开始演示。recordingTo 有值时录一遍就退出，否则一直循环到用户关掉窗口
    func run(recordingTo url: URL?) {
        OfficialTabs.rendersOffscreen = url != nil  // 系统玻璃效果离屏画不出来，录制时用普通样式
        let host = NSHostingView(rootView: PanelDemoStage(demo: self))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: Self.stageSize)
        let window = NSWindow(contentRect: host.frame, styleMask: url == nil ? [.titled, .closable] : [.borderless],
                              backing: .buffered, defer: false)
        window.title = tr("QuotaPet 演示（假数据）", "QuotaPet demo (sample data)")
        window.appearance = host.appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        if url == nil {
            NSApp.activate()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
        }
        Task { @MainActor in
            await wait(1)  // 等 SwiftUI 量好面板高度
            guard let url else {
                while true { await play() }
            }
            do {
                let recorder = try PanelDemoRecorder(url: url, view: host)
                self.recorder = recorder
                recorder.start()
                await play()
                try await recorder.finish()
                print("演示视频已写入 \(url.lastPathComponent)（\(recorder.frames) 帧）")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("录制失败：\(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    private func click(_ point: CGPoint, _ action: () -> Void) async {
        withAnimation(.easeInOut(duration: 0.55)) { cursor = point }
        await wait(0.7)
        withAnimation(.easeOut(duration: 0.09)) { pressed = true }
        await wait(0.12)
        withAnimation(.easeOut(duration: 0.12)) { pressed = false }
        action()
    }

    /// 切换条上第几格的中心
    static func tab(_ index: Int) -> CGPoint {
        let x = panelOrigin.x + 66 + CGFloat(index) * 104
        return CGPoint(x: x, y: panelOrigin.y + 142)
    }

    private func play() async {
        withAnimation(.easeOut(duration: 0.2)) { open = false }
        select(.claude)
        apply(Self.calm)
        withAnimation(.easeInOut(duration: 0.5)) { cursor = CGPoint(x: 210, y: 420) }
        await wait(1)
        await click(CGPoint(x: 246, y: Self.menuBarHeight / 2 + 3)) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { open = true }
        }
        await wait(0.7)
        withAnimation(.easeInOut(duration: 0.6)) { cursor = CGPoint(x: 392, y: 470) }
        await wait(1.2)
        for step in Self.steps {
            apply(step)
            await wait(step.used >= 96 ? 2.2 : 1.7)
        }
        apply(Self.afterReset)
        await wait(2.2)
        await click(Self.tab(1)) { select(.codex) }
        await wait(2.6)
        await click(Self.tab(2)) { select(.antigravity) }
        await wait(2.8)
        await click(Self.tab(0)) { select(.claude) }
        await wait(1.6)
    }
}

/// 演示的画面：一条菜单栏、一块面板、一个鼠标指针
private struct PanelDemoStage: View {
    @ObservedObject var demo: PanelDemo

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 1, green: 0.88, blue: 0.3), Color(red: 1, green: 0.74, blue: 0.36)],
                           startPoint: .top, endPoint: .bottom)
            HStack(spacing: 14) {
                Spacer()
                Image(nsImage: demo.menuImage)
                    .padding(.horizontal, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(demo.open ? 0.12 : 0)))
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                Text(verbatim: demo.clock).monospacedDigit()
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.trailing, 14)
            .frame(width: PanelDemo.stageSize.width, height: PanelDemo.menuBarHeight)
            .background(Color.white.opacity(0.78))

            panel
                .frame(width: 340, height: demo.panelHeight)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                .scaleEffect(demo.open ? 1 : 0.94, anchor: .top)
                .opacity(demo.open ? 1 : 0)
                .offset(x: PanelDemo.panelOrigin.x, y: PanelDemo.panelOrigin.y)

            Image(nsImage: NSCursor.arrow.image)
                .scaleEffect(demo.pressed ? 0.82 : 1, anchor: .topLeading)
                .offset(x: demo.cursor.x - NSCursor.arrow.hotSpot.x, y: demo.cursor.y - NSCursor.arrow.hotSpot.y)
                .allowsHitTesting(false)
        }
        .frame(width: PanelDemo.stageSize.width, height: PanelDemo.stageSize.height)
        .clipped()
    }

    private var panel: some View {
        OfficialPanelRoot(state: demo.state, settings: demo.settings, customPets: demo.customPets,
                          artwork: OfficialPreviews.artwork,
                          pokeArtwork: { _, _ in nil },
                          stateArt: OfficialPreviews.stateArt,
                          canOpenAntigravity: true,
                          onSelect: { _ in }, onOpenOfficial: { _ in }, onOpenAntigravity: {}, onShellSetup: {},
                          onRefresh: { _ in },
                          onHeight: { [weak state = demo.state] height in state?.measure(height) },
                          onQuit: {})
            .allowsHitTesting(false)  // 只看不点，免得点出真的网页或设置
    }
}

/// 把一个视图按真实时间录成 H.264，2 倍像素。只画传进来的这个视图，屏幕上别的东西录不进去
@MainActor
private final class PanelDemoRecorder {
    private let view: NSView
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let width: Int, height: Int
    private var timer: Timer?
    private var began: CFTimeInterval = 0
    private(set) var frames = 0

    init(url: URL, view: NSView) throws {
        self.view = view
        width = Int(view.bounds.width) * 2
        height = Int(view.bounds.height) * 2
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000],
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
    }

    func start() {
        began = CACurrentMediaTime()
        capture()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.capture() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func capture() {
        guard input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        let time = CMTime(seconds: CACurrentMediaTime() - began, preferredTimescale: 600)
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made, let image = rep.cgImage else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if adaptor.append(buffer, withPresentationTime: time) { frames += 1 }
    }

    func finish() async throws {
        timer?.invalidate()
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
