import XCTest
import AppKit
import QuotaPetCore
@testable import QuotaPet

@MainActor
final class ActivityEffectRenderingTests: XCTestCase {
    func testMenuAvatarKeepsItsPixelsAndHasNoLightOutside() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let choice = OfficialPetChoice(rawValue: "agy")!
        let pet = try XCTUnwrap(NSImage(contentsOf: root.appendingPathComponent("Resources/Pets").appendingPathComponent(choice.file(mood: .energetic, panel: false))))
        let width = MenuBarLayout.width(mode: .session)
        let image = MenuBarLayout.image(pet: pet, text: "2%", color: .black, width: width)
        XCTAssertEqual(image.size, NSSize(width: width, height: 22))
        let rendered = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(PreviewRenderer.bitmap(width: Int(width * 2), height: 44, scale: 2) {
            image.draw(in: NSRect(x: 0, y: 0, width: width, height: 22))
        })))
        let original = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(PreviewRenderer.bitmap(width: 44, height: 44, scale: 2) {
            pet.draw(in: NSRect(x: 0, y: 0, width: 22, height: 22))
        })))
        var changedPortrait = 0, outsideLight = 0
        for y in 0..<44 {
            for x in 0..<62 {
                let color = try XCTUnwrap(rendered.colorAt(x: x, y: y))
                if (8..<52).contains(x) {
                    if color != original.colorAt(x: x - 8, y: y) { changedPortrait += 1 }
                } else if color.alphaComponent > 0 { outsideLight += 1 }
            }
        }
        XCTAssertEqual(changedPortrait, 0, "Draw the original avatar without highlights or filters")
        XCTAssertEqual(outsideLight, 0, "Do not draw contour light, shadows, or glow around the avatar")
    }

    func testDriverPublishesOneStillFrameWithReduceMotion() async {
        let driver = ActivityEffectDriver(reducedMotion: { true })
        var publications = 0
        driver.onFrame = { publications += 1 }
        driver.setActive(true); driver.setVisible(true)
        try? await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertEqual(publications, 1, "Reduce Motion shows the glow without a breathing timer")
        XCTAssertEqual(driver.frame.amount, 1)
        XCTAssertFalse(driver.frame.animates)
    }

    func testDriverStopsPublishingWhenHiddenOrAfterDeactivation() async {
        // Pin Reduce Motion off: with it on (as on some CI runners) the driver never starts its timer.
        let driver = ActivityEffectDriver(reducedMotion: { false })
        var publications = 0
        driver.onFrame = { publications += 1 }
        driver.setActive(true); driver.setVisible(true)
        try? await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertGreaterThan(publications, 1)
        driver.setVisible(false)
        let hidden = publications
        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(publications, hidden)
        driver.setVisible(true); driver.setActive(false)
        try? await Task.sleep(nanoseconds: 650_000_000)
        XCTAssertEqual(driver.frame.amount, 0)
        let idle = publications
        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(publications, idle)
    }
}
