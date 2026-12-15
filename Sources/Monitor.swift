import SwiftUI
import Darwin
import IOKit.ps

/// A single read-only sample. Keep counters in memory only while the panel is open.
private struct SystemSample {
    struct Capacity {
        let used: UInt64
        let total: UInt64
        var fraction: Double { Double(used) / Double(total) }
    }

    struct Load: Identifiable {
        let id: Date
        let user: Double
        let system: Double
        var total: Double { user + system }
    }

    let date = Date()
    private let cpu: [UInt32]?
    let memory: Capacity?
    let storage: Capacity?
    let power: String?
    let uptime: String?

    init() {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        let ticks = info.cpu_ticks
        cpu = status == KERN_SUCCESS ? [ticks.0, ticks.1, ticks.2, ticks.3] : nil
        memory = Self.readMemory(host)
        storage = Self.readStorage()
        power = Self.readPower()
        uptime = Self.readUptime()
    }

    func load(since previous: Self?) -> Load? {
        guard let cpu, let old = previous?.cpu else { return nil }
        // HOST_CPU_LOAD_INFO contains wrapping cumulative 32-bit tick counters.
        let deltas = zip(cpu, old).map { Double($0 &- $1) }
        let sum = deltas.reduce(0, +)
        guard sum > 0 else { return nil }
        let user = deltas[Int(CPU_STATE_USER)] + deltas[Int(CPU_STATE_NICE)]
        return Load(id: date, user: user / sum, system: deltas[Int(CPU_STATE_SYSTEM)] / sum)
    }

    private static func readMemory(_ host: host_t) -> Capacity? {
        var vm = vm_statistics64()
        var pageSize: vm_size_t = 0
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &vm) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard status == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS, total > 0 else { return nil }
        let anonymous = max(0, Int(vm.internal_page_count) - Int(vm.purgeable_count))
        let pages = anonymous + Int(vm.wire_count) + Int(vm.compressor_page_count)
        return Capacity(used: min(total, UInt64(pages) * UInt64(pageSize)), total: total)
    }

    private static func readStorage() -> Capacity? {
        guard let info = try? FileManager.default.attributesOfFileSystem(forPath: "/System/Volumes/Data"),
              let total = (info[.systemSize] as? NSNumber)?.uint64Value, total > 0,
              let free = (info[.systemFreeSize] as? NSNumber)?.uint64Value, free <= total else { return nil }
        return Capacity(used: total - free, total: total)
    }

    private static func readPower() -> String? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let value = info[kIOPSCurrentCapacityKey] as? Int, value >= 0,
                  let full = info[kIOPSMaxCapacityKey] as? Int, full >= value, full > 0 else { continue }
            let percent = String(value * 100 / full) + "%"
            if info[kIOPSIsChargingKey] as? Bool == true { return percent + " · 充电中" }
            switch info[kIOPSPowerSourceStateKey] as? String {
            case kIOPSACPowerValue: return percent + " · 已接电源"
            case kIOPSBatteryPowerValue: return percent + " · 使用电池"
            default: return percent
            }
        }
        return "未检测到内置电池"
    }

    private static func readUptime() -> String? {
        // Continuous Mach time advances through sleep and does not need boot-time sysctl access.
        var base = mach_timebase_info_data_t()
        guard mach_timebase_info(&base) == KERN_SUCCESS, base.denom > 0 else { return nil }
        let nanoseconds = Double(mach_continuous_time()) * Double(base.numer) / Double(base.denom)
        let minutes = Int(nanoseconds / 60_000_000_000)
        let days = minutes / 1440
        let hours = minutes / 60 % 24
        return (days > 0 ? "\(days) 天 " : "") + "\(hours) 小时 \(minutes % 60) 分钟"
    }
}

struct MachineView: View {
    @State private var sample: SystemSample?
    @State private var history: [SystemSample.Load] = []
    @State private var current: SystemSample.Load?

    private let teal = Color(red: 0.024, green: 0.486, blue: 0.45)
    private let navy = Color(red: 0.09, green: 0.16, blue: 0.24)
    private let indigo = Color(red: 0.31, green: 0.39, blue: 0.78)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Text("整机资源").font(.system(size: 18, weight: .semibold))
                    Spacer()
                    if let date = sample?.date {
                        Circle().fill(teal).frame(width: 7, height: 7)
                        Text("更新于 \(date, style: .time)").monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 4)
                cpuPanel
                HStack(spacing: 16) {
                    capacityPanel("物理内存", "memorychip", sample?.memory, teal, isMemory: true)
                    capacityPanel("启动磁盘", "internaldrive", sample?.storage, indigo, isMemory: false)
                }
                HStack(spacing: 16) {
                    stat("开机时长", "clock", sample?.uptime)
                    stat("电池与电源", "bolt.fill", sample?.power)
                }
            }
            .padding(.bottom, 10)
        }
        .foregroundStyle(navy)
        .background(Color(red: 0.965, green: 0.973, blue: 0.985))
        .task {
            sample = nil
            current = nil
            history = []
            while !Task.isCancelled {
                let next = await Task.detached(priority: .utility) { SystemSample() }.value
                guard !Task.isCancelled else { return }
                current = next.load(since: sample)
                sample = next
                history.removeAll { next.date.timeIntervalSince($0.id) > 60 }
                if let current { history.append(current) }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private var cpuPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("CPU 使用率", systemImage: "cpu").font(.headline)
                Text("\(ProcessInfo.processInfo.activeProcessorCount) 个逻辑核心")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if let load = current {
                    Text("用户 \(percent(load.user))    系统 \(percent(load.system))")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Text(current.map { percent($0.total) } ?? "—")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundStyle(teal)
            }
            HStack(spacing: 8) {
                VStack(alignment: .trailing) { Text("100%"); Spacer(); Text("50%"); Spacer(); Text("0%") }
                Canvas { context, size in
                    for y in [0, size.height / 2, size.height] {
                        var line = Path()
                        line.move(to: .init(x: 0, y: y))
                        line.addLine(to: .init(x: size.width, y: y))
                        context.stroke(line, with: .color(navy.opacity(0.10)), lineWidth: 1)
                    }
                    guard let now = sample?.date else { return }
                    let points = history.map { entry in
                        CGPoint(x: size.width * (1 - now.timeIntervalSince(entry.id) / 60),
                                y: size.height * (1 - entry.total))
                    }
                    guard let first = points.first, let last = points.last else { return }
                    var curve = Path()
                    curve.addLines(points)
                    var area = curve
                    area.addLine(to: CGPoint(x: last.x, y: size.height))
                    area.addLine(to: CGPoint(x: first.x, y: size.height))
                    area.closeSubpath()
                    context.fill(area, with: .linearGradient(Gradient(colors: [teal.opacity(0.28), teal.opacity(0.03)]),
                                                             startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
                    context.stroke(curve, with: .color(teal), lineWidth: 2)
                    context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)),
                                 with: .color(teal))
                }
                .padding(.vertical, 6)
                .overlay {
                    if history.isEmpty { Text(sample == nil ? "正在读取" : "等待采样").padding(5).background(.white) }
                }
            }
            .frame(height: 94)
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("最近 60 秒")
                Spacer()
                Text("每 2 秒采样")
            }.font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
    }

    private func capacityPanel(_ label: String, _ symbol: String, _ capacity: SystemSample.Capacity?,
                               _ color: Color, isMemory: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(label, systemImage: symbol).font(.headline)
                Spacer()
                Text(capacity.map { percent($0.fraction) } ?? "—").foregroundStyle(color)
                    .font(.headline).monospacedDigit()
            }
            if let value = capacity {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(format(value.used, isMemory)).font(.system(size: 22, weight: .semibold, design: .rounded))
                    Text("/ " + format(value.total, isMemory)).foregroundStyle(.secondary)
                }
                GeometryReader { bounds in
                    Capsule().fill(color.opacity(0.12))
                        .overlay(alignment: .leading) {
                            Capsule().fill(color).frame(width: bounds.size.width * value.fraction)
                        }
                }.frame(height: 7)
                Text(isMemory ? "估算用量含匿名、有线及压缩内存" : "可用空间 " + format(value.total - value.used, false))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("暂时无法读取").foregroundStyle(.secondary).frame(height: 66)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
    }

    private func stat(_ title: String, _ symbol: String, _ detail: String?) -> some View {
        HStack {
            Label(title, systemImage: symbol).foregroundStyle(.secondary)
            Spacer()
            Text(detail ?? "—").fontWeight(.medium)
        }
        .padding(18)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
    }

    private func percent(_ value: Double) -> String { String(format: "%.1f%%", value * 100) }

    private func format(_ bytes: UInt64, _ memory: Bool) -> String {
        memory ? String(format: "%.1f GiB", Double(bytes) / 1_073_741_824)
               : ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }
}
