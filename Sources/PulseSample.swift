import Darwin
import Foundation

/// Read only process accounting data. Never ask for arguments, environments or task ports.
enum PulseSample {
    // proc_taskinfo reports Mach ticks. On Apple Silicon these are not nanoseconds.
    private static let nanosPerTick: Double = {
        var scale = mach_timebase_info_data_t()
        guard mach_timebase_info(&scale) == KERN_SUCCESS, scale.denom != 0 else { return 1 }
        return Double(scale.numer) / Double(scale.denom)
    }()

    static func read() -> ProcessFrame {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let points = processIDs().compactMap(point)
        let end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        // Use the middle of this sweep, so slow UI refreshes don't skew CPU percentages.
        return ProcessFrame(time: (Double(start) + Double(end)) / 2_000_000_000, points: points)
    }

    private static func processIDs() -> ArraySlice<Int32> {
        var capacity = max(256, Int(proc_listallpids(nil, 0)) + 64)
        while true {
            var ids = [Int32](repeating: 0, count: capacity)
            let count = ids.withUnsafeMutableBytes { buffer in
                Int(proc_listallpids(buffer.baseAddress, Int32(buffer.count)))
            }
            guard count > 0 else { return [] }
            if count < capacity || capacity >= 131_072 { return ids.prefix(count) }
            capacity *= 2
        }
    }

    static func point(_ pid: Int32) -> ProcessPoint? {
        guard pid > 0 else { return nil }
        // A single syscall pairs counters and start time, even when a PID is rapidly reused.
        var info = proc_taskallinfo()
        let bytes = Int32(MemoryLayout<proc_taskallinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, bytes) == bytes,
              info.pbsd.pbi_pid == UInt32(pid), info.pbsd.pbi_start_tvsec > 0 else { return nil }
        let bsd = info.pbsd
        let start = bsd.pbi_start_tvsec * 1_000_000 + bsd.pbi_start_tvusec
        let ticks = info.ptinfo.pti_total_user + info.ptinfo.pti_total_system
        return ProcessPoint(key: ProcessKey(pid: pid, start: start),
                            ppid: Int32(clamping: bsd.pbi_ppid), uid: bsd.pbi_uid,
                            name: displayName(bsd, pid), nanos: UInt64(Double(ticks) * nanosPerTick),
                            rss: info.ptinfo.pti_resident_size)
    }

    private static func displayName(_ bsd: proc_bsdinfo, _ pid: Int32) -> String {
        let name = withUnsafeBytes(of: bsd.pbi_name) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        if !name.isEmpty && name.utf8.count < MemoryLayout.size(ofValue: bsd.pbi_name) - 1 {
            return name
        }
        // Long browser helper names can lose the renderer/GPU suffix in pbi_name.
        var path = [UInt8](repeating: 0, count: 4096)
        let size = path.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        if size > 0 {
            let bytes = path.prefix(Int(size)).prefix { $0 != 0 }
            if let base = bytes.split(separator: 47).last { return String(decoding: base, as: UTF8.self) }
        }
        if !name.isEmpty { return name }
        let short = withUnsafeBytes(of: bsd.pbi_comm) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        return short.isEmpty ? "PID \(pid)" : short
    }
}
