import Combine
import XCTest
@testable import QuotaPet
@testable import QuotaPetCore

@MainActor
final class PetSelectionTests: XCTestCase {
    func testUnrelatedDeletionDoesNotPublishSelection() throws {
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        settings.selectOfficialEntry(.codex)
        let selection = settings.officialPetChoice
        var notifications = 0
        let ticket = settings.$officialPetChoice.dropFirst().sink { _ in notifications += 1 }
        defer { ticket.cancel() }
        settings.forgetCustomPet("unused")
        XCTAssertEqual(settings.officialPetChoice, selection)
        XCTAssertEqual(notifications, 0)
    }

    func testWrongProviderKeyFallsThroughToValidLegacySelection() {
        let defaults = TransientDefaults()
        defaults.set("agy", forKey: "officialPetStyle")
        defaults.set("agy", forKey: "officialClaudePetStyle")
        defaults.set("witch", forKey: "petStyle")
        defaults.set("witch", forKey: "officialCodexPetStyle")
        defaults.set("geek", forKey: "codexPetStyle")
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        XCTAssertEqual(settings.officialSelection.choice(for: .claude).rawValue, "witch")
        XCTAssertEqual(settings.officialSelection.choice(for: .codex).rawValue, "geek")
        XCTAssertEqual(settings.officialPetChoice.entry, .antigravity)
    }
}

extension PetSelectionTests {
    func testOnlyManualSelectionStartsOrExtendsFollowProtection() throws {
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        settings.selectOfficialEntry(.codex, manually: false)
        XCTAssertNil(settings.lastManualSelection)
        let pet = try XCTUnwrap(OfficialPetChoice.custom("red", for: .codex))
        settings.selectOfficialPet(pet)
        let manual = try XCTUnwrap(settings.lastManualSelection)
        settings.forgetCustomPet("red")
        settings.selectOfficialEntry(.claude, manually: false)
        XCTAssertEqual(settings.lastManualSelection, manual)
        let before = ProcessInfo.processInfo.systemUptime
        settings.selectOfficialEntry(.claude)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(settings.lastManualSelection), before)
    }

    func testBrokenLibraryLeavesAllFourSavedSelectionsIntact() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = TransientDefaults()
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        for entry in OfficialQuotaEntry.allCases {
            settings.selectOfficialPet(try XCTUnwrap(.custom("pet", for: entry)))
        }
        let keys = ["officialPetStyle", "officialClaudePetStyle", "officialCodexPetStyle", "officialAntigravityPetChoice"]
        let saved = keys.compactMap { defaults.string(forKey: $0) }
        XCTAssertEqual(saved.count, 4)
        let index = folder.appendingPathComponent("pets.json")
        try Data("[".utf8).write(to: index)
        let store = CustomPetStore(directory: folder)
        store.reconcileSelection(in: settings)
        XCTAssertEqual(store.issue, .unavailable)
        XCTAssertEqual(keys.compactMap { defaults.string(forKey: $0) }, saved)
        try Data("[]".utf8).write(to: index)
        store.reload()
        store.reconcileSelection(in: settings)
        XCTAssertNil(store.issue)
        for entry in OfficialQuotaEntry.allCases {
            XCTAssertNil(settings.officialSelection.choice(for: entry).customID)
        }
    }
}
