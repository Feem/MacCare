import Foundation

func fileChecks(_ home: URL) throws {
    let fm = FileManager.default
    func directory(_ path: String) throws -> URL {
        let url = home.appendingPathComponent(path, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    let folder = try directory("Files")
    let sub = try directory("Files/项目")
    let outside = try directory("Elsewhere")
    let first = folder.appendingPathComponent("a.txt")
    let second = sub.appendingPathComponent("b.txt")
    let data = Data("abc".utf8)
    try data.write(to: first)
    try data.write(to: second)
    try Data("xyz".utf8).write(to: folder.appendingPathComponent("different.txt"))
    try Data().write(to: folder.appendingPathComponent("empty"))
    try data.write(to: folder.appendingPathComponent(".hidden.txt"))
    for dir in [".internal", "Library", "Demo.app", "Sample.photoslibrary"] {
        let location = try directory("Files/" + dir)
        try data.write(to: location.appendingPathComponent("ignored"))
    }
    let elsewhere = outside.appendingPathComponent("external.txt")
    try data.write(to: elsewhere)
    try fm.createSymbolicLink(at: folder.appendingPathComponent("linked-dir"), withDestinationURL: outside)
    try fm.createSymbolicLink(at: folder.appendingPathComponent("linked-file"), withDestinationURL: elsewhere)
    try fm.linkItem(at: elsewhere, to: folder.appendingPathComponent("hardlink"))
    let big = Data(repeating: 13, count: 512 * 1024 + 9)
    try big.write(to: folder.appendingPathComponent("big1.bin"))
    try big.write(to: folder.appendingPathComponent("big2.bin"))
    var altered = big
    altered[altered.count - 1] = 14
    try altered.write(to: sub.appendingPathComponent("big3.bin"))
    func scan(_ category: Category, _ threshold: Int64 = 0) -> ScanResult {
        FileScan.scan(root: folder, category: category, minimum: threshold, cancelled: { false }, progress: { _ in })
    }
    let large = scan(.large)
    precondition(large.items.count == 6 && large.items.first?.bytes == Int64(big.count))
    precondition(scan(.large, Int64(big.count)).items.count == 3)
    precondition(scan(.large, Int64(big.count + 1)).items.isEmpty)
    let duplicates = scan(.duplicates)
    let groups = Dictionary(grouping: duplicates.items, by: \.group)
    let knownHash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    precondition(groups.count == 2 && groups.values.allSatisfy { $0.count == 2 })
    precondition(groups[knownHash]?.count == 2 && duplicates.items.first?.bytes == Int64(big.count))
    precondition(scan(.duplicates, 4).items.count == 2)
    precondition(FileScan.matchesDigest(first, hex: knownHash))
    precondition(!FileScan.matchesDigest(folder.appendingPathComponent("linked-file"), hex: knownHash))
    precondition(!FileScan.matchesDigest(elsewhere, hex: knownHash))
    try Data("def".utf8).write(to: second)
    precondition(!FileScan.matchesDigest(second, hex: knownHash))
    precondition(scan(.duplicates).items.count == 2)
    let linkedRoot = folder.appendingPathComponent("linked-dir")
    precondition(FileScan.scan(root: linkedRoot, category: .large, minimum: 1, cancelled: { false }, progress: { _ in }).items.isEmpty)
    var interrupted = false
    let stopped = FileScan.scan(root: folder, category: .duplicates, minimum: 1, cancelled: { interrupted }, progress: { _ in interrupted = true })
    precondition(stopped.items.isEmpty && interrupted)
    let apps = try directory("Applications")
    let bundle = try directory("Applications/Example.app/Contents")
    let properties: [String: String] = ["CFBundleShortVersionString": "1.2.3", "CFBundleIdentifier": "org.example.Fixture"]
    let plist = try PropertyListSerialization.data(fromPropertyList: properties, format: .binary, options: 0)
    try plist.write(to: bundle.appendingPathComponent("Info.plist"))
    let resource = bundle.appendingPathComponent("file")
    try data.write(to: resource)
    try fm.linkItem(at: resource, to: bundle.appendingPathComponent("link"))
    try fm.createSymbolicLink(at: bundle.appendingPathComponent("alias"), withDestinationURL: folder)
    _ = try directory("Applications/Another/Nested.app")
    try fm.createSymbolicLink(at: apps.appendingPathComponent("Linked.app"), withDestinationURL: outside)
    let inventory = FileScan.applications(in: [apps, apps], cancelled: { false }, progress: { _ in })
    precondition(inventory.items.count == 1 && inventory.items[0].bytes == Int64(plist.count + data.count))
    precondition(inventory.items[0].detail == "1.2.3 · org.example.Fixture")
}
