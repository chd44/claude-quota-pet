import AppKit
import XCTest
@testable import QuotaPet

/// 面板伸缩：逐步变到新高度，打开、关闭的淡入淡出不受影响。
/// 卡不卡这里测不出来（把 animates 改回 true 也能过），要看掉帧得另外量
@MainActor
final class PanelResizeTests: XCTestCase {
    func testScreenLimitChangesWithoutWaitingForANewContentMeasurement() {
        let state = OfficialPanelState()
        var heights: [CGFloat] = []
        state.onHeightChange = { heights.append($0) }
        state.measure(437.5)
        state.maxHeight = 300
        state.measure(0) // 切页过程的空布局不能覆盖原高
        state.maxHeight = 340
        state.measure(464)
        state.maxHeight = 650
        XCTAssertEqual(heights, [438, 300, 340, 340, 464])
    }

    func testPopoverResizesGradually() async throws {
        _ = NSApplication.shared
        let anchor = NSWindow(contentRect: NSRect(x: 300, y: 700, width: 60, height: 24), styleMask: [.borderless], backing: .buffered, defer: false)
        anchor.isReleasedWhenClosed = false
        anchor.contentView = NSView()
        anchor.orderFrontRegardless()
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 300))
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 340, height: 300)
        popover.show(relativeTo: NSRect(x: 20, y: 0, width: 20, height: 20), of: try XCTUnwrap(anchor.contentView), preferredEdge: .minY)
        defer {
            popover.close()
            anchor.close()
        }
        try await Task.sleep(nanoseconds: 600_000_000)
        let window = try XCTUnwrap(controller.view.window)
        let before = window.frame.height

        OfficialMenuController.resize(popover, to: NSSize(width: 340, height: 460))
        XCTAssertTrue(popover.animates, "打开、关闭的淡入淡出还在")
        // 慢机器上一帧隔很久，所以不数步数，只看有没有出现过中间的高度
        var between = false
        let deadline = Date().addingTimeInterval(10)
        while abs(window.frame.height - (before + 160)) > 1, Date() < deadline {
            if window.frame.height > before + 1, window.frame.height < before + 159 { between = true }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(window.frame.height, before + 160, accuracy: 1)
        XCTAssertTrue(between, "中间有过渡，不是一下跳过去")
    }
}
