import Darwin
import Foundation

/// Read-only rules. No file contents are opened. A candidate is either a single file,
/// a dedicated cache directory, or one build directory, never the whole search root.
enum CleanerScan {
    private static let caches = "Library/Caches"
    private static let derived = "Library/Developer/Xcode/DerivedData"
    private static let wechat = "Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/com.tencent.xinWeChat/2.0b4.0.9"

    private static let developer = [
        "Library/Caches/CocoaPods": "CocoaPods 下载缓存",
        "Library/Caches/Homebrew/downloads": "Homebrew 下载缓存",
        "Library/Caches/pip": "pip 下载缓存",
        "Library/Caches/go-build": "Go 编译缓存",
        "Library/Caches/Yarn": "Yarn 下载缓存",
        ".cache/uv": "uv 下载与构建缓存",
        ".npm/_cacache": "npm 下载缓存"
    ]
    private static let ai = [
        ".codex/cache/codex_apps_tools": "Codex · 工具目录缓存",
        ".codex/cache/codex_apps_server_info": "Codex · 服务信息缓存",
        ".claude/stats-cache.json": "Claude · 统计缓存",
        ".claude/mcp-needs-auth-cache.json": "Claude · 连接状态缓存",
        ".claude/plugins/install-counts-cache.json": "Claude · 插件安装计数缓存",
        ".gemini/antigravity-browser-profile/Default/Cache": "Gemini · 网页缓存",
        ".gemini/antigravity-browser-profile/Default/Code Cache": "Gemini · 网页代码缓存",
        ".gemini/antigravity-browser-profile/Default/GPUCache": "Gemini · GPU 缓存"
    ]

    // Leave system-managed caches, model stores, browser profiles, editor state and
    // IDE local history alone. Limit generic matches to bundle-like directory names.
    private static func applicationCache(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard let domain = lower.split(separator: ".").first,
              ["com", "org", "net", "io", "cn", "app", "dev", "co", "me", "ai", "us", "im", "cc"].contains(String(domain)),
              lower.contains("."), !lower.hasPrefix("."), !lower.hasSuffix("."), !lower.contains(".."),
              !lower.hasPrefix("com.apple"), !lower.hasPrefix("com.microsoft.edgemac") else { return false }
        return !["webkit", "safari", "chrome", "chromium", "mozilla", "firefox", "brave", "opera",
                 "vivaldi", "browser", "jetbrains", "androidstudio", "vscode", "visualstudiocode",
                 "cursor", "windsurf", "huggingface", "ollama", "lmstudio", "model", "docker",
                 "keychain", "password", "backup", "onedrive", "dropbox", "swiftpm"].contains(where: lower.contains)
    }

    private static func logName(_ filename: String) -> Bool {
        var name = filename.lowercased()
        if name.hasSuffix(".gz") { name.removeLast(3) }
        if [".log", ".ips", ".crash"].contains(where: name.hasSuffix) { return true }
        guard let suffix = name.range(of: ".log.", options: .backwards)?.upperBound else { return false }
        return suffix < name.endIndex && name[suffix...].allSatisfy(\.isNumber)
    }

    /// Pure path check, also usable before restoring a missing item from Trash.
    static func permits(_ url: URL, home: URL, category: Category) -> Bool {
        guard url.isFileURL, home.isFileURL, url.host == home.host else { return false }
        let all = url.pathComponents, root = home.pathComponents
        guard root.count > 1, all.count > root.count, all.starts(with: root),
              !all.dropFirst().contains(where: { $0 == "." || $0 == ".." || $0.contains("/") || $0.utf8.contains(0) })
        else { return false }
        let parts = Array(all.dropFirst(root.count))
        return matches(parts, category)
    }

    private static func matches(_ parts: [String], _ category: Category) -> Bool {
        guard let name = parts.last, !name.hasPrefix(".") else { return false }
        let path = parts.joined(separator: "/")
        switch category {
        case .caches:
            return parts.count == 3 && path.hasPrefix(caches + "/") && applicationCache(name)
        case .logs:
            return path.hasPrefix("Library/Logs/") && !parts.contains(where: { $0.hasPrefix(".") }) && logName(name)
        case .developer:
            return developer[path] != nil || (parts.count == 5 && path.hasPrefix(derived + "/"))
        case .ai:
            return ai[path] != nil
        case .wechat:
            return parts.count == wechat.split(separator: "/").count + 3 && path.hasPrefix(wechat + "/")
                && !parts[parts.count - 3].hasPrefix(".") && parts.suffix(2) == ["Message", "MessageTemp"]
        case .installers:
            return parts.count == 2 && parts.first == "Downloads"
                && [".dmg", ".pkg", ".xip"].contains(where: name.lowercased().hasSuffix)
        default:
            return false
        }
    }

    static func scan(home: URL, category: Category, cancelled: () -> Bool,
                     progress: (String) -> Void) -> ScanResult {
        var result = ScanResult()
        if cancelled() { return result }
        var remaining = 500_000
        let deadline = DispatchTime.now().uptimeNanoseconds + 45_000_000_000
        let cutoff = time(nil) - 30 * 24 * 60 * 60
        func stopped() -> Bool {
            if cancelled() || result.limited { return true }
            if remaining <= 0 || result.items.count >= 5000 || DispatchTime.now().uptimeNanoseconds >= deadline {
                result.limited = true
                return true
            }
            return false
        }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let homeFD = open(home.path, flags)
        guard homeFD >= 0 else { result.skipped += 1; return result }
        defer { close(homeFD) }
        var root = stat()
        guard fstat(homeFD, &root) == 0 else { result.skipped += 1; return result }

        // Never follow aliases through a fixed path. Missing optional roots are normal.
        func directory(_ path: String, _ body: (Int32) -> Void) {
            var fd = homeFD
            defer { if fd != homeFD { close(fd) } }
            for part in path.split(separator: "/") {
                guard !stopped() else { return }
                let next = openat(fd, String(part), flags)
                guard next >= 0 else {
                    if errno != ENOENT { result.skipped += 1 }
                    return
                }
                if fd != homeFD { close(fd) }
                fd = next
                var info = stat()
                guard fstat(fd, &info) == 0, info.st_dev == root.st_dev else { result.skipped += 1; return }
            }
            body(fd)
        }

        // Children are opened relative to a pinned parent descriptor. Never traverse
        // symbolic links, nested volumes, or an entry swapped between stat and open.
        func openChild(_ fd: Int32, _ name: String, _ previous: stat) -> Int32? {
            let child = openat(fd, name, flags)
            guard child >= 0 else { return nil }
            var current = stat()
            guard fstat(child, &current) == 0, current.st_dev == root.st_dev, current.st_ino == previous.st_ino,
                  current.st_flags & UInt32(SF_DATALESS) == 0 else {
                close(child)
                return nil
            }
            return child
        }

        func list(_ fd: Int32, measuring: Bool = false, _ body: (String, stat) -> Bool) -> Bool {
            let copy = dup(fd)
            guard copy >= 0 else { return false }
            guard let stream = fdopendir(copy) else { close(copy); return false }
            defer { closedir(stream) }
            while !stopped() {
                errno = 0
                guard let row = readdir(stream) else { return errno == 0 }
                let count = Int(row.pointee.d_namlen)
                guard let name = withUnsafeBytes(of: &row.pointee.d_name, { bytes in
                    String(bytes: bytes.prefix(count), encoding: .utf8)
                }) else { return false }
                if name == "." || name == ".." { continue }
                remaining -= 1
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    if errno == ENOENT { continue }
                    if measuring { return false }
                    result.skipped += 1
                    continue
                }
                if info.st_mode & S_IFMT == S_IFLNK { continue }
                if info.st_dev != root.st_dev || info.st_flags & UInt32(SF_DATALESS) != 0 {
                    if measuring { return false }
                    result.skipped += 1
                    continue
                }
                if !body(name, info) { return false }
            }
            return false
        }

        var linkedInodes = Set<ino_t>()
        func measure(_ fd: Int32, _ name: String, _ info: stat, depth: Int) -> Int64? {
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                if info.st_nlink > 1 && !linkedInodes.insert(info.st_ino).inserted { return 0 }
                return max(0, info.st_size)
            case S_IFDIR:
                guard depth < 64, let child = openChild(fd, name, info) else { return nil }
                defer { close(child) }
                var total: Int64 = 0
                let complete = list(child, measuring: true) { item, metadata in
                    guard let n = measure(child, item, metadata, depth: depth + 1), n <= Int64.max - total else { return false }
                    total += n
                    return true
                }
                return complete ? total : nil
            default:
                return nil
            }
        }

        func offer(_ fd: Int32, _ parts: [String], _ info: stat, _ detail: String) {
            guard !stopped(), matches(parts, category), let name = parts.last, info.st_dev == root.st_dev,
                  info.st_uid == getuid(), info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_HIDDEN | SF_DATALESS) == 0 else { return }
            let kind = info.st_mode & S_IFMT
            if kind == S_IFREG && info.st_nlink != 1 { return }
            switch category {
            case .logs:
                guard kind == S_IFREG, info.st_mtimespec.tv_sec < cutoff else { return }
            case .installers:
                guard kind == S_IFREG else { return }
            case .ai:
                guard kind == S_IFDIR || kind == S_IFREG else { return }
            default:
                guard kind == S_IFDIR else { return }
            }
            if kind == S_IFDIR { progress(name) }
            linkedInodes.removeAll(keepingCapacity: true)
            guard let size = measure(fd, name, info, depth: 0) else {
                if !stopped() { result.skipped += 1 }
                return
            }
            guard size > 0, !stopped() else { return }
            let url = home.appendingPathComponent(parts.joined(separator: "/"), isDirectory: kind == S_IFDIR)
            if let item = Candidate(url: url, category: category, bytes: size, detail: detail),
               item.stamp.inode == info.st_ino, item.stamp.device == info.st_dev,
               item.stamp.mode == info.st_mode, item.stamp.user == info.st_uid,
               item.stamp.seconds == info.st_mtimespec.tv_sec, item.stamp.nanos == info.st_mtimespec.tv_nsec {
                result.items.append(item)
            } else {
                result.skipped += 1
            }
        }

        func single(_ path: String, _ detail: String) {
            let parts = path.components(separatedBy: "/")
            directory(parts.dropLast().joined(separator: "/")) { fd in
                var info = stat()
                guard let leaf = parts.last else { return }
                if fstatat(fd, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0 {
                    offer(fd, parts, info, detail)
                } else if errno != ENOENT { result.skipped += 1 }
            }
        }

        func discover(_ fd: Int32, _ parts: [String], _ depth: Int) {
            let complete = list(fd) { name, info in
                if name.hasPrefix(".") { return true }
                let isFolder = info.st_mode & S_IFMT == S_IFDIR
                switch category {
                case .logs where isFolder:
                    if depth >= 12 { result.skipped += 1; return true }
                    guard let child = openChild(fd, name, info) else { result.skipped += 1; return true }
                    defer { close(child) }
                    discover(child, parts + [name], depth + 1)
                case .logs:
                    offer(fd, parts + [name], info, "超过 30 天未修改的日志")
                case .caches:
                    offer(fd, parts + [name], info, "应用缓存 · 建议先退出对应应用")
                case .installers:
                    offer(fd, parts + [name], info, "下载目录 · 请确认不再需要安装包")
                case .developer:
                    offer(fd, parts + [name], info, "Xcode 构建产物 · 下次需重新编译")
                case .wechat where isFolder:
                    single(wechat + "/" + name + "/Message/MessageTemp", "微信临时消息目录 · 请先确认重要附件已另存")
                default: break
                }
                return true
            }
            if !complete && !stopped() { result.skipped += 1 }
        }

        let searchRoot: String?
        switch category {
        case .caches: searchRoot = caches
        case .logs: searchRoot = "Library/Logs"
        case .developer: searchRoot = derived
        case .installers: searchRoot = "Downloads"
        case .wechat: searchRoot = wechat
        case .ai: searchRoot = nil
        default: return result
        }
        if let path = searchRoot {
            directory(path) { discover($0, path.components(separatedBy: "/"), 0) }
        }
        if category == .developer || category == .ai {
            let rules = category == .developer ? developer : ai
            for (path, detail) in rules.sorted(by: { $0.key < $1.key }) {
                if stopped() { break }
                single(path, detail)
            }
        }
        result.items.sort { $0.bytes == $1.bytes ? $0.url.path < $1.url.path : $0.bytes > $1.bytes }
        return result
    }
}
