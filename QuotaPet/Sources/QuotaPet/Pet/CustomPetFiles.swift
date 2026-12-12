import CryptoKit
import Darwin
import Foundation
import QuotaPetCore

/// 只由图库串行访问。pets.json 是唯一生效点，切换前后的 PNG 不共用文件名。
/// 清理记录先于图片写入。中途退出后按磁盘索引判断哪一份还有效，绝不遍历删除未登记的图。
final class CustomPetFiles {
    typealias Pet = CustomPetStore.Pet
    typealias Failure = CustomPetStore.Failure

    struct Picture: Codable, Hashable {
        let id: String
        let state: String
        let revision: UUID?

        init(_ pet: Pet, _ state: PetState) {
            id = pet.id
            self.state = state.rawValue
            revision = pet.revisions?[state.rawValue]
        }

        var valid: Bool { OfficialPetChoice.isCustomID(id) && PetState(rawValue: state) != nil }
        var name: String {
            let suffix = revision.map { "-" + $0.uuidString } ?? ""
            return "\(id)-\(state)\(suffix).png"
        }
    }

    /// 同一路径可能已经换成了别人的文件。重试清理前确认内容仍与登记时一致。
    struct Pending: Codable, Hashable {
        let picture: Picture
        let digest: Data

        init(_ picture: Picture, data: Data) {
            self.picture = picture
            digest = Data(SHA256.hash(data: data))
        }
    }

    private let directory: URL
    private let manager = FileManager.default
    private var index: URL { directory.appendingPathComponent("pets.json") }
    private var journal: URL { directory.appendingPathComponent(".pending-images.json") }
    private var lastIndex: Data?
    private(set) var pending = Set<Pending>()
    private(set) var writable = false
    var hasIndex: Bool { lastIndex != nil }

    init(directory: URL) { self.directory = directory }

    func url(_ photo: Picture) -> URL { directory.appendingPathComponent(photo.name) }

    func exists(_ photo: Picture) -> Bool {
        manager.fileExists(atPath: url(photo).path)
    }

    private func identity(_ photo: Picture) throws -> Pending {
        let file = url(photo)
        let attributes = try manager.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw Failure.notSaved }
        return try Pending(photo, data: Data(contentsOf: file, options: .mappedIfSafe))
    }

    /// 直接锁目录，替换 pets.json 时锁仍然有效。另一个进程正在写入时立刻返回，让用户稍后重试。
    private func lockDirectory() throws -> Int32 {
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { throw CocoaError(.fileReadNoSuchFile) }
            throw Failure.libraryUnavailable
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Failure.libraryUnavailable
        }
        return fd
    }

    private func readPending() throws -> Set<Pending> {
        guard let data = try dataIfPresent(journal) else { return [] }
        let changes = try JSONDecoder().decode(Set<Pending>.self, from: data)
        guard changes.allSatisfy({ $0.picture.valid && $0.digest.count == SHA256.byteCount }),
              Set(changes.map(\.picture)).count == changes.count else { throw Failure.libraryUnavailable }
        return changes
    }

    private func dataIfPresent(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    /// 缺索引时，只有全新目录可以初始化。曾经加载过的图库不能悄悄变成空库。
    private func readIndex() throws -> Data? {
        if let data = try dataIfPresent(index) { return data }
        guard lastIndex == nil else { throw Failure.libraryUnavailable }
        let names = try manager.contentsOfDirectory(atPath: directory.path)
        guard !names.contains(where: { $0.lowercased().hasSuffix(".png") || $0 == journal.lastPathComponent }) else {
            throw Failure.libraryUnavailable
        }
        return nil
    }

    private func pictures(_ pets: [Pet]) -> Set<Picture> {
        Set(pets.flatMap { pet in
            pet.crops.keys.compactMap { PetState(rawValue: $0).map { Picture(pet, $0) } }
        })
    }

    func load() throws -> [Pet] {
        writable = false
        let fd: Int32
        do { fd = try lockDirectory() }
        catch CocoaError.fileReadNoSuchFile where lastIndex == nil {
            writable = true
            return []
        }
        defer { close(fd) }
        let data = try readIndex()
        let saved = try data.map { try JSONDecoder().decode([Pet].self, from: $0) } ?? []
        guard Set(saved.map(\.id)).count == saved.count, saved.allSatisfy({ pet in
            OfficialPetChoice.isCustomID(pet.id) && pet.crops[PetState.normal.rawValue] != nil
                && pet.crops.keys.allSatisfy { PetState(rawValue: $0) != nil }
                && (pet.revisions?.keys.allSatisfy { pet.crops[$0] != nil } ?? true)
        }) else { throw Failure.libraryUnavailable }
        pending = try readPending()
        lastIndex = data
        let available = saved.filter { exists(Picture($0, .normal)) }
        let active = pictures(saved)
        guard available.count == saved.count, canRecover(active) else { return available }
        writable = true
        cleanup(keeping: active)
        return saved
    }

    /// 索引指向的新图（含非默认状态）完整才能丢弃旧图，防止只剩一个失效引用。
    private func canRecover(_ active: Set<Picture>) -> Bool {
        guard !pending.isEmpty else { return true }
        return pending.allSatisfy { item in
            !active.contains(item.picture) || (try? identity(item.picture)) == item
        }
    }

    /// 待清理文件可能被锁住，继续保存时沿用待办。找不到文件视为已经清完。
    private func cleanup(keeping active: Set<Picture>) {
        guard !pending.isEmpty else { return }
        var remaining = pending.filter { item in
            guard !active.contains(item.picture) else { return false }
            do {
                guard try identity(item.picture) == item else { return true }
                try manager.removeItem(at: url(item.picture))
                return false
            } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile { return false }
            catch { return true }
        }
        // 只要旧图还在等清理，就保留对应新图的校验值，供重开后核对。
        for item in pending where active.contains(item.picture) {
            if remaining.contains(where: { $0.picture.id == item.picture.id && $0.picture.state == item.picture.state }) {
                remaining.insert(item)
            }
        }
        do {
            if remaining.isEmpty { try manager.removeItem(at: journal) }
            else { try JSONEncoder().encode(remaining).write(to: journal, options: .atomic) }
            pending = remaining
        } catch {
            // 磁盘仍留有完整待办，下次重试。即使旧记录里含有当前图也会被 active 保护。
        }
    }

    func save(_ next: [Pet], replacing old: [Pet], png: Data? = nil) throws {
        guard writable else { throw Failure.libraryUnavailable }
        if lastIndex == nil { try manager.createDirectory(at: directory, withIntermediateDirectories: true) }
        let fd: Int32
        do { fd = try lockDirectory() }
        catch {
            writable = false
            throw Failure.libraryUnavailable
        }
        defer { close(fd) }
        let active = pictures(old), updated = pictures(next)
        do {
            guard try readIndex() == lastIndex, try readPending() == pending,
                  old.allSatisfy({ exists(Picture($0, .normal)) }), canRecover(active) else {
                throw Failure.libraryUnavailable
            }
        } catch {
            writable = false
            throw Failure.libraryUnavailable
        }
        let created = updated.subtracting(active)
        // 遇到已有的同名文件时，不把它登记成本次新建的文件，也不尝试清理。
        guard created.count == (png == nil ? 0 : 1), created.allSatisfy({ !exists($0) }) else {
            throw Failure.notSaved
        }
        var changes = Set<Pending>()
        for photo in active.subtracting(updated) where exists(photo) {
            changes.insert(try identity(photo))
        }
        if let photo = created.first, let png { changes.insert(Pending(photo, data: png)) }
        let encoded = try JSONEncoder().encode(next)
        if lastIndex == nil {
            let empty = Data("[]".utf8)
            try empty.write(to: index, options: .withoutOverwriting)
            lastIndex = empty
        }
        if !changes.isEmpty {
            let all = pending.union(changes)
            guard Set(all.map(\.picture)).count == all.count else { throw Failure.notSaved }
            try JSONEncoder().encode(all).write(to: journal, options: .atomic)
            pending = all
        }
        var protected = active
        do {
            if let photo = created.first, let png {
                do { try png.write(to: url(photo), options: .withoutOverwriting) }
                catch CocoaError.fileWriteFileExists {
                    // 检查后到真正写入前又出现了同名文件。
                    protected.insert(photo)
                    throw Failure.notSaved
                }
            }
            try encoded.write(to: index, options: .atomic)
        } catch {
            cleanup(keeping: protected)
            throw Failure.notSaved
        }
        lastIndex = encoded
        cleanup(keeping: updated)
    }
}
