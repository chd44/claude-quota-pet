import AppKit
import SwiftUI
import QuotaPetCore

/// 看不见的一层：在界面上期间，把所在窗口里的两指滑动、滚轮变成翻页（SwipeStepper），不再滚动下面的页面。
/// 不看鼠标具体在哪：悬停预览只在鼠标停在头像或卡片上时才出现，那时滑动就是要翻它
struct SwipeCatcher: NSViewRepresentable {
    var onStep: (Int) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) { view.onStep = onStep }
    static func dismantleNSView(_ view: CatcherView, coordinator: ()) { view.stop() }

    final class CatcherView: NSView {
        var onStep: (Int) -> Void = { _ in }
        private var stepper = SwipeStepper()
        private var monitor: Any?
        var isCatching: Bool { monitor != nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                self.handle(event)
                return nil
            }
        }

        func handle(_ event: NSEvent) {
            let steps = stepper.feed(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                     began: event.phase.contains(.began), momentum: !event.momentumPhase.isEmpty)
            if steps != 0 { onStep(steps) }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
