import Foundation
import Darwin
import CryptoKit

/// Read-only file inventory. Keep file I/O off the main thread.
enum FileScan {
    private static let fileLimit = 100_000
    private static let bundleEntryLimit = 600_000
    private static let resultLimit = 5_000
    private static let readBudget: Int64 = 96 * 1_024 * 1_024 * 1_024

    private struct Node: Hashable {
        let device: dev_t
        let inode: ino_t
        init(_ s: stat) { device = s.st_dev; inode = s.st_ino }
    }

    private struct Snapshot: Equatable {
        let id: Node
        let size: Int64
        let modified: timespec
        let changed: timespec

        init?(_ s: stat) {
            guard s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1,
                  s.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) == 0, s.st_size > 0 else { return nil }
            id = Node(s)
            size = s.st_size
            modified = s.st_mtimespec
            changed = s.st_ctimespec
        }

        static func == (lhs: Snapshot, rhs: Snapshot) -> Bool {
            lhs.id == rhs.id && lhs.size == rhs.size &&
                lhs.modified.tv_sec == rhs.modified.tv_sec && lhs.modified.tv_nsec == rhs.modified.tv_nsec &&
                lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
        }
    }

    private struct Entry {
        let url: URL
        let snapshot: Snapshot
    }

    private static func status(_ url: URL) -> stat? {
        var s = stat()
        return lstat(url.path, &s) == 0 ? s : nil
    }

    private static func canEnter(_ s: stat) -> Bool {
        s.st_mode & S_IFMT == S_IFDIR && s.st_flags & UInt32(SF_DATALESS) == 0
    }

    private static func excluded(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix(".") || lower == "library" ||
            ["app", "bundle", "framework", "photoslibrary", "photolibrary", "musiclibrary",
             "sparsebundle", "backupbundle", "xcodeproj", "xcworkspace", "playground", "vmwarevm",
             "pvm", "utm", "fcpbundle", "logicx", "band", "imovielibrary"].contains((lower as NSString).pathExtension)
    }

    private static func local(_ url: URL) -> Bool {
        guard let keys = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) else {
            return false
        }
        return keys.isUbiquitousItem != true || keys.ubiquitousItemDownloadingStatus == .current
    }

    private static func validRoot(_ root: URL) -> Bool {
        guard root.isFileURL, let s = status(root), canEnter(s), !root.pathComponents.contains(where: excluded),
              !["/", "/Users", "/private", "/Volumes"].contains(root.path),
              !["System", "Applications", "bin", "sbin", "usr", "dev", "etc"].contains(root.pathComponents.dropFirst().first ?? ""),
              (try? root.resourceValues(forKeys: [.isPackageKey]).isPackage) == false else { return false }
        return true
    }

    static func scan(root: URL, category: Category, minimum: Int64, cancelled: () -> Bool,
                     progress: (String) -> Void) -> ScanResult {
        if category == .apps {
            return applications(in: [URL(fileURLWithPath: "/Applications", isDirectory: true),
                                     root.appendingPathComponent("Applications", isDirectory: true)],
                                cancelled: cancelled, progress: progress)
        }
        var result = ScanResult()
        guard category == .large || category == .duplicates, !cancelled() else { return result }
        let base = root.standardizedFileURL
        let folder = base.resolvingSymlinksInPath()
        guard validRoot(base), validRoot(folder), let rootStat = status(folder) else {
            result.skipped = 1
            return result
        }

        var errors = 0
        let keys: [URLResourceKey] = [.isPackageKey, .isAliasFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in errors += 1; return true }) else {
            result.skipped = 1
            return result
        }
        progress("正在浏览 " + folder.lastPathComponent)
        var pool = [Int64: [Entry]]()
        var seen = Set<Node>()
        var count = 0
        while !cancelled(), let url = walker.nextObject() as? URL {
            count += 1
            if count > fileLimit { result.limited = true; break }
            if count.isMultiple(of: 500) { progress("已检查 \(count) 项") }
            autoreleasepool {
                guard let s = status(url), s.st_dev == rootStat.st_dev,
                      s.st_flags & UInt32(SF_DATALESS) == 0, walker.level <= 48 else {
                    walker.skipDescendants()
                    result.skipped += 1
                    if walker.level > 48 { result.limited = true }
                    return
                }
                if canEnter(s) {
                    if excluded(url.lastPathComponent) || (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != false {
                        walker.skipDescendants()
                    }
                    return
                }
                guard let snapshot = Snapshot(s), snapshot.size >= minimum else { return }
                guard local(url), (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == false,
                      seen.insert(snapshot.id).inserted else { result.skipped += 1; return }
                if category == .large {
                    if let item = Candidate(url: url, category: .large, bytes: snapshot.size, detail: url.deletingLastPathComponent().lastPathComponent) {
                        result.items.append(item)
                    } else { result.skipped += 1 }
                } else {
                    pool[snapshot.size, default: []].append(Entry(url: url, snapshot: snapshot))
                }
            }
        }
        result.skipped += errors
        if cancelled() { return ScanResult() }
        if category == .duplicates {
            addDuplicates(pool, to: &result, cancelled: cancelled, progress: progress)
        } else {
            result.items.sort { $0.bytes > $1.bytes }
            if result.items.count > resultLimit {
                result.items.removeLast(result.items.count - resultLimit)
                result.limited = true
            }
        }
        return cancelled() ? ScanResult() : result
    }

    private static func openChecked(_ entry: Entry) -> Int32? {
        let fd = open(entry.url.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        guard unchanged(fd, entry) else { close(fd); return nil }
        return fd
    }

    private static func unchanged(_ fd: Int32, _ entry: Entry) -> Bool {
        var s = stat()
        return fstat(fd, &s) == 0 && Snapshot(s) == entry.snapshot &&
            status(entry.url).flatMap(Snapshot.init) == entry.snapshot
    }

    /// A short read, interrupted comparison or changed source must never count as a match.
    private static func digest(_ entry: Entry, cancelled: () -> Bool) -> String? {
        guard let fd = openChecked(entry) else { return nil }
        defer { close(fd) }
        var hash = SHA256()
        var remaining = entry.snapshot.size
        var buffer = [UInt8](repeating: 0, count: Int(min(remaining, 512 * 1024)))
        while remaining > 0 {
            guard !cancelled() else { return nil }
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                let length = min(raw.count, Int(remaining))
                let amount = read(fd, raw.baseAddress, length)
                if amount > 0 { hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: raw[..<amount])) }
                return amount
            }
            guard n > 0 else { return nil }
            remaining -= Int64(n)
        }
        guard unchanged(fd, entry) else { return nil }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func matchesDigest(_ url: URL, hex: String) -> Bool {
        guard url.isFileURL, hex.count == 64, let s = status(url), let snap = Snapshot(s), local(url) else { return false }
        return digest(Entry(url: url, snapshot: snap), cancelled: { false }) == hex
    }

    private static func equalBytes(_ a: Entry, _ b: Entry, cancelled: () -> Bool) -> Bool {
        guard a.snapshot.id != b.snapshot.id, a.snapshot.size == b.snapshot.size, let x = openChecked(a) else { return false }
        defer { close(x) }
        guard let y = openChecked(b) else { return false }
        defer { close(y) }
        var remaining = a.snapshot.size
        let chunk = Int(min(remaining, 512 * 1024))
        var first = [UInt8](repeating: 0, count: chunk)
        var second = first
        while remaining > 0 {
            guard !cancelled() else { return false }
            let n = min(chunk, Int(remaining))
            guard read(x, &first, n) == n, read(y, &second, n) == n, first == second else { return false }
            remaining -= Int64(n)
        }
        return unchanged(x, a) && unchanged(y, b)
    }

    private static func addDuplicates(_ pool: [Int64: [Entry]], to result: inout ScanResult,
                                      cancelled: () -> Bool, progress: (String) -> Void) {
        var budget = readBudget
        var checked = 0
        progress("正在比对同等大小的文件")
        for size in pool.keys.sorted(by: >) {
            if cancelled() { return }
            guard let files = pool[size], files.count > 1 else { continue }
            guard size <= budget / 4 else { result.limited = true; continue }
            var groups = [String: [Entry]]()
            for file in files {
                if cancelled() { return }
                guard size <= budget else { result.limited = true; break }
                if checked.isMultiple(of: 25) || size >= 100_000_000 {
                    progress("正在校验第 \(checked + 1) 个文件")
                }
                checked += 1
                budget -= size
                if let hex = digest(file, cancelled: cancelled) {
                    groups[hex, default: []].append(file)
                } else { result.skipped += 1 }
            }
            for (hex, members) in groups where members.count > 1 {
                let sorted = members.sorted { $0.url.path < $1.url.path }
                let first = sorted[0]
                var group = [Candidate]()
                for file in sorted {
                    if cancelled() { return }
                    if file.snapshot.id != first.snapshot.id {
                        guard size <= budget / 2 else { result.limited = true; break }
                        budget -= size * 2
                        guard equalBytes(first, file, cancelled: cancelled) else { result.skipped += 1; continue }
                    }
                    guard let item = Candidate(url: file.url, category: .duplicates, bytes: size,
                                               detail: "内容相同 · " + file.url.deletingLastPathComponent().lastPathComponent, group: hex),
                          status(file.url).flatMap(Snapshot.init) == file.snapshot else {
                        result.skipped += 1
                        continue
                    }
                    group.append(item)
                }
                if group.count < 2 { continue }
                if result.items.count + group.count > resultLimit { result.limited = true; return }
                result.items.append(contentsOf: group)
            }
        }
    }

    /// Kept separate so tests can use a disposable Applications folder.
    static func applications(in roots: [URL], cancelled: () -> Bool, progress: (String) -> Void) -> ScanResult {
        var result = ScanResult()
        var visited = Set<Node>()
        var count = 0
        for root in roots {
            if cancelled() { return ScanResult() }
            guard let rs = status(root), canEnter(rs), visited.insert(Node(rs)).inserted else { continue }
            var errors = 0
            guard let apps = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                      options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants], errorHandler: { _, _ in errors += 1; return true }) else {
                result.skipped += 1
                continue
            }
            while !cancelled(), let url = apps.nextObject() as? URL {
                guard url.pathExtension.lowercased() == "app" else { continue }
                guard let app = status(url), canEnter(app), app.st_dev == rs.st_dev else { result.skipped += 1; continue }
                progress("正在统计 " + url.lastPathComponent)
                var incomplete = false
                guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                         errorHandler: { _, _ in incomplete = true; return true }) else { result.skipped += 1; continue }
                var links = Set<Node>()
                var bytes: Int64 = 0
                while !cancelled(), let child = files.nextObject() as? URL {
                    count += 1
                    if count > bundleEntryLimit { result.limited = true; break }
                    guard let s = status(child), s.st_dev == app.st_dev, s.st_flags & UInt32(SF_DATALESS) == 0 else {
                        files.skipDescendants()
                        incomplete = true
                        continue
                    }
                    if s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1 || links.insert(Node(s)).inserted {
                        bytes += s.st_size
                    }
                }
                if cancelled() { return ScanResult() }
                if result.limited { break }
                let detail = appDetail(url)
                if incomplete { result.skipped += 1 }
                if let item = Candidate(url: url, category: .apps, bytes: bytes,
                                        detail: incomplete ? "部分大小 · " + detail : detail) {
                    result.items.append(item)
                } else { result.skipped += 1 }
            }
            result.skipped += errors
            if result.limited { break }
        }
        result.items.sort { $0.bytes > $1.bytes }
        return cancelled() ? ScanResult() : result
    }

    private static func appDetail(_ app: URL) -> String {
        let url = app.appendingPathComponent("Contents/Info.plist")
        let fallback = "未读取到版本信息"
        guard let s = status(url), let snap = Snapshot(s), snap.size <= 4 * 1024 * 1024,
              let fd = openChecked(Entry(url: url, snapshot: snap)) else { return fallback }
        defer { close(fd) }
        var data = Data(count: Int(snap.size))
        let n = data.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard n == data.count, let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return fallback }
        let version = plist["CFBundleShortVersionString"] as? String ?? plist["CFBundleVersion"] as? String
        let parts = [version, plist["CFBundleIdentifier"] as? String].compactMap { $0 }
        return parts.isEmpty ? fallback : parts.joined(separator: " · ")
    }
}
