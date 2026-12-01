import AppKit
import SwiftUI
import Combine

struct ActivityEffectFrame: Equatable {
    var amount: Double = 0
    var breath: Double = 0
    var animates: Bool = false
}

struct ActivityEffectMotion {
    private var active = false
    private var from = 0.0
    private var changedAt: TimeInterval = 0

    mutating func setActive(_ active: Bool, at time: TimeInterval) {
        guard active != self.active else { return }
        from = frame(at: time).amount
        changedAt = time
        self.active = active
    }

    func frame(at time: TimeInterval, reducedMotion: Bool = false) -> ActivityEffectFrame {
        if reducedMotion {
            return .init(amount: active ? 1 : 0, breath: 0.5)
        }
        let progress = min(1, max(0, (time - changedAt) / (active ? 0.35 : 0.5)))
        let eased = progress * progress * (3 - 2 * progress)
        let amount = from + ((active ? 1.0 : 0.0) - from) * eased
        return .init(amount: amount,
                     breath: (1 - cos(time * .pi * 2 / 3.2)) / 2,
                     animates: active || amount > 0)
    }
}

/// The animation clock only publishes drawing frames; it never touches quota readers.
@MainActor
final class ActivityEffectDriver: ObservableObject {
    @Published private(set) var frame = ActivityEffectFrame()
    var onFrame: (() -> Void)?
    private var motion = ActivityEffectMotion()
    private var visible = false
    private var sleeping = false
    private var timer: Timer?
    private var observations: Set<AnyCancellable> = []
    /// Injected so tests do not depend on the host's Reduce Motion setting (CI runners may enable it).
    private let shouldReduceMotion: () -> Bool
    private var reducedMotion: Bool { shouldReduceMotion() }

    init(reducedMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        shouldReduceMotion = reducedMotion
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            notifications.publisher(for: name).sink { [weak self] _ in
                Task { @MainActor in self?.sleeping = true; self?.update() }
            }.store(in: &observations)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            notifications.publisher(for: name).sink { [weak self] _ in
                Task { @MainActor in self?.sleeping = false; self?.update() }
            }.store(in: &observations)
        }
        notifications.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.update() } }.store(in: &observations)
    }

    func setActive(_ active: Bool) {
        motion.setActive(active, at: ProcessInfo.processInfo.systemUptime)
        update()
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        update()
    }

    private func update() {
        let next = motion.frame(at: ProcessInfo.processInfo.systemUptime, reducedMotion: reducedMotion)
        if next != frame { frame = next; onFrame?() }
        guard visible, !sleeping, next.animates else {
            timer?.invalidate(); timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.update() }
        }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit { timer?.invalidate() }
}

/// An overlay behind the existing 6pt dot, with no effect on its layout or hit area.
struct ActivityDot: View {
    var color: Color
    var active: Bool
    var selected: Bool
    var fixedFrame: ActivityEffectFrame?
    @StateObject private var driver = ActivityEffectDriver()

    var body: some View {
        let frame = fixedFrame ?? driver.frame
        Circle().fill(color)
            .frame(width: 6, height: 6)
            .opacity(selected || active ? 1 : 0.7)
            .background {
                Circle()
                    .fill(RadialGradient(stops: [
                        .init(color: color.opacity(0.85), location: 0),
                        .init(color: color.opacity(0.60), location: 0.25),
                        .init(color: color.opacity(0.24), location: 0.60),
                        .init(color: color.opacity(0), location: 1),
                    ], center: .center, startRadius: 2, endRadius: 8))
                    .frame(width: 16, height: 16)
                    .scaleEffect(0.94 + 0.06 * frame.breath)
                    .opacity(frame.amount * (0.46 + 0.54 * frame.breath))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onAppear { driver.setActive(active); driver.setVisible(fixedFrame == nil) }
            .onChange(of: active) { driver.setActive(active) }
            .onDisappear { driver.setVisible(false) }
    }
}

