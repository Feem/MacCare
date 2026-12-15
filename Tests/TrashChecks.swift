import Foundation

/// All moves go to a disposable fixture. This never uses Finder or the real Trash.
func trashChecks(_ home: URL) throws {
    let fm = FileManager.default
    precondition(home.standardizedFileURL != fm.homeDirectoryForCurrentUser.standardizedFileURL)
    let folder = home.appendingPathComponent("Review", isDirectory: true)
    let trash = home.appendingPathComponent(".Trash", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    try fm.createDirectory(at: trash, withIntermediateDirectories: false)
    let service = TrashService(home: home, root: folder)
    var moveCount = 0
    func move(_ path: URL) throws -> URL? {
        precondition(TrashService.inside(path, home) && !TrashService.inside(path, trash))
        let destination = trash.appendingPathComponent(UUID().uuidString)
        moveCount += 1
        try fm.moveItem(at: path, to: destination)
        return destination
    }
    func candidate(_ url: URL, _ category: Category = .large, group: String = "") -> Candidate {
        Candidate(url: url, category: category, bytes: Stamp(url)!.size, detail: "测试样本", group: group)!
    }
    func rejected(_ item: Candidate) {
        let before = moveCount
        let report = service.move(items: [item], ids: [item.id], mover: move)
        precondition(report.moved.isEmpty && !report.errors.isEmpty && before == moveCount)
    }
    func expectRestoreFailure(_ receipt: Receipt) {
        do {
            try TrashService.restore(receipt, home: home)
            preconditionFailure("Restored to an unsafe destination")
        } catch {}
    }
    let bytes = Data("A copy".utf8)
    let first = folder.appendingPathComponent("首份.txt")
    let second = folder.appendingPathComponent("副本.txt")
    try bytes.write(to: first)
    try bytes.write(to: second)
    let files = FileScan.scan(root: folder, category: .duplicates, minimum: 1, cancelled: { false }, progress: { _ in }).items
    precondition(files.count == 2 && files[0].group == files[1].group)
    let all = service.move(items: files, ids: Set(files.map(\.id)), mover: move)
    precondition(all.moved.isEmpty && !all.errors.isEmpty && moveCount == 0)

    let copy = service.move(items: files, ids: [second.path], mover: move)
    precondition(copy.errors.isEmpty && copy.moved.count == 1 && moveCount == 1)
    precondition(fm.fileExists(atPath: first.path) && !fm.fileExists(atPath: second.path))
    let receipt = copy.moved[0]
    let encoded = try JSONEncoder().encode(receipt)
    let roundTrip = try JSONDecoder().decode(Receipt.self, from: encoded)
    let conflict = Data("Keep this new document".utf8)
    try conflict.write(to: second)
    expectRestoreFailure(roundTrip)
    let newData = try Data(contentsOf: second)
    let savedData = try Data(contentsOf: URL(fileURLWithPath: receipt.destination!))
    precondition(newData == conflict && savedData == bytes)
    try fm.moveItem(at: second, to: folder.appendingPathComponent("keep.txt"))
    try TrashService.restore(roundTrip, home: home)
    let restored = try Data(contentsOf: second)
    precondition(restored == bytes)
    expectRestoreFailure(roundTrip)

    // Matching size and a supplied group ID alone must not permit a removal.
    try Data("B copy".utf8).write(to: second)
    let forged = [first, second].map { candidate($0, .duplicates, group: files[0].group) }
    let changed = service.move(items: forged, ids: [second.path], mover: move)
    precondition(changed.moved.isEmpty && !changed.errors.isEmpty && moveCount == 1)
    let stale = candidate(second)
    try conflict.write(to: second)
    rejected(stale)
    let other = home.appendingPathComponent("Review-backup", isDirectory: true)
    try fm.createDirectory(at: other, withIntermediateDirectories: false)
    let outside = other.appendingPathComponent("out.txt")
    try bytes.write(to: outside)
    rejected(candidate(outside))
    let link = folder.appendingPathComponent("shortcut")
    try fm.createSymbolicLink(at: link, withDestinationURL: other)
    rejected(candidate(link.appendingPathComponent("out.txt")))
    let original = candidate(first)
    try fm.moveItem(at: first, to: folder.appendingPathComponent("renamed.txt"))
    try fm.createSymbolicLink(at: first, withDestinationURL: outside)
    rejected(original)
    let valid = candidate(second)
    let unknown = service.move(items: [valid], ids: [outside.path], mover: move)
    precondition(unknown.moved.isEmpty && moveCount == 1)
    let single = service.move(items: [valid], ids: [valid.id], mover: move)
    precondition(single.moved.count == 1 && single.errors.isEmpty && moveCount == 2)
    try TrashService.restore(single.moved[0], home: home)
    let unchanged = try Data(contentsOf: second)
    precondition(unchanged == conflict)

    let cache = home.appendingPathComponent(".codex/cache", isDirectory: true)
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    let tools = cache.appendingPathComponent("codex_apps_tools")
    let unrelated = cache.appendingPathComponent("notes.txt")
    try bytes.write(to: tools)
    try bytes.write(to: unrelated)
    rejected(candidate(unrelated, .ai))
    let allowed = candidate(tools, .ai)
    let ai = service.move(items: [allowed], ids: [allowed.id], mover: move)
    precondition(ai.moved.count == 1 && ai.errors.isEmpty && moveCount == 3)
    try TrashService.restore(ai.moved[0], home: home)
    precondition(fm.fileExists(atPath: tools.path) && fm.fileExists(atPath: unrelated.path))
}
