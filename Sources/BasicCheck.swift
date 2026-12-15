import SwiftUI
import Darwin

private enum CheckValue: String {
    case checking = "读取中"
    case enabled = "已开启"
    case disabled = "已关闭"
    case custom = "自定义"
    case changing = "转换中"
    case unavailable = "未能读取"

    var color: Color {
        switch self {
        case .enabled: return Color(red: 0.02, green: 0.45, blue: 0.40)
        case .disabled, .custom: return Color(red: 0.67, green: 0.35, blue: 0.04)
        case .checking, .changing, .unavailable: return .secondary
        }
    }
}

private enum MacSetting: String, CaseIterable, Identifiable {
    case fileVault = "FileVault 磁盘加密"
    case gatekeeper = "Gatekeeper 应用检查"
    case sip = "系统完整性保护（SIP）"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .fileVault: return "lock.fill"
        case .gatekeeper: return "checkmark.seal.fill"
        case .sip: return "shield.lefthalf.filled"
        }
    }

    private var command: (String, String) {
        switch self {
        case .fileVault: return ("/usr/bin/fdesetup", "status")
        case .gatekeeper: return ("/usr/sbin/spctl", "--status")
        case .sip: return ("/usr/bin/csrutil", "status")
        }
    }

    private func value(for output: String) -> CheckValue {
        let lines = output.lowercased().split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        switch self {
        case .fileVault:
            if lines.contains(where: { $0.hasPrefix("encryption in progress") || $0.hasPrefix("decryption in progress") }) {
                return .changing
            }
            if lines.contains("filevault is on.") { return .enabled }
            if lines.contains("filevault is off.") { return .disabled }
        case .gatekeeper:
            if lines.contains("assessments enabled") { return .enabled }
            if lines.contains("assessments disabled") { return .disabled }
        case .sip:
            guard let first = lines.first else { return .unavailable }
            if first.contains("custom configuration") { return .custom }
            if first == "system integrity protection status: enabled." { return .enabled }
            if first == "system integrity protection status: disabled." { return .disabled }
        }
        return .unavailable
    }

    // Each check runs in a child task. Never ask for input or wait on a pipe at EOF.
    func read() async -> CheckValue {
        guard !Task.isCancelled else { return .unavailable }
        let (path, arg) = command
        let process = Process()
        let pipe = Pipe()
        let fd = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return .unavailable }
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = [arg]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "LANG": "C"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return .unavailable }
        let deadline = ContinuousClock.now + .seconds(4)
        while process.isRunning {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                if process.isRunning { process.terminate() }
                return .unavailable
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return .unavailable }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = withExtendedLifetime(pipe) { Darwin.read(fd, &buffer, buffer.count) }
        guard n > 0, n < buffer.count else { return .unavailable }
        return value(for: String(decoding: buffer.prefix(n), as: UTF8.self))
    }
}

struct BasicCheckView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var results: [MacSetting: CheckValue] = [:]
    @State private var refresh = 0
    private let teal = Color(red: 0.02, green: 0.45, blue: 0.40)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("系统安全设置").font(.system(size: 22, weight: .bold))
            Text("仅读取三项 macOS 设置，不修改配置，也不扫描恶意软件。")
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(MacSetting.allCases) { setting in
                    let state = results[setting] ?? .checking
                    if setting != .fileVault { Divider() }
                    HStack(spacing: 12) {
                        Image(systemName: setting.icon).frame(width: 23).foregroundStyle(teal)
                        Text(setting.rawValue).font(.system(size: 14, weight: .medium))
                        Spacer()
                        Text(state.rawValue).font(.callout.weight(.semibold))
                            .foregroundStyle(state.color).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(state.color.opacity(0.09), in: Capsule())
                    }.padding(.vertical, 15)
                }
            }.padding(.horizontal, 16).background(.white, in: RoundedRectangle(cornerRadius: 15))
            HStack {
                Button("重新检查") { refresh += 1 }
                    .disabled(results.count != MacSetting.allCases.count)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }
        .padding(26).frame(width: 520)
        .background(Color(red: 0.965, green: 0.973, blue: 0.985))
        .tint(teal).preferredColorScheme(.light)
        .task(id: refresh) {
            results = [:]
            await withTaskGroup(of: (MacSetting, CheckValue).self) { group in
                for setting in MacSetting.allCases {
                    group.addTask { (setting, await setting.read()) }
                }
                for await (setting, value) in group where !Task.isCancelled {
                    results[setting] = value
                }
            }
        }
    }
}
