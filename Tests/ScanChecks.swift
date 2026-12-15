import Foundation

func scanChecks(_ home: URL) throws {
    let fm = FileManager.default
    let fixture = home.appendingPathComponent("FixtureHome", isDirectory: true)
    try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
    let base = fixture.standardizedFileURL
    func at(_ path: String) -> URL { base.appendingPathComponent(path) }
    func file(_ path: String, _ bytes: Int = 10, old: Bool = false) throws {
        let url = at(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 97, count: bytes).write(to: url)
        if old {
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -32 * 86400)], ofItemAtPath: url.path)
        }
    }
    func link(_ path: String, _ target: String) throws {
        try fm.createDirectory(at: at(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: at(path), withDestinationURL: at(target))
    }
    func scan(_ category: Category) -> [Candidate] {
        let result = CleanerScan.scan(home: base, category: category, cancelled: { false }, progress: { _ in })
        precondition(!result.limited)
        for item in result.items {
            precondition(item.category == category && CleanerScan.permits(item.url, home: base, category: category))
        }
        return result.items
    }
    try file("Library/Caches/org.example.test/data", 30)
    try fm.linkItem(at: at("Library/Caches/org.example.test/data"), to: at("Library/Caches/org.example.test/link"))
    try file("Library/Caches/org.example.test/嵌套/.cache", 18)
    try file("Library/Caches/com.apple.Important/data")
    try file("Library/Caches/org.mozilla.firefox/cache.db")
    try file("Library/Caches/com.jetbrains.idea/history")
    try file("Library/Caches/com.example.file")
    try file("Library/Caches/pip/http/download", 45)
    try file("Elsewhere/valuable", 201)
    try link("Library/Caches/org.example.test/indirect", "Elsewhere")
    try link("Library/Caches/com.example.other", "Elsewhere")
    let app = scan(.caches)
    precondition(app.count == 1 && app[0].bytes == 48)
    precondition(!CleanerScan.permits(at("Library/Caches/org.example.test/data"), home: base, category: .caches))
    precondition(!CleanerScan.permits(at("Library/Caches/com.apple.Important"), home: base, category: .caches))
    precondition(!CleanerScan.permits(at("Library/Caches/pip"), home: base, category: .caches))
    precondition(!CleanerScan.permits(at("Library/Caches/org.example.test/../org.example.test"), home: base, category: .caches))
    try file("Library/Logs/Client/current.log")
    try file("Library/Logs/Client/old.log.1.gz", old: true)
    try file("Library/Logs/Crash/old.ips", old: true)
    try file("Library/Logs/old.txt", old: true)
    try file("Elsewhere/unrelated.log", old: true)
    try link("Library/Logs/Outside", "Elsewhere")
    precondition(Set(scan(.logs).map { $0.url.lastPathComponent }) == ["old.log.1.gz", "old.ips"])
    try file("Library/Developer/Xcode/DerivedData/Test-abc/Build/test.o", 60)
    try file("Library/Developer/Xcode/Archives/Test.xcarchive/archive")
    try file(".npm/_cacache/download", 5)
    precondition(scan(.developer).map(\.bytes) == [60, 45, 5])
    try file(".codex/cache/codex_apps_tools/t", 41)
    try file(".codex/cache/codex_apps_server_info", 33)
    try file(".codex/sessions/chat")
    try file(".claude/stats-cache.json", 13)
    try file(".claude/projects/Project/latest")
    try file(".ollama/models/real-model")
    try link(".gemini/antigravity-browser-profile", "Elsewhere")
    try file("Elsewhere/Default/Cache/test")
    precondition(scan(.ai).map(\.bytes) == [41, 33, 13])
    precondition(!CleanerScan.permits(at(".codex/cache"), home: base, category: .ai))
    let wechat = "Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/com.tencent.xinWeChat/2.0b4.0.9"
    try file(wechat + "/Account/Message/MessageTemp/附件", 70)
    try file(wechat + "/Account/Message/Database/chats", 200)
    try link(wechat + "/Linked/Message", "Elsewhere")
    try file("Elsewhere/MessageTemp/attachment")
    let wechatItems = scan(.wechat)
    precondition(wechatItems.count == 1 && wechatItems.first?.bytes == 70)
    precondition(!CleanerScan.permits(at(wechat + "/Account/Message"), home: base, category: .wechat))
    try file("Downloads/Installer.DMG", 120)
    try file("Downloads/Keep.zip")
    try file("Downloads/Folder/Hidden.pkg")
    try file("Downloads/Folder.pkg/File")
    try fm.linkItem(at: at("Elsewhere/valuable"), to: at("Downloads/Hardlink.pkg"))
    try link("Downloads/Linked.xip", "Elsewhere/valuable")
    precondition(scan(.installers).map(\.bytes) == [120])
    var cancel = false
    let interrupted = CleanerScan.scan(home: base, category: .caches, cancelled: { cancel }, progress: { _ in cancel = true })
    precondition(cancel && interrupted.items.isEmpty && !interrupted.limited)
    precondition(scan(.overview).isEmpty)
}
