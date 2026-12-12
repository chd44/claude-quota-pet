import AppKit
import Darwin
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
        let again = CustomPetStore(directory: storeFolder)
        XCTAssertEqual(again.pets, [pet], "图被手动删了仍保留记录，等用户补图或删除")
        XCTAssertTrue(again.isMissing(pet.id))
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

extension CustomPetStoreTests {
    private var index: URL { storeFolder.appendingPathComponent("pets.json") }
    private func files() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: storeFolder.path))
    }

    /// 只锁临时图库中的一个文件，目录里的其他写入照常成功。
    private func locked(_ url: URL, work: () throws -> Void) throws {
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        try work()
    }

    func testFailedReplacementPreservesBothRenderSizesAndRelaunch() throws {
        let store = CustomPetStore(directory: storeFolder)
        let pet = try store.add(from: picture("red.jpg", width: 80, height: 160, top: red, bottom: red))
        try store.setCrop(PetCrop(x: 0.5, y: 0.5, zoom: 3), state: .normal, of: pet.id)
        let before = try Data(contentsOf: index)
        let png = storeFolder.appendingPathComponent("\(pet.id)-normal.png")
        let bytes = try Data(contentsOf: png)
        let replacement = try picture("blue.jpg", width: 160, height: 80, top: blue, bottom: blue)
        let original = try XCTUnwrap(store.image(pet.id, .normal))
        try locked(index) {
            XCTAssertThrowsError(try store.setImage(replacement, state: .normal, of: pet.id))
        }
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertTrue(original == store.image(pet.id, .normal))
        XCTAssertTrue(try Data(contentsOf: png) == bytes)
        XCTAssertGreaterThan(try center(store.image(pet.id, .normal, menuBar: true)).redComponent, 0.9)
        let reopened = CustomPetStore(directory: storeFolder)
        XCTAssertEqual(reopened.pet(pet.id)?.crops["normal"]?.zoom, 3)
        XCTAssertGreaterThan(try center(reopened.image(pet.id, .normal)).redComponent, 0.9)
    }

    func testFailedCreationLeavesNoOrphanOrUnregisteredState() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        let p = try store.add(from: source)
        let before = try files()
        try locked(index) {
            XCTAssertThrowsError(try store.add(from: source))
            XCTAssertThrowsError(try store.setImage(source, state: .nervous, of: p.id))
        }
        XCTAssertThrowsError(try store.setImage(source, state: .normal, of: "absent"))
        XCTAssertEqual(try files(), before)
        XCTAssertEqual(store.pets, [p])
    }

    func testCorruptRecordCannotReplaceHealthyRecordsOrIndex() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("a.jpg", width: 80, height: 80, top: red, bottom: red)
        let first = try store.add(from: source)
        let second = try store.add(from: source)
        let good = try Data(contentsOf: index)
        let before = try files()
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [[String: Any]])
        obj[1]["crops"] = false
        for bad in [try JSONSerialization.data(withJSONObject: obj), Data(good.prefix(12))] {
            try bad.write(to: index, options: .atomic)
            let broken = CustomPetStore(directory: storeFolder)
            XCTAssertEqual(broken.issue, .unavailable)
            XCTAssertThrowsError(try broken.add(from: source))
            XCTAssertEqual(try Data(contentsOf: index), bad)
            XCTAssertEqual(try files(), before)
        }
        try good.write(to: index)
        XCTAssertEqual(CustomPetStore(directory: storeFolder).pets, [first, second])
    }

    func testLostIndexWithRemainingPhotosDoesNotBecomeAnEmptyLibrary() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        _ = try store.add(from: source)
        try FileManager.default.removeItem(at: index)
        let before = try files()
        XCTAssertThrowsError(try CustomPetStore(directory: storeFolder).add(from: source))
        XCTAssertThrowsError(try store.add(from: source))
        XCTAssertEqual(try files(), before)
    }

    func testMissingLibraryAtLaunchKeepsRememberedPetAndWaitsForRecovery() throws {
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        let pet = try CustomPetStore(directory: storeFolder).add(from: source)
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        let selected = try XCTUnwrap(OfficialPetChoice.custom(pet.id, for: .claude))
        settings.selectOfficialPet(selected)
        let backup = folder.appendingPathComponent("backup")
        try FileManager.default.moveItem(at: storeFolder, to: backup)
        let store = CustomPetStore(directory: storeFolder)
        store.reconcileSelection(in: settings)
        XCTAssertEqual(store.issue, .unavailable)
        XCTAssertThrowsError(try store.add(from: source))
        XCTAssertEqual(settings.officialPetChoice, selected)
        guard !FileManager.default.fileExists(atPath: storeFolder.path) else {
            return XCTFail("不能把暂时找不到的图库当成新图库初始化")
        }
        try FileManager.default.moveItem(at: backup, to: storeFolder)
        store.reload()
        store.reconcileSelection(in: settings)
        XCTAssertNil(store.issue)
        XCTAssertEqual(settings.officialPetChoice, selected)
        XCTAssertNotNil(store.image(pet.id, .normal))
    }

    /// 缺一张默认图只影响那个形象。别的照常增删改，缺图的记录原样留着，文件回来就恢复
    func testMissingPictureOnlyIsolatesThatPet() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        let lost = try store.add(from: source), kept = try store.add(from: source)
        try store.setImage(source, state: .sleeping, of: lost.id)
        try store.setCrop(PetCrop(x: 0.5, y: 0.5, zoom: 3), state: .normal, of: lost.id)
        let record = try XCTUnwrap(store.pet(lost.id))
        let url = storeFolder.appendingPathComponent("\(lost.id)-normal.png")
        let saved = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)

        // 开着的时候丢、重启后再看，都一样
        for relaunched in [false, true] {
            let current = relaunched ? CustomPetStore(directory: storeFolder) : store
            XCTAssertNil(current.issue)
            XCTAssertTrue(current.isMissing(lost.id))
            XCTAssertFalse(current.isMissing(kept.id))
            XCTAssertNil(current.shown(lost.id, .normal))
            XCTAssertNil(current.shown(lost.id, .sleeping), "默认图没了就整个换成内置形象，不混着显示两个角色")
            try current.rename(kept.id, to: "改名")
            let added = try current.add(from: source)
            try current.delete(added.id)
            XCTAssertEqual(current.pet(lost.id), record, "改别的形象不能动缺图那条记录")
        }
        let reopened = CustomPetStore(directory: storeFolder)
        XCTAssertEqual(reopened.pets.map(\.id), [lost.id, kept.id])
        XCTAssertEqual(reopened.pet(lost.id), record)

        try saved.write(to: url)
        reopened.reload()
        XCTAssertFalse(reopened.isMissing(lost.id))
        XCTAssertEqual(reopened.pet(lost.id)?.crops["normal"]?.zoom, 3)
        XCTAssertGreaterThan(try center(reopened.image(lost.id, .normal)).redComponent, 0.9)
    }

    func testMissingPictureCanBeReplacedOrDeleted() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        let replacement = try picture("blue.jpg", width: 60, height: 80, top: blue, bottom: blue)
        let first = try store.add(from: source), second = try store.add(from: source)
        for pet in [first, second] {
            try store.setImage(source, state: .sleeping, of: pet.id)
            try FileManager.default.removeItem(at: storeFolder.appendingPathComponent("\(pet.id)-normal.png"))
        }
        let again = CustomPetStore(directory: storeFolder)
        try again.setImage(replacement, state: .normal, of: first.id)
        XCTAssertFalse(again.isMissing(first.id))
        XCTAssertGreaterThan(try center(again.shown(first.id, .normal)).blueComponent, 0.9)
        XCTAssertGreaterThan(try center(again.shown(first.id, .sleeping)).redComponent, 0.9, "别的状态的图还在")

        try again.delete(second.id)
        XCTAssertNil(again.issue)
        let reopened = CustomPetStore(directory: storeFolder)
        XCTAssertEqual(reopened.pets.map(\.id), [first.id])
        XCTAssertFalse(reopened.isMissing(first.id))
        XCTAssertFalse(try files().contains { $0.hasPrefix(second.id) }, "删除时一起删掉它剩下的图")
    }

    /// 文件在但打不开也算缺图；选择要留着，图补回来就恢复
    func testDamagedPictureCountsAsMissingAndKeepsSelection() throws {
        let store = CustomPetStore(directory: storeFolder)
        let pet = try store.add(from: picture("red.jpg", width: 60, height: 80, top: red, bottom: red))
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        let selected = try XCTUnwrap(OfficialPetChoice.custom(pet.id, for: .claude))
        settings.selectOfficialPet(selected)
        let url = storeFolder.appendingPathComponent("\(pet.id)-normal.png")
        let saved = try Data(contentsOf: url)
        try Data("damaged".utf8).write(to: url)
        let again = CustomPetStore(directory: storeFolder)
        again.reconcileSelection(in: settings)
        XCTAssertNil(again.issue)
        XCTAssertTrue(again.isMissing(pet.id))
        XCTAssertEqual(settings.officialPetChoice, selected)
        try saved.write(to: url)
        again.reload()
        XCTAssertFalse(again.isMissing(pet.id))
    }

    func testRemovedLibraryStillStopsWrites() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        let p = try store.add(from: source)
        _ = store.image(p.id, .normal)
        try FileManager.default.removeItem(at: storeFolder)
        XCTAssertNil(store.image(p.id, .normal))
        XCTAssertThrowsError(try store.delete(p.id), "整个文件夹不见了，删除也不能生效")
        XCTAssertNotNil(store.pet(p.id))
        XCTAssertThrowsError(try store.add(from: source))
        XCTAssertEqual(store.issue, .unavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storeFolder.path))
    }

    func testDeleteRetriesOnlyReferencedPicturesAndNeverRevivesDeletedPet() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        let p = try store.add(from: source)
        let keep = try store.add(from: source)
        let image = storeFolder.appendingPathComponent("\(p.id)-normal.png")
        let unrelated = storeFolder.appendingPathComponent("\(p.id)-poke.png")
        try Data("not owned".utf8).write(to: unrelated)
        try locked(image) {
            try store.delete(p.id)
            XCTAssertEqual(store.issue, .cleanupPending)
            XCTAssertNil(store.pet(p.id))
            XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        }
        let again = CustomPetStore(directory: storeFolder)
        XCTAssertEqual(again.pets, [keep])
        XCTAssertNil(again.issue)
        XCTAssertFalse(FileManager.default.fileExists(atPath: image.path))
        XCTAssertEqual(try? String(contentsOf: unrelated, encoding: .utf8), "not owned")
    }

    func testCleanupNeverDeletesReplacementForPreviouslyLockedState() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        let pet = try store.add(from: source)
        try store.setImage(source, state: .sleeping, of: pet.id)
        let old = storeFolder.appendingPathComponent("\(pet.id)-sleeping.png")
        let replacement = try picture("blue.jpg", width: 100, height: 80, top: blue, bottom: blue)
        try locked(old) {
            try store.removeImage(state: .sleeping, of: pet.id)
            XCTAssertNil(store.image(pet.id, .sleeping))
            try store.setImage(replacement, state: .sleeping, of: pet.id)
        }
        let again = CustomPetStore(directory: storeFolder)
        XCTAssertGreaterThan(try center(again.image(pet.id, .sleeping)).blueComponent, 0.9)
        XCTAssertEqual(try files().filter { $0.hasSuffix(".png") }.count, 2)
    }

    func testTruncatedJPEGDoesNotReplaceUsableImage() throws {
        let store = CustomPetStore(directory: storeFolder)
        let p = try store.add(from: picture("a.jpg", width: 100, height: 100, top: red, bottom: red))
        let broken = try picture("b.jpg", width: 1600, height: 1200, top: blue, bottom: blue)
        let data = try Data(contentsOf: broken)
        for percent in [12, 50, 90] {
            try data.prefix(data.count * percent / 100).write(to: broken)
            XCTAssertThrowsError(try store.setImage(broken, state: .normal, of: p.id))
        }
        XCTAssertGreaterThan(try center(store.shown(p.id, .normal)).redComponent, 0.9)
    }

    /// 手机的动态照片在完整 JPEG 后面接一段视频，里面碰巧出现的标记字节不能算成图片的
    func testJPEGFollowedByOtherDataIsAccepted() throws {
        let photo = try picture("motion.jpg", width: 400, height: 300, top: red, bottom: red)
        let whole = try Data(contentsOf: photo)
        let filler = Data(repeating: 0x41, count: 4096)
        let start = Data([0xff, 0xda]), end = Data([0xff, 0xd9])
        for tail: Data in [filler, filler + start + filler, filler + end + filler + start] {
            try (whole + tail).write(to: photo)
            XCTAssertNoThrow(try CustomPetStore.prepare(photo))
        }
    }

    /// 内嵌缩略图自己是完整的，不能拿它的结束标记证明主图完整
    func testCompleteThumbnailDoesNotVouchForTruncatedJPEG() throws {
        let photo = try picture("thumb.jpg", width: 1600, height: 1200, top: blue, bottom: blue)
        let main = try Data(contentsOf: photo)
        let thumbnail = try Data(contentsOf: picture("small.jpg", width: 64, height: 48, top: red, bottom: red))
        let length = thumbnail.count + 2
        let header = Data([0xff, 0xef, UInt8(length >> 8), UInt8(length & 0xff)])
        let whole: Data = main.prefix(2) + header + thumbnail + main.dropFirst(2)
        try whole.write(to: photo)
        XCTAssertNoThrow(try CustomPetStore.prepare(photo))
        for cut in [2, main.count / 2, main.count - 100] {
            try whole.dropLast(cut).write(to: photo)
            XCTAssertThrowsError(try CustomPetStore.prepare(photo), "少了末尾 \(cut) 字节")
        }
    }

    func testRenameAndUnrelatedCropKeepRenderedImages() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 60, height: 80, top: red, bottom: red)
        let p = try store.add(from: source)
        try store.setImage(source, state: .tired, of: p.id)
        let face = try XCTUnwrap(store.image(p.id, .normal))
        let icon = try XCTUnwrap(store.image(p.id, .normal, menuBar: true))
        let tired = try XCTUnwrap(store.image(p.id, .tired))
        try store.rename(p.id, to: "New name")
        XCTAssertTrue(store.image(p.id, .normal) === face)
        try store.setCrop(PetCrop(x: 0.5, y: 0.5, zoom: 2), state: .tired, of: p.id)
        XCTAssertTrue(store.image(p.id, .normal) === face)
        XCTAssertTrue(store.image(p.id, .normal, menuBar: true) === icon)
        XCTAssertFalse(store.image(p.id, .tired) === tired)
    }

    func testInvisibleMenuBarCropFallsBackButPreservesTransparencyInEditor() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 80, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let url = folder.appendingPathComponent("blank.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let store = CustomPetStore(directory: storeFolder)
        let p = try store.add(from: url)
        XCTAssertNotNil(store.image(p.id, .normal))
        XCTAssertNil(store.shown(p.id, .normal, menuBar: true), "让菜单栏退回内置形象")
    }
}

extension CustomPetStoreTests {
    func testEditorRollsBackUnsavedFraming() throws {
        let store = CustomPetStore(directory: storeFolder)
        let p = try store.add(from: picture("a.jpg", width: 80, height: 80, top: red, bottom: blue))
        var draft = PetCrop(x: 0.5, y: 0.6, zoom: 2)
        try locked(index) {
            XCTAssertThrowsError(try CustomPetEditor.save(&draft, state: .normal, of: p.id, in: store))
        }
        XCTAssertEqual(draft, p.crops["normal"])
        XCTAssertEqual(CustomPetStore(directory: storeFolder).pet(p.id)?.crops["normal"], draft)
    }

    func testCancelledImportDoesNotReturnAPictureForCommit() async throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("a.jpg", width: 400, height: 800, top: red, bottom: blue)
        let cancelled = Task { @MainActor in try await store.prepareForImport(source) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("取消导入后旧任务仍返回可提交的图片")
        } catch is CancellationError {}
        let prepared = try await store.prepareForImport(source)
        let pet = try store.add(prepared, named: "test")
        XCTAssertGreaterThan(try center(store.shown(pet.id, .normal)).redComponent, 0.9)
    }

    func testInterruptedReplacementKeepsWhicheverVersionTheIndexNames() throws {
        let store = CustomPetStore(directory: storeFolder)
        let pet = try store.add(from: picture("old.jpg", width: 50, height: 50, top: red, bottom: red))
        var updated = pet
        updated.revisions = ["normal": UUID()]
        let old = CustomPetFiles.Picture(pet, .normal)
        let new = CustomPetFiles.Picture(updated, .normal)
        let journal = storeFolder.appendingPathComponent(".pending-images.json")
        let staged = storeFolder.appendingPathComponent(new.name)
        let data = try CustomPetStore.prepare(picture("new.jpg", width: 80, height: 80, top: blue, bottom: blue)).png
        let oldData = try Data(contentsOf: storeFolder.appendingPathComponent(old.name))
        let changes = [CustomPetFiles.Pending(old, data: oldData), CustomPetFiles.Pending(new, data: data)]
        for didCommit in [false, true] {
            // 模拟写完新图后，在切换索引前、切换索引后分别退出。
            try JSONEncoder().encode(changes).write(to: journal)
            try data.write(to: staged)
            if didCommit { try JSONEncoder().encode([updated]).write(to: index, options: .atomic) }
            let reopened = CustomPetStore(directory: storeFolder)
            let color = try center(reopened.image(pet.id, .normal))
            XCTAssertGreaterThan(didCommit ? color.blueComponent : color.redComponent, 0.9)
            XCTAssertEqual(try files(), ["pets.json", didCommit ? new.name : old.name])
        }
    }

    func testConflictingImageNeverBecomesTheLibrarysCleanupTarget() throws {
        let store = CustomPetStore(directory: storeFolder)
        let pet = try store.add(from: picture("a.jpg", width: 80, height: 80, top: red, bottom: blue))
        let files = CustomPetFiles(directory: storeFolder)
        let saved = try files.load()
        var changed = pet
        changed.crops["sleeping"] = pet.crops["normal"]
        let conflicting = files.url(.init(changed, .sleeping))
        let original = Data("unregistered".utf8)
        try original.write(to: conflicting)
        XCTAssertThrowsError(try files.save([changed], replacing: saved, png: Data([1, 2])))
        XCTAssertEqual(try Data(contentsOf: conflicting), original)
        XCTAssertEqual(CustomPetStore(directory: storeFolder).pets, [pet])
    }

    func testBadIndexDefersCleanupAndExternalChangesCannotBeOverwritten() throws {
        let store = CustomPetStore(directory: storeFolder)
        let pet = try store.add(from: picture("a.jpg", width: 80, height: 80, top: red, bottom: blue))
        let original = try Data(contentsOf: index)
        let picture = CustomPetFiles.Picture(pet, .normal)
        let journal = storeFolder.appendingPathComponent(".pending-images.json")
        let pending = CustomPetFiles.Pending(picture, data: try Data(contentsOf: storeFolder.appendingPathComponent(picture.name)))
        try JSONEncoder().encode([pending]).write(to: journal)
        try Data("[".utf8).write(to: index)
        let broken = CustomPetStore(directory: storeFolder)
        XCTAssertEqual(broken.issue, .unavailable)
        XCTAssertThrowsError(try store.rename(pet.id, to: "overwrite"))
        XCTAssertEqual(try files(), ["pets.json", picture.name, journal.lastPathComponent])
        try original.write(to: index)
        broken.reload()
        XCTAssertEqual(broken.pets, [pet])
        XCTAssertEqual(try files(), ["pets.json", picture.name])
    }
}

extension CustomPetStoreTests {
    func testRetryPreservesAnUnrelatedFileAtTheDeletedPath() throws {
        let store = CustomPetStore(directory: storeFolder)
        let p = try store.add(from: picture("a.jpg", width: 80, height: 80, top: red, bottom: red))
        let original = storeFolder.appendingPathComponent("\(p.id)-normal.png")
        try locked(original) { try store.delete(p.id) }
        try FileManager.default.moveItem(at: original, to: folder.appendingPathComponent("old.png"))
        let different = Data("different file".utf8)
        try different.write(to: original)
        store.reload()
        XCTAssertEqual(try Data(contentsOf: original), different)
        XCTAssertNotNil(store.issue)
    }

    func testInterruptedStateReplacementKeepsOldPictureIfNewVersionGoesMissing() throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("red.jpg", width: 80, height: 80, top: red, bottom: red)
        let p = try store.add(from: source)
        try store.setImage(source, state: .sleeping, of: p.id)
        let old = storeFolder.appendingPathComponent("\(p.id)-sleeping.png")
        let replacement = try picture("blue.jpg", width: 80, height: 80, top: blue, bottom: blue)
        try locked(old) {
            try store.setImage(replacement, state: .sleeping, of: p.id)
        }
        let changed = try XCTUnwrap(store.pet(p.id))
        let new = storeFolder.appendingPathComponent(CustomPetFiles.Picture(changed, .sleeping).name)
        let saved = try Data(contentsOf: new)
        try FileManager.default.removeItem(at: new)
        let reopened = CustomPetStore(directory: storeFolder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(reopened.issue, .unavailable)
        try Data("damaged".utf8).write(to: new)
        reopened.reload()
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(reopened.issue, .unavailable)
        try saved.write(to: new)
        reopened.reload()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertNil(reopened.issue)
        XCTAssertGreaterThan(try center(reopened.shown(p.id, .sleeping)).blueComponent, 0.9)
    }

    func testCancelledSlowImportReleasesTheInterfaceBeforeDecodingFinishes() async throws {
        let store = CustomPetStore(directory: storeFolder)
        let source = try picture("a.jpg", width: 80, height: 80, top: red, bottom: red)
        let gate = DispatchSemaphore(value: 0)
        let task = Task { @MainActor in
            try await store.prepareForImport(source) { url in
                _ = gate.wait(timeout: .now() + 5)
                return try CustomPetStore.prepare(url)
            }
        }
        for _ in 0..<100 where !store.isImporting { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(store.isImporting)
        task.cancel()
        for _ in 0..<100 where store.isImporting { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertFalse(store.isImporting)
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("取消的图片不能提交")
        } catch is CancellationError {}
        XCTAssertTrue(store.pets.isEmpty)
    }
}

extension CustomPetStoreTests {
    func testCompetingProcessCannotCleanUpAnInProgressSave() throws {
        let store = CustomPetStore(directory: storeFolder)
        let p = try store.add(from: picture("a.jpg", width: 80, height: 80, top: red, bottom: red))
        let file = CustomPetFiles.Picture(p, .normal)
        let original = try Data(contentsOf: index)
        let dir = open(storeFolder.path, O_RDONLY | O_DIRECTORY)
        XCTAssertGreaterThanOrEqual(dir, 0)
        defer { close(dir) }
        XCTAssertEqual(flock(dir, LOCK_EX | LOCK_NB), 0)
        let reader = CustomPetStore(directory: storeFolder)
        XCTAssertEqual(reader.issue, .unavailable)
        XCTAssertThrowsError(try store.rename(p.id, to: "racing"))
        XCTAssertEqual(try Data(contentsOf: index), original)
        XCTAssertTrue(try files().contains(file.name))
        XCTAssertEqual(flock(dir, LOCK_UN), 0)
        reader.reload()
        XCTAssertEqual(reader.pets, [p])
    }

    func testExternallyChangedJournalStopsFurtherWrites() throws {
        let store = CustomPetStore(directory: storeFolder)
        let p = try store.add(from: picture("a.jpg", width: 80, height: 80, top: red, bottom: red))
        let journal = storeFolder.appendingPathComponent(".pending-images.json")
        let original = try Data(contentsOf: index)
        let damaged = Data("[".utf8)
        try damaged.write(to: journal)
        XCTAssertThrowsError(try store.delete(p.id))
        XCTAssertEqual(store.issue, .unavailable)
        XCTAssertEqual(try Data(contentsOf: index), original)
        XCTAssertEqual(try Data(contentsOf: journal), damaged)
        XCTAssertNotNil(store.image(p.id, .normal))
    }
}
