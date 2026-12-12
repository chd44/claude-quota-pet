import AppKit
import SwiftUI
import XCTest
@testable import QuotaPet
@testable import QuotaPetCore

/// 悬停预览的进出：用合成的鼠标移动事件走一遍「头像 → 卡片 → 离开」
@MainActor
final class PetPreviewHoverTests: XCTestCase {
    private var window: NSWindow!
    private var host: NSHostingView<AnyView>!
    private var entered = false

    override func setUp() async throws {
        _ = NSApplication.shared
        let suite = "PetPreviewHoverTests-\(UUID().uuidString)"
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), allowsSystemActions: false)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let view = OfficialSettingsView(settings: settings, customPets: CustomPetStore(directory: nil),
                                        stateArt: { _, _ in NSImage(size: NSSize(width: 96, height: 96)) }, family: .claude, onBack: {})
        host = NSHostingView(rootView: AnyView(view.frame(width: 340)))
        let size = host.fittingSize
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        await wait(0.3)
    }

    override func tearDown() async throws { window.close() }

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
