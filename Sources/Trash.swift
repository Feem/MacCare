import Foundation
import AppKit
import Darwin

struct Receipt: Identifiable, Codable {
    let id: UUID
    let date: Date
    let category: Category
    let original: String
    let destination: String?
    let parent: Stamp
    let stamp: Stamp
    let bytes: Int64
    var restored: Bool = false
}

struct MoveReport {
    var moved: [Receipt] = []
    var errors: [String] = []
}

struct CareError: LocalizedError {
    let text: String
    init(_ message: String) { text = message }
    var errorDescription: String? { text }
}

enum Ledger {
    private static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/local.maccare.qingli", isDirectory: true)
    private static let url = directory.appendingPathComponent("history.json")
    static func load() -> [Receipt] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Receipt].self, from: data)) ?? []
    }
    static func save(_ entries: [Receipt]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}

struct TrashService {
    let home: URL
    let root: URL
    let fm = FileManager.default

    static func inside(_ url: URL, _ parent: URL) -> Bool {
        let p = parent.standardizedFileURL.path
        return p != "/" && url.standardizedFileURL.path.hasPrefix(p + "/")
    }

    static func noLinks(_ url: URL) -> Bool {
        guard url.standardizedFileURL.path == url.path else { return false }
        var p = url
        while p.path != "/" && !p.path.isEmpty {
            if Stamp(p) == nil { return false }
            p.deleteLastPathComponent()
        }
        return p.path == "/"
    }

    static func running(_ url: URL) -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            guard let path = app.bundleURL else { return false }
            return path.standardizedFileURL.path == url.path || inside(path, url)
        }
    }

    func allowed(_ item: Candidate) -> Bool {
        let url = item.url
        guard Self.noLinks(url), item.stamp == Stamp(url),
              item.stamp.folder || item.stamp.links == 1,
              url != Bundle.main.bundleURL, !Self.inside(Bundle.main.bundleURL, url) else { return false }
        switch item.category {
        case .apps:
            let base = url.deletingLastPathComponent().path
            return (base == "/Applications" || base == home.appendingPathComponent("Applications").path)
                && url.pathExtension.lowercased() == "app" && item.stamp.folder
                && url.path != Bundle.main.bundleURL.path
        case .large, .duplicates:
            guard !item.stamp.folder, Self.inside(url, root), item.stamp.user == getuid() else { return false }
            let restricted = ["/System/", "/Library/", "/Applications/", "/usr/", "/bin/", "/sbin/",
                              "/private/etc/", "/private/var/", home.path + "/Library/"]
            return !restricted.contains(where: { url.path.hasPrefix($0) })
                && !url.pathComponents.contains(where: { $0.hasPrefix(".") || $0.lowercased().hasSuffix(".app") })
        case .history, .monitor, .overview: return false
        default:
            return item.stamp.user == getuid() && Self.inside(url, home)
                && CleanerScan.permits(url, home: home, category: item.category)
        }
    }

    // Move only candidates in the frozen scan. The injected mover is used by temporary-directory tests.
    func move(items: [Candidate], ids: Set<String>, mover: (URL) throws -> URL? = toTrash,
              progress: (Int, Int) -> Void = { _,_ in }) -> MoveReport {
        let selected = items.filter { ids.contains($0.id) }
        let keep = Dictionary(grouping: items.filter { $0.category == .duplicates && !ids.contains($0.id) }, by: \.group)
        var report = MoveReport()
        for (index, item) in selected.enumerated() {
            progress(index + 1, selected.count)
            let url = item.url
            do {
                guard allowed(item) else { throw CareError("路径、权限或内容已变化，请重新扫描") }
                if item.category == .apps && Self.running(url) { throw CareError("请先退出此应用") }
                if item.category == .duplicates {
                    guard !item.group.isEmpty, let copies = keep[item.group],
                          let survivor = copies.first(where: { !$0.stamp.sameObject(item.stamp) && allowed($0) }),
                          FileScan.matchesDigest(url, hex: item.group),
                          FileScan.matchesDigest(survivor.url, hex: item.group),
                          allowed(survivor) else { throw CareError("找不到当前内容一致的保留副本") }
                }
                guard let parent = Stamp(url.deletingLastPathComponent()), allowed(item) else {
                    throw CareError("扫描后项目已改变")
                }
                let dest = try mover(url)
                report.moved.append(Receipt(id: UUID(), date: Date(), category: item.category,
                    original: url.path, destination: dest?.path, parent: parent, stamp: item.stamp, bytes: item.bytes))
            } catch {
                report.errors.append("\(url.lastPathComponent) · \(error.localizedDescription)")
            }
        }
        return report
    }

    static func toTrash(_ url: URL) throws -> URL? {
        var target: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &target)
        return target as URL?
    }

    static func restore(_ record: Receipt, home: URL) throws {
        guard !record.restored, let dest = record.destination else { throw CareError("请在访达的废纸篓中查看") }
        let from = URL(fileURLWithPath: dest)
        let to = URL(fileURLWithPath: record.original)
        let parent = to.deletingLastPathComponent()
        guard from.deletingLastPathComponent().path == home.appendingPathComponent(".Trash").path,
              noLinks(from), record.stamp.sameObject(Stamp(from)) else {
            throw CareError("无法验证废纸篓中的项目。它可能已被清空、移动或位于外置磁盘，请在访达中检查。")
        }
        guard noLinks(parent), record.parent.sameObject(Stamp(parent)), to.standardizedFileURL.path == record.original else {
            throw CareError("原目录已改变，请在访达中手动恢复。")
        }
        // Do not replace a newly generated cache, file, or dangling link at the original path.
        guard renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw CareError("原位置已有同名项目，未覆盖。请在访达中手动处理。") }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
