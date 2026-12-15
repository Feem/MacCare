import Foundation
import Darwin

func dateChecks(_ home: URL) throws {
    let fm = FileManager.default
    let url = home.appendingPathComponent("日期样本.txt")
    let original = home.appendingPathComponent("原文件.txt")
    let data = Data("metadata".utf8)
    try data.write(to: url)
    let accessed = 1_267_891_234
    let modified = 1_689_123_456
    let times = [timeval(tv_sec: accessed, tv_usec: 0), timeval(tv_sec: modified, tv_usec: 0)]
    precondition(utimes(url.path, times) == 0)
    let candidate = Candidate(url: url, category: .large, bytes: Int64(data.count), detail: "")!
    let dates = FileDates.read(candidate)!
    let attributes = try fm.attributesOfItem(atPath: url.path)
    let expectedBirth = attributes[.creationDate] as! Date
    precondition(dates.modified == Date(timeIntervalSince1970: Double(modified)))
    precondition(abs(dates.created!.timeIntervalSince(expectedBirth)) < 0.001)
    precondition(dates.lastOpened != Date(timeIntervalSince1970: Double(accessed)))
    let used = Date(timeIntervalSince1970: Double(modified + 60))
    precondition(FileDates.recordedUse(used, changed: dates.modified) { false } == used)
    precondition(FileDates.recordedUse(used, changed: used) { false } == nil)
    precondition(FileDates.recordedUse(used, changed: used) { true } == used)
    precondition(FileDates.recordedUse(used, changed: nil) { false } == used)

    // Same path and byte length must not make a replacement look like the scanned item.
    try fm.moveItem(at: url, to: original)
    precondition(FileDates.read(candidate) == nil)
    try data.write(to: url)
    precondition(FileDates.read(candidate) == nil)
    let replacement = Candidate(url: url, category: .large, bytes: Int64(data.count), detail: "")!
    try fm.removeItem(at: url)
    try fm.createSymbolicLink(at: url, withDestinationURL: original)
    precondition(FileDates.read(replacement) == nil)

    let folder = home.appendingPathComponent("时间目录", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    let directory = Candidate(url: folder, category: .caches, bytes: 0, detail: "")!
    precondition(FileDates.read(directory)?.modified != nil)
}
