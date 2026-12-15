import Foundation

struct ProcessKey: Hashable {
    let pid: Int32
    let start: UInt64
}
struct ProcessPoint {
    let key: ProcessKey
    let ppid: Int32
    let uid: UInt32
    let name: String
    let nanos: UInt64
    let rss: UInt64
}
struct ProcessFrame {
    let time: Double
    let points: [ProcessPoint]
}

enum RankMetric: String, CaseIterable {
    case cpu = "CPU"
    case memory = "内存"
}
struct PulseRow: Identifiable {
    let id: ProcessKey
    let name: String
    let target: AppTarget?
    let owner: AppTarget?
    let cpu: Double?
    let rss: UInt64
    let children: [PulseRow]
    var hotIntervals = 0
    var hot: Bool { hotIntervals >= 3 }
    var cpuLabel: String { cpu.map { String(format:"%.1f%%", $0) } ?? "采样中" }
    var sizeLabel: String { human(Int64(clamping: rss)) }
    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) ||
        String(id.pid).contains(query) || (owner?.name.localizedCaseInsensitiveContains(query) ?? false)
        || children.contains { $0.matches(query) }
    }
    static func order(_ rows: [PulseRow], by metric: RankMetric) -> [PulseRow] {
        rows.sorted {
            let a = $0.cpu ?? -1, b = $1.cpu ?? -1
            if metric == .cpu && a != b { return a > b }
            if $0.rss != $1.rss { return $0.rss > $1.rss }
            if a != b { return a > b }
            return $0.id.pid < $1.id.pid
        }
    }
}

struct Rankings {
    var apps = [PulseRow]()
    var processes = [PulseRow]()
    var sampled = false

    // CPU is interval work divided by elapsed time. A single busy core equals 100%.
    static func measure(_ frame: ProcessFrame, after old: ProcessFrame?, targets: [AppTarget],
                        last: Rankings = Rankings()) -> Rankings {
        let elapsed = old.map { frame.time - $0.time } ?? 0
        let valid = elapsed > 0 && elapsed < 12
        let prior = Dictionary((old?.points ?? []).map { ($0.key,$0) }, uniquingKeysWith: { a,_ in a })
        let points = Dictionary(frame.points.map { ($0.key.pid, $0) }, uniquingKeysWith: { a,_ in a })
        let apps = Dictionary(targets.map { ($0.key, $0) }, uniquingKeysWith: { a,_ in a })
        let lastProcesses = Dictionary(uniqueKeysWithValues: last.processes.map { ($0.id,$0.hotIntervals) })
        let lastApps = Dictionary(uniqueKeysWithValues: last.apps.map { ($0.id,$0.hotIntervals) })
        func count(_ cpu: Double?, _ previous: Int?) -> Int {
            (cpu ?? 0) >= 60 ? min(3, (previous ?? 0) + 1) : 0
        }
        // Use the closest registered app, never a text match on command or process names.
        func owner(of point: ProcessPoint) -> AppTarget? {
            var cursor = point
            var seen = Set<Int32>()
            while seen.insert(cursor.key.pid).inserted {
                if let target = apps[cursor.key] { return target }
                guard cursor.ppid > 1, let parent = points[cursor.ppid],
                      parent.uid == point.uid, parent.key.start <= cursor.key.start else { break }
                cursor = parent
            }
            return nil
        }
        var processes: [PulseRow] = []
        var groups = [ProcessKey:[PulseRow]]()
        for p in points.values {
            let app = owner(of:p)
            var cpu: Double?
            if valid, let prev = prior[p.key], p.nanos >= prev.nanos {
                cpu = Double(p.nanos - prev.nanos) / 10_000_000 / elapsed
            }
            let row = PulseRow(id:p.key, name:p.name, target:apps[p.key], owner:app,
                               cpu:cpu, rss:p.rss, children:[], hotIntervals:count(cpu, lastProcesses[p.key]))
            processes.append(row)
            if let app { groups[app.key, default: []].append(row) }
        }
        let appRows = groups.compactMap { key, members -> PulseRow? in
            guard let app = apps[key] else { return nil }
            let values = members.compactMap(\.cpu)
            let cpu: Double? = values.isEmpty ? nil : values.reduce(0,+)
            let bytes = members.reduce(UInt64(0)) { $0 &+ $1.rss }
            return PulseRow(id:key, name:app.name, target:app, owner:app, cpu:cpu, rss:bytes,
                            children:members, hotIntervals:count(cpu,lastApps[key]))
        }
        return Rankings(apps:appRows,processes:processes,sampled:valid)
    }
}
