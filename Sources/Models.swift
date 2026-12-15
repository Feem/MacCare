import Foundation
import Darwin

enum Category: String, CaseIterable, Identifiable, Codable {
    case overview, caches, logs, developer, ai, wechat, installers, large, duplicates, apps, monitor, history
    var id: String { rawValue }
    static let quick: [Category] = [.caches, .logs, .developer, .ai]
    var folderScan: Bool { self == .large || self == .duplicates }
    var title: String {
        switch self {
        case .overview: return "智能呵护"
        case .caches: return "应用缓存"
        case .logs: return "过期日志"
        case .developer: return "开发缓存"
        case .ai: return "AI 工具"
        case .wechat: return "微信临时文件"
        case .installers: return "安装包"
        case .large: return "大文件"
        case .duplicates: return "重复文件"
        case .apps: return "应用管理"
        case .monitor: return "系统优化"
        case .history: return "清理记录"
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "sparkles"
        case .caches: return "square.stack.3d.up.fill"
        case .logs: return "doc.text.fill"
        case .developer: return "hammer.fill"
        case .ai: return "cpu"
        case .wechat: return "bubble.left.and.bubble.right.fill"
        case .installers: return "shippingbox.fill"
        case .large: return "externaldrive.fill"
        case .duplicates: return "doc.on.doc.fill"
        case .apps: return "square.grid.2x2.fill"
        case .monitor: return "waveform.path.ecg"
        case .history: return "clock.arrow.circlepath"
        }
    }
    var hint: String {
        switch self {
        case .overview: return "检查应用缓存、过期日志、开发缓存和 AI 工具缓存。"
        case .caches: return "检查用户资源库中的缓存。移除前请退出对应应用，部分内容会重新下载。"
        case .logs: return "查找用户日志目录中超过 30 天的日志。排查故障时可保留相关文件。"
        case .developer: return "查找构建和开发工具缓存。再次构建时可能需要重新编译或下载。"
        case .ai: return "检查 Codex、Claude 等工具的特定缓存路径，跳过对话、配置和本地模型。"
        case .wechat: return "只查找旧版微信容器中的 MessageTemp。临时目录也可能含未保存的附件。"
        case .installers: return "查找下载目录顶层的 DMG、PKG 和 XIP 安装包。请先推出挂载的磁盘映像。"
        case .large: return "按逻辑大小查找所选文件夹中的大文件，跳过隐藏项目和软件包。"
        case .duplicates: return "按大小分组并校验文件内容。每组必须保留至少一份，扫描时会读取文件。"
        case .apps: return "检查系统与个人应用程序目录。只移走所选应用本体，保留个人数据和偏好设置。"
        case .monitor: return "查看应用和进程的资源占用，按需退出应用。"
        case .history: return "仅在本机记录轻理移走的项目。清空废纸篓后无法恢复。"
        }
    }
}

struct Stamp: Codable, Hashable {
    let device: Int32
    let inode: UInt64
    let mode: UInt16
    let user: UInt32
    let size: Int64
    let seconds: Int64
    let nanos: Int64
    let links: UInt16
    var folder: Bool { mode & S_IFMT == S_IFDIR }
    init?(_ url: URL) {
        var st = stat()
        guard url.isFileURL, url.withUnsafeFileSystemRepresentation({ lstat($0, &st) }) == 0,
              [S_IFREG, S_IFDIR].contains(st.st_mode & S_IFMT) else { return nil }
        device = st.st_dev; inode = st.st_ino; user = st.st_uid; mode = st.st_mode
        size = st.st_size; links = st.st_nlink
        seconds = Int64(st.st_mtimespec.tv_sec); nanos = Int64(st.st_mtimespec.tv_nsec)
    }
    func sameObject(_ other: Stamp?) -> Bool {
        guard let other else { return false }
        return device == other.device && inode == other.inode && user == other.user && folder == other.folder
    }
}

struct Candidate: Identifiable, Hashable {
    let url: URL
    let category: Category
    let bytes: Int64
    let detail: String
    let group: String
    let stamp: Stamp
    var id: String { url.path }
    init?(url: URL, category: Category, bytes: Int64, detail: String, group: String = "") {
        let path = url.standardizedFileURL
        guard let stamp = Stamp(path) else { return nil }
        self.url = path; self.category = category; self.bytes = bytes
        self.detail = detail; self.group = group; self.stamp = stamp
    }
}

struct ScanResult {
    var items: [Candidate] = []
    var skipped = 0
    var limited = false
    init() {}
}

func human(_ bytes: Int64) -> String {
    if bytes == 0 { return "0 B" }
    return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
