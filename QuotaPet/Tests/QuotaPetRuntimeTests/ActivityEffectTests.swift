import XCTest
@testable import QuotaPet

final class ActivityEffectTests: XCTestCase {
    func testActivityAppearsSmoothlyAndStopsAfterFade() {
        var motion = ActivityEffectMotion()
        XCTAssertFalse(motion.frame(at: 10).animates)
        XCTAssertEqual(motion.frame(at: 10).amount, 0)
        motion.setActive(true, at: 10)
        XCTAssertEqual(motion.frame(at: 10).amount, 0, "No brightness jump at activation")
        XCTAssertGreaterThan(motion.frame(at: 10.2).amount, 0)
        XCTAssertLessThan(motion.frame(at: 10.2).amount, 1)
        XCTAssertEqual(motion.frame(at: 11).amount, 1)
        XCTAssertNotEqual(motion.frame(at: 11).breath, motion.frame(at: 12).breath)
        motion.setActive(false, at: 12)
        XCTAssertEqual(motion.frame(at: 12).amount, 1)
        XCTAssertGreaterThan(motion.frame(at: 12.2).amount, 0)
        XCTAssertEqual(motion.frame(at: 13).amount, 0)
        XCTAssertFalse(motion.frame(at: 13).animates, "Idle must not need a repeating animation timer")
    }

    func testReducedMotionIsStaticAndRepeatedActivityDoesNotRestartFade() {
        var motion = ActivityEffectMotion()
        motion.setActive(true, at: 2)
        XCTAssertGreaterThan(motion.frame(at: 3, reducedMotion: true).amount, 0)
        XCTAssertEqual(motion.frame(at: 3, reducedMotion: true), motion.frame(at: 40, reducedMotion: true))
        XCTAssertFalse(motion.frame(at: 3, reducedMotion: true).animates)
        motion.setActive(true, at: 3)
        XCTAssertEqual(motion.frame(at: 3).amount, 1, "Repeated file activity must not restart the fade")
    }

    func testDotsUseOneContinuousPhaseAndRapidToggleDoesNotFlash() {
        var menu = ActivityEffectMotion(), tab = ActivityEffectMotion()
        menu.setActive(true, at: 1); tab.setActive(true, at: 5)
        XCTAssertEqual(menu.frame(at: 10).breath, tab.frame(at: 10).breath)
        menu.setActive(false, at: 10)
        let before = menu.frame(at: 10.15).amount
        menu.setActive(true, at: 10.15)
        XCTAssertEqual(menu.frame(at: 10.15).amount, before, accuracy: 0.0001)
    }
}
