import XCTest
@testable import QuotaPet
@testable import QuotaPetCore

/// 新界面的假数据演示：剧本走完时宠物的表情要和额度对得上
@MainActor
final class PanelDemoTests: XCTestCase {
    private func mood(_ step: PanelDemo.Step) -> PetMood {
        let now = Date()
        let snapshot = PanelDemo.claude(step, reset: now.addingTimeInterval(2 * 3600 + 40 * 60), week: now.addingTimeInterval(5 * 86400), now: now)
        return OfficialOverviewView.artMood(entry: .claude, snapshot: snapshot, agyReading: nil, agyHistory: [], refreshing: false, now: now)
    }

    func testScriptEndsAsleepAndStartsCheerful() {
        XCTAssertEqual(mood(PanelDemo.calm), .energetic)
        XCTAssertEqual(mood(PanelDemo.steps.last!), .sleeping)
    }

    func testDemoSettingsNeverTouchTheRealOnes() {
        let demo = PanelDemo(language: .en)
        XCTAssertFalse(demo.settings.allowsSystemActions)
        XCTAssertEqual(demo.settings.officialPetChoice.entry, .claude)
        XCTAssertEqual(demo.state.usage.count, 2)
        L10n.language = .preferred()
    }
}
