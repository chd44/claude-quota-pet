import AppKit
import SwiftUI
import XCTest
@testable import QuotaPet
import QuotaPetCore

/// 设置页三家的头像叠在一起预先摆好：高度只按正在看的那家算
@MainActor
final class SettingsPetSwitchTests: XCTestCase {
    func testHeightFollowsOnlyTheShownFamily() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SettingsPetSwitch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let picture = folder.appendingPathComponent("a.png")
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 3,
                                                 hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: picture)
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        func height(_ family: OfficialQuotaEntry, _ store: CustomPetStore) -> CGFloat {
            NSHostingView(rootView: OfficialSettingsView(settings: settings, customPets: store, stateArt: { _, _ in nil }, appVersion: "1",
                                                         family: family, onBack: {}).frame(width: 340)).fittingSize.height
        }
        let none = CustomPetStore(directory: folder.appendingPathComponent("none"))
        let some = CustomPetStore(directory: folder.appendingPathComponent("some"))
        for _ in 0..<2 { _ = try some.add(from: picture) }

        // 加号也占一格，一排 6 个。没有自定义形象时三家都是一排
        XCTAssertEqual(height(.claude, none), height(.codex, none), accuracy: 0.5)
        // 加两个以后：Claude 5 + 2 + 1 要两排，Codex 3 + 2 + 1 正好一排，不给 Claude 多出的那排留空白
        XCTAssertEqual(height(.codex, some), height(.codex, none), accuracy: 0.5)
        XCTAssertGreaterThan(height(.claude, some), height(.codex, some) + 30)
    }
}
