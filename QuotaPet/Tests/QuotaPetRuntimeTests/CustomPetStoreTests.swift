import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import QuotaPet
@testable import QuotaPetCore

/// 自定义形象的存取：只用代码画的色块图和临时文件夹
@MainActor
final class CustomPetStoreTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CustomPetStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private var storeFolder: URL { folder.appendingPathComponent("pets") }

    /// 上半截 top 色、下半截 bottom 色的 JPEG，带拍摄地点
    private func picture(_ name: String, width: Int, height: Int, top: NSColor, bottom: NSColor) throws -> URL {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(bottom.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(top.cgColor)
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
        let url = folder.appendingPathComponent(name)
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()),
                                   [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return url
    }

    private func center(_ image: NSImage?) throws -> NSColor {
        let cg = try XCTUnwrap(image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: cg)
        return try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }

    private let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    func testAddedPetSurvivesRelaunchWithoutMetadataOrOriginalPath() throws {
        let store = CustomPetStore(directory: storeFolder)
        let url = try picture("我的图.jpg", width: 1200, height: 3000, top: red, bottom: blue)
        let pet = try store.add(from: url)
        XCTAssertEqual(pet.name, "我的图")
        try FileManager.default.removeItem(at: url)  // 原图删了也照常用

        let again = CustomPetStore(directory: storeFolder)
        XCTAssertEqual(again.pets, store.pets)
        let source = try XCTUnwrap(again.source(pet.id, .normal))
        XCTAssertEqual(max(source.width, source.height), CustomPetStore.sourcePixels)
        // 竖图默认取上面
        XCTAssertGreaterThan(try center(again.image(pet.id, .normal)).redComponent, 0.9)
        XCTAssertEqual(again.image(pet.id, .normal)?.size.width, 96)
        XCTAssertEqual(again.image(pet.id, .normal, menuBar: true)?.size.width, 22)

        let saved = storeFolder.appendingPathComponent("\(pet.id)-normal.png")
        let properties = CGImageSourceCopyPropertiesAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(saved as CFURL, nil)), 0, nil) as? [CFString: Any]
        XCTAssertNil(properties?[kCGImagePropertyGPSDictionary])
        XCTAssertFalse(try String(contentsOf: storeFolder.appendingPathComponent("pets.json"), encoding: .utf8).contains(folder.path))
    }

    func testStatePictureCropRenameAndDelete() throws {
        let store = CustomPetStore(directory: storeFolder)
        let pet = try store.add(from: picture("a.jpg", width: 400, height: 800, top: red, bottom: blue))
        XCTAssertNil(store.image(pet.id, .sleeping))
        XCTAssertGreaterThan(try center(store.shown(pet.id, .sleeping)).redComponent, 0.9, "没配图的状态用默认图")

        try store.setImage(picture("b.jpg", width: 300, height: 300, top: blue, bottom: blue), state: .sleeping, of: pet.id)
        XCTAssertGreaterThan(try center(store.shown(pet.id, .sleeping)).blueComponent, 0.9)
        // 换了同一个状态的图要马上换过来，不能还是缓存里的旧图
        try store.setImage(picture("c.jpg", width: 300, height: 300, top: red, bottom: red), state: .sleeping, of: pet.id)
        XCTAssertGreaterThan(try center(store.shown(pet.id, .sleeping)).redComponent, 0.9)

        try store.setCrop(PetCrop(x: 0.5, y: 1, zoom: 2), state: .normal, of: pet.id)
        XCTAssertGreaterThan(try center(store.image(pet.id, .normal)).blueComponent, 0.9, "取景挪到下半截")

        try store.removeImage(state: .normal, of: pet.id)
        XCTAssertNotNil(store.image(pet.id, .normal), "默认图不能去掉")
        try store.removeImage(state: .sleeping, of: pet.id)
        XCTAssertNil(store.image(pet.id, .sleeping))

        try store.rename(pet.id, to: "  ")
        XCTAssertFalse(try XCTUnwrap(store.pet(pet.id)).label.trimmingCharacters(in: .whitespaces).isEmpty)

        try store.delete(pet.id)
        XCTAssertTrue(CustomPetStore(directory: storeFolder).pets.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: storeFolder.path), ["pets.json"])
    }

    func testUnreadableFileAndMissingPicture() throws {
        let store = CustomPetStore(directory: storeFolder)
        let text = folder.appendingPathComponent("x.png")
        try Data("not a picture".utf8).write(to: text)
        XCTAssertThrowsError(try store.add(from: text)) { error in
            guard case CustomPetStore.Failure.unreadable = error else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(store.pets.isEmpty)

        let pet = try store.add(from: picture("a.jpg", width: 100, height: 100, top: red, bottom: red))
        try FileManager.default.removeItem(at: storeFolder.appendingPathComponent("\(pet.id)-normal.png"))
        XCTAssertTrue(CustomPetStore(directory: storeFolder).pets.isEmpty, "图被手动删了就不列出来")
    }

    func testSettingsRememberAndForgetCustomPet() throws {
        let suite = "CustomPetStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        settings.selectOfficialPet(try XCTUnwrap(.custom("ab12", for: .codex)))
        settings.selectOfficialEntry(.claude)
        XCTAssertEqual(settings.petPreview, .stage, "悬停预览默认大图")
        settings.petPreview = .list

        let again = AppSettings(defaults: defaults, allowsSystemActions: false)
        XCTAssertEqual(again.officialPetChoice.entry, .claude)
        XCTAssertEqual(again.petPreview, .list, "预览排法重启后还在")
        again.selectOfficialEntry(.codex)
        XCTAssertEqual(again.officialPetChoice.customID, "ab12", "看过别家、重启以后仍记得")
        again.forgetCustomPet("ab12")
        XCTAssertEqual(again.officialPetChoice.style, .dragon)
        XCTAssertEqual(AppSettings(defaults: defaults, allowsSystemActions: false).officialPetChoice.style, .dragon)
    }
}
