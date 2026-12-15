/// Pure policy checks. No test sends a request to a live application.
func quitChecks() {
    func allowed(_ id: String, _ name: String, path: String? = nil, uid: UInt32 = 501,
                 pid: Int32 = 350, start: UInt64 = 90, regular: Bool = true) -> Bool {
        PulseQuit.reason(key: ProcessKey(pid: pid, start: start), uid: uid, regular: regular,
                         bundleID: id, path: path ?? "/Applications/\(name).app",
                         name: name, ownPID: 123, ownUID: 501) == nil
    }
    precondition(allowed("com.operasoftware.Opera", "Opera"))
    precondition(allowed("com.openai.codex", "Codex"))
    precondition(allowed("com.apple.Safari", "Safari"))
    precondition(allowed("com.apple.Safari", "Safari", path: "/System/Cryptexes/App/System/Applications/Safari.app"))
    precondition(allowed("com.apple.TextEdit", "文本编辑", path: "/System/Applications/TextEdit.app"))
    precondition(!allowed("local.maccare.qingli", "轻理"))
    precondition(!allowed("example.sample", "Example", pid: 123))
    precondition(!allowed("example.sample", "Example", pid: 1))
    precondition(!allowed("example.sample", "Example", start: 0))
    precondition(!allowed("example.sample", "Example", uid: 502))
    precondition(!allowed("example.sample", "Example", uid: 0))
    precondition(!allowed("example.sample", "Example", regular: false))
    precondition(!allowed("", "Unknown"))
    precondition(!allowed("example.sample", "Example", path: ""))
    precondition(!allowed("com.apple.finder", "访达"))
    precondition(!allowed("com.apple.replayd", "replayd", path: "/System/Library/CoreServices/replayd.app"))
    precondition(!allowed("example.helper", "Helper", path: "/Applications/Main.app/Contents/Frameworks/Helper.app"))
    precondition(!allowed("example.LCAMon", "Monitor"))
    precondition(!allowed("example.network", "Corporate VPN"))
    precondition(!allowed("com.cisco.anyconnect", "Client"))
    let a = AppTarget(key: ProcessKey(pid: 44, start: 100), name: "A", bundleID: "test.a", path: "/A.app", blocked: nil)
    let b = AppTarget(key: ProcessKey(pid: 44, start: 101), name: a.name, bundleID: a.bundleID, path: a.path, blocked: nil)
    precondition(a != b)
}
