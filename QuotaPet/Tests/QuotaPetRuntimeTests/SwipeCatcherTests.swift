import AppKit
import XCTest
@testable import QuotaPet

/// 悬停预览的滑动翻页：只处理自己窗口里的滚动，离开窗口后不再拦
@MainActor
final class SwipeCatcherTests: XCTestCase {
    private func wheel(_ dy: Int32) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    func testWheelStepsAndMonitorLifetime() throws {
        let view = SwipeCatcher.CatcherView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        var steps: [Int] = []
        view.onStep = { steps.append($0) }
        view.handle(try wheel(-1))
        view.handle(try wheel(1))
        XCTAssertEqual(steps, [1, -1])

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        XCTAssertTrue(view.isCatching)
        XCTAssertNil(view.hitTest(.zero), "不挡下面的点击和悬停")
        view.removeFromSuperview()
        XCTAssertFalse(view.isCatching, "预览收起后页面恢复正常滚动")
    }
}
