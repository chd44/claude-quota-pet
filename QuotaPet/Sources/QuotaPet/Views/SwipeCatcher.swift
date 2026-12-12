import AppKit
import SwiftUI
import QuotaPetCore

/// 预览可能还在等鼠标跨过空隙，也可能已经滚出可视区。只在可见的预览和对应头像上接管。
struct SwipeCatcher: NSViewRepresentable {
    final class Target {
        weak var view: NSView?
    }

    /// 记录 SwiftUI 排版后头像所在的实际区域，不依赖固定的行高和滚动偏移。
    struct Avatar: NSViewRepresentable {
        let target: Target

        final class Marker: NSView {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }

        func makeNSView(context: Context) -> Marker { Marker() }
        func updateNSView(_ view: Marker, context: Context) { target.view = view }
    }

    var avatar: Target?
    var onStep: (Int) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) {
        view.avatar = avatar
        view.onStep = onStep
    }
    static func dismantleNSView(_ view: CatcherView, coordinator: ()) { view.stop() }

    final class CatcherView: NSView {
        var onStep: (Int) -> Void = { _ in }
        weak var avatar: Target?
        private var stepper = SwipeStepper()
        private var monitor: Any?
        private var ownsGesture: Bool?
        var isCatching: Bool { monitor != nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.takes(event) else { return event }
                self.handle(event)
                return nil
            }
        }

        private func takes(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.isVisible, !isHiddenOrHasHiddenAncestor,
                  let content = window.contentView else { return false }
            // SwiftUI 承载的 NSView 不一定裁剪子视图，visibleRect 可能比自己的 bounds 还大。
            let clipped = bounds.intersection(visibleRect).intersection(convert(content.bounds, from: content))
            guard !clipped.isEmpty else {
                ownsGesture = nil
                return false
            }
            // 系统给出手势阶段时，整次手势（包括惯性）归同一个接收者。半途出现的预览不抢手势。
            if !event.momentumPhase.isEmpty {
                let owned = ownsGesture == true
                if event.momentumPhase.contains(.ended) { ownsGesture = nil }
                return owned
            }
            let point = event.locationInWindow
            let overAvatar = avatar?.view.map {
                $0.window === window && !$0.isHiddenOrHasHiddenAncestor && $0.bounds.intersection($0.visibleRect).contains($0.convert(point, from: nil))
            } ?? false
            let inside = overAvatar || clipped.contains(convert(point, from: nil))
            if event.phase.isEmpty {
                ownsGesture = nil
                return inside
            }
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) { ownsGesture = inside }
            let owned = ownsGesture == true
            if event.phase.contains(.cancelled) { ownsGesture = nil }
            return owned
        }

        func handle(_ event: NSEvent) {
            let steps = stepper.feed(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                     began: event.phase.contains(.began), momentum: !event.momentumPhase.isEmpty)
            if steps != 0 { onStep(steps) }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            ownsGesture = nil
            stepper = SwipeStepper()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
