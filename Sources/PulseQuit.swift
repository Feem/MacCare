import AppKit
import Darwin

struct AppTarget: Hashable {
    let key: ProcessKey
    let name: String
    let bundleID: String
    let path: String
    let blocked: String?
}

enum PulseQuit {
    private struct QuitError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    // Only regular GUI apps are eligible. These additional name checks conservatively
    // exclude known network and endpoint software that can also appear in the Dock.
    private static let protectedNames = [
        "lcasensor", "lcamon", "lcaclient", "endpointsecurity", "antivirus",
        "crowdstrike", "falcon", "sentinelone", "sophos", "kaspersky", "symantec",
        "defender", "securityagent", "jamf", "安管", "终端安全", "杀毒", "安全中心",
        "vpn", "anyconnect", "ciscosecure", "forticlient", "globalprotect", "tunnelblick",
        "wireguard", "tailscale", "zscaler", "ivanti", "pulse secure", "easyconnect",
        "sangfor", "secureclient", "clash", "surge.network", "shadowrocket", "深信服"
    ]

    private static let systemIDs: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
        "com.apple.windowmanager", "com.apple.controlcenter", "com.apple.replayd",
        "com.apple.windowserver", "com.apple.notificationcenterui"
    ]

    static func reason(key: ProcessKey, uid: UInt32, regular: Bool, bundleID: String,
                       path: String, name: String, ownPID: Int32, ownUID: UInt32) -> String? {
        let id = bundleID.lowercased()
        if key.pid == ownPID || id == "local.maccare.qingli" { return "轻理自身" }
        guard key.pid > 1, key.start > 0, regular, uid > 0, uid == ownUID else { return "仅查看" }
        guard path.hasPrefix("/"), path.lowercased().hasSuffix(".app"), !id.isEmpty else { return "无法核实" }
        let lower = path.lowercased()
        // Safari may resolve to a path within the app cryptex.
        let systemApp = lower.hasPrefix("/system/applications/") ||
            (id == "com.apple.safari" && lower.hasSuffix("/system/applications/safari.app"))
        if systemIDs.contains(id) || lower.contains("/coreservices/") || lower.contains("/contents/") ||
            (lower.hasPrefix("/system/") && !systemApp) {
            return "系统组件"
        }
        let labels = id + " " + name.lowercased() + " " + (lower as NSString).lastPathComponent
        if protectedNames.contains(where: labels.contains) { return "保护中" }
        return nil
    }

    @MainActor private static func target(_ app: NSRunningApplication) -> AppTarget? {
        guard !app.isTerminated, app.activationPolicy == .regular, app.processIdentifier > 1,
              let point = PulseSample.point(app.processIdentifier) else { return nil }
        let path = app.bundleURL?.standardizedFileURL.path ?? ""
        let id = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? point.name
        let blocked = reason(key: point.key, uid: point.uid, regular: app.activationPolicy == .regular,
                             bundleID: id, path: path, name: name, ownPID: getpid(), ownUID: getuid())
        return AppTarget(key: point.key, name: name, bundleID: id, path: path, blocked: blocked)
    }

    @MainActor static func targets() -> [AppTarget] {
        NSWorkspace.shared.runningApplications.compactMap { target($0) }
    }

    @MainActor static func active(_ target: AppTarget) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: target.key.pid), !app.isTerminated,
              (app.bundleIdentifier ?? "") == target.bundleID,
              (app.bundleURL?.standardizedFileURL.path ?? "") == target.path else { return false }
        return PulseSample.point(target.key.pid)?.key == target.key
    }

    /// Only call this after confirmation. A successful request may leave a save dialog open.
    @MainActor static func request(_ selected: AppTarget) throws {
        guard selected.blocked == nil else { throw QuitError("此应用受保护，仅可查看。") }
        guard let app = NSRunningApplication(processIdentifier: selected.key.pid),
              let current = target(app), current == selected, current.blocked == nil else {
            throw QuitError("应用已退出、重启或状态已改变，请刷新后重新选择。")
        }
        guard app.terminate() else {
            throw QuitError("未能发出退出请求。请切换到该应用，保存工作后按 ⌘Q。")
        }
    }
}
