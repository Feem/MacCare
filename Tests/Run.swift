import Foundation
@main
struct Run {
    static func main() throws {
        let fm = FileManager.default
        let workspace = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        let root = workspace.appendingPathComponent("CareChecks-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        func fixture(_ name: String) throws -> URL {
            let home = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: home, withIntermediateDirectories: false)
            return home
        }
        pulseChecks(); print("PASS  CPU interval / RSS / app trees / PID reuse / ranking")
        quitChecks(); print("PASS  graceful quit eligibility")
        try scanChecks(fixture("cache")); print("PASS  cache rules / limits / symlinks")
        try fileChecks(fixture("files")); print("PASS  file, duplicate, and app inventory")
        try dateChecks(fixture("dates")); print("PASS  file dates / missing usage / replaced items / folders")
        try trashChecks(fixture("trash")); print("PASS  move / preserve / restore / collision")
    }
}
