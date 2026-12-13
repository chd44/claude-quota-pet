import AppKit
import SwiftUI
import XCTest
@testable import QuotaPet
@testable import QuotaPetCore

/// 悬停预览的进出：用合成的鼠标移动事件走一遍「头像 → 卡片 → 离开」
@MainActor
final class PetPreviewHoverTests: XCTestCase {
    private var window: PreviewTestWindow!
    private var host: NSHostingView<AnyView>!
    private var entered = false
    /// 预览卡片要过图的形象（头像只要 .normal，其余状态只有预览会要）
    private var previewed: Set<String> = []

    override func setUp() async throws {
        _ = NSApplication.shared
        let suite = "PetPreviewHoverTests-\(UUID().uuidString)"
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), allowsSystemActions: false)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let view = OfficialSettingsView(settings: settings, customPets: CustomPetStore(directory: nil),
                                        stateArt: { [weak self] choice, state in
                                            if state != .normal { self?.previewed.insert(choice.rawValue) }
                                            return NSImage(size: NSSize(width: 96, height: 96))
                                        }, family: .claude, onBack: {})
        host = NSHostingView(rootView: AnyView(view.frame(width: 340)))
        let size = host.fittingSize
        window = PreviewTestWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        exposeAccessibility(true)
        await wait(0.3)
    }

    override func tearDown() async throws {
        exposeAccessibility(false)
        window.close()
    }

    /// SwiftUI 只在有读屏在用时才生成读屏节点。一开始就打开，免得切换时多等、错过「快速划过」的时机
    private func exposeAccessibility(_ on: Bool) {
        NSApp.accessibilitySetValue(on, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
    }

    /// 让出主线程，界面和延时任务才会往前走
    private func wait(_ seconds: TimeInterval) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// x、y 从面板左上角算
    private func move(_ x: Double, _ y: Double) async throws {
        let point = host.convert(NSPoint(x: x, y: y), to: nil)
        // 后台窗口收不到系统派发的鼠标事件，直接交给界面；要先「进入」再移动，SwiftUI 才认
        let now = ProcessInfo.processInfo.systemUptime
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: now,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        if !entered, let area = host.trackingAreas.first(where: { $0.owner === host }) {
            entered = true
            let enter = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: point, modifierFlags: [], timestamp: now,
                                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                             trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil))
            host.mouseEntered(with: enter)
        }
        host.mouseMoved(with: event)
        await wait(0.05)
    }

    /// 点切换条上的一家。胶囊用的是拖动手势，SwiftUI 不认合成的鼠标点击，改走读屏的「按下」，用的是同一个切换回调
    private func choose(_ entry: OfficialQuotaEntry) throws {
        // SwiftUI 的读屏节点不声明遵守 NSAccessibilityProtocol，只能动态调用
        func find(_ element: AnyObject) -> AnyObject? {
            if element.accessibilityRole?() == .button, element.accessibilityLabel?() == entry.serviceName { return element }
            for child in (element.accessibilityChildren?() ?? nil) ?? [] {
                if let found = find(child as AnyObject) { return found }
            }
            return nil
        }
        let tab = try XCTUnwrap(find(host), "切换条上没有 \(entry.serviceName)")
        XCTAssertEqual(tab.accessibilityPerformPress?(), true)
    }

    private func descendant<T: NSView>(_ type: T.Type, in root: NSView) -> T? {
        if let found = root as? T { return found }
        for view in root.subviews {
            if let found = descendant(type, in: view) { return found }
        }
        return nil
    }

    func testChangingFamilyWhileCrossingGapCancelsOldPreview() async throws {
        try await move(45, 105)
        await wait(0.5)
        let old = try XCTUnwrap(descendant(SwipeCatcher.CatcherView.self, in: host))
        try await move(170, 60)
        try choose(.codex)
        try await move(295, 210)
        await wait(0.7)
        XCTAssertFalse(old.isCatching)
        XCTAssertFalse(showing, "从切换条快速进入卡片也不能留下上一家的预览")
    }

    /// 三家的头像叠在同一处：点切换条换一家后，同一个位置停着的应该是新那家的形象
    func testChoosingTabShowsThatFamilysPets() async throws {
        try await move(45, 105)
        await wait(0.5)
        XCTAssertEqual(previewed, [OfficialPetChoice.builtIn(for: .claude)[0].rawValue])
        for (x, family) in [(170.0, OfficialQuotaEntry.codex), (270.0, .antigravity), (70.0, .claude)] {
            try await move(x, 60)
            try choose(family)
            await wait(0.4)
            previewed = []
            try await move(45, 105)
            await wait(0.5)
            XCTAssertTrue(showing)
            XCTAssertEqual(previewed, [OfficialPetChoice.builtIn(for: family)[0].rawValue])
        }
    }

    func testOnlyAvatarAndVisiblePreviewTakeWheelEvents() async throws {
        func wheel(_ x: CGFloat, _ y: CGFloat) {
            NSApp.sendEvent(PreviewWheel(window, host.convert(NSPoint(x: x, y: y), to: nil)))
        }
        wheel(170, 60)
        XCTAssertEqual(window.receivedWheels, 1)
        window.receivedWheels = 0
        try await move(45, 105)
        await wait(0.5)
        XCTAssertTrue(showing)
        let catcher = try XCTUnwrap(descendant(SwipeCatcher.CatcherView.self, in: host))
        var steps = 0
        catcher.onStep = { steps += $0 }
        wheel(45, 105)
        wheel(180, 210)
        XCTAssertEqual(steps, 2)
        XCTAssertEqual(window.receivedWheels, 0)
        try await move(170, 60)
        wheel(170, 60)
        XCTAssertEqual(window.receivedWheels, 1, "预览还没消失时，切换条上的滚动也应交还设置页")
    }

    func testWheelOwnershipFollowsVisibleCardAndGestureStart() throws {
        let catcher = SwipeCatcher.CatcherView(frame: NSRect(x: 10, y: 40, width: 90, height: 60))
        let container = NSView(frame: host.bounds)
        window.contentView = container
        container.addSubview(catcher)
        defer { catcher.removeFromSuperview() }
        var steps = 0
        catcher.onStep = { steps += $0 }
        func send(_ x: CGFloat, _ phase: NSEvent.Phase = [], momentum: NSEvent.Phase = []) {
            let point = container.convert(NSPoint(x: x, y: 55), to: nil)
            NSApp.sendEvent(PreviewWheel(window, point, phase: phase, momentum: momentum))
        }
        send(180, .began)
        send(50, .changed)
        send(50, .ended)
        XCTAssertEqual(steps, 0)
        XCTAssertEqual(window.receivedWheels, 3)
        send(50, .began)
        send(180, .changed)
        send(180, .ended)
        let beforeMomentum = steps
        send(180, momentum: .began)
        send(180, momentum: .ended)
        XCTAssertEqual(steps, beforeMomentum)
        XCTAssertGreaterThan(steps, 0)
        XCTAssertEqual(window.receivedWheels, 3)
        // 卡片滚出窗口，即使还有一个可见的关联头像，也不再拦截。
        let avatar = SwipeCatcher.Target()
        avatar.view = container
        catcher.avatar = avatar
        catcher.setFrameOrigin(NSPoint(x: 10, y: container.bounds.maxY + 5))
        send(50)
        XCTAssertEqual(window.receivedWheels, 4)
        XCTAssertEqual(steps, beforeMomentum)
    }

    private var showing: Bool {
        func find(_ view: NSView) -> Bool { view is SwipeCatcher.CatcherView || view.subviews.contains(where: find) }
        return find(host)
    }

    func testPreviewStaysWhilePointerMovesIntoIt() async throws {
        XCTAssertFalse(showing)
        try await move(45, 105)  // 第一个头像
        await wait(0.6)
        XCTAssertTrue(showing, "停在头像上出现预览")
        for y in stride(from: 115.0, through: 250, by: 9) {  // 慢慢往下移进卡片
            try await move(60, y)
            await wait(0.1)
            XCTAssertTrue(showing, "移过去的路上不消失（y=\(y)）")
        }
        await wait(1)
        XCTAssertTrue(showing, "在卡片里停着一直留着")
        try await move(170, 20)  // 回到标题
        await wait(0.8)
        XCTAssertFalse(showing, "离开后收起")
    }

    func testLeavingClosesFastButGapBetweenPetsDoesNot() async throws {
        try await move(45, 105)
        await wait(0.6)
        try await move(170, 60)  // 还在形象卡片里，只是没停在头像上
        await wait(0.1)
        XCTAssertTrue(showing, "经过空隙不闪")
        try await move(45, 105)
        await wait(0.4)
        XCTAssertTrue(showing)
        try await move(170, 20)
        await wait(0.3)
        XCTAssertFalse(showing, "真离开了很快就收，不拖")
    }

    func testQuickMoveAndClickToClose() async throws {
        try await move(45, 105)
        await wait(0.6)
        XCTAssertTrue(showing)
        try await move(200, 260)  // 一下甩进卡片
        await wait(0.8)
        XCTAssertTrue(showing, "甩过去也留着")
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let click = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: host.convert(NSPoint(x: 200, y: 260), to: nil), modifierFlags: [],
                                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                         context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(click)
            await wait(0.1)
        }
        await wait(0.8)
        XCTAssertFalse(showing, "点一下卡片就收起，不挡下面的设置")
    }
}

private final class PreviewTestWindow: NSWindow {
    var receivedWheels = 0
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel {
            receivedWheels += 1
        } else {
            super.sendEvent(event)
        }
    }
}

private final class PreviewWheel: NSEvent {
    private let target: NSWindow
    private let point: NSPoint
    private let gesture: NSEvent.Phase
    private let momentum: NSEvent.Phase
    init(_ window: NSWindow, _ point: NSPoint, phase: NSEvent.Phase = [], momentum: NSEvent.Phase = []) {
        self.gesture = phase
        self.momentum = momentum
        target = window
        self.point = point
        super.init()
    }
    required init?(coder: NSCoder) { nil }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { target }
    override var windowNumber: Int { target.windowNumber }
    override var locationInWindow: NSPoint { point }
    override var deltaX: CGFloat { 0 }
    override var deltaY: CGFloat { -1 }
    override var scrollingDeltaY: CGFloat { -1 }
    override var scrollingDeltaX: CGFloat { 0 }
    override var momentumPhase: NSEvent.Phase { momentum }
    override var phase: NSEvent.Phase { gesture }
    override var hasPreciseScrollingDeltas: Bool { false }
}

extension PetPreviewHoverTests {
    func testEnglishListFitsElevenStatesAndTheHint() {
        let previous = L10n.language
        defer { L10n.language = previous }
        L10n.language = .en
        let states = PetState.allCases.dropLast().map { (state: $0, image: NSImage(size: NSSize(width: 96, height: 96))) }
        let card = PetPreviewCard(style: .list, name: "Flora", states: states, isCustom: true)
        let view = NSHostingView(rootView: card.frame(width: 312).fixedSize(horizontal: false, vertical: true))
        // 11 行、上下内边距、提示间距、英文提示至少两行。
        XCTAssertGreaterThanOrEqual(view.fittingSize.height, 11 * 18 + 18 + 8 + 24)
    }
}
