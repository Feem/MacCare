import Foundation
import Darwin
import CoreServices

struct FileDates: Equatable {
    let modified: Date?
    let created: Date?
    let lastOpened: Date?

    static func read(_ item: Candidate) -> FileDates? {
        var s = stat()
        guard item.url.withUnsafeFileSystemRepresentation({ lstat($0, &s) }) == 0,
              s.st_dev == item.stamp.device, s.st_ino == item.stamp.inode,
              s.st_mode == item.stamp.mode else { return nil }

        // Spotlight may have no recorded use. Filesystem access time also changes
        // during background reads such as duplicate hashing and is not a substitute.
        let lastOpened = MDItemCreate(nil, item.url.path as CFString).flatMap { record -> Date? in
            guard let used = MDItemCopyAttribute(record, kMDItemLastUsedDate) as? Date else { return nil }
            let changed = MDItemCopyAttribute(record, kMDItemFSContentChangeDate) as? Date
            return recordedUse(used, changed: changed) {
                let count = MDItemCopyAttribute(record, "kMDItemUseCount" as CFString) as? NSNumber
                let history = MDItemCopyAttribute(record, "kMDItemUsedDates" as CFString) as? [Date]
                return (count?.intValue ?? 0) > 0 || history?.isEmpty == false
            }
        }
        guard item.stamp == Stamp(item.url) else { return nil }

        func date(_ value: timespec) -> Date {
            Date(timeIntervalSince1970: Double(value.tv_sec) + Double(value.tv_nsec) / 1_000_000_000)
        }
        let birth = s.st_birthtimespec
        return FileDates(modified: date(s.st_mtimespec),
                         created: birth.tv_sec == 0 && birth.tv_nsec == 0 ? nil : date(birth),
                         lastOpened: lastOpened)
    }

    // For an unindexed path, Spotlight may synthesize a last-used value equal
    // to the modification date, even for a new file that was never opened.
    static func recordedUse(_ used: Date, changed: Date?, hasHistory: () -> Bool) -> Date? {
        if used == changed && !hasHistory() { return nil }
        return used
    }
}
