import SwiftUI
import AppKit

final class CareStore: ObservableObject {
    let home = FileManager.default.homeDirectoryForCurrentUser
    @Published var tab: Category = CommandLine.arguments.contains("--show-optimization") ? .monitor : .overview
    @Published var result: ScanResult?
    @Published var selected = Set<String>()
    @Published var folder: URL?
    @Published var minimum = 100
    @Published var query = ""
    @Published var filter: Category?
    @Published var busy = false
    @Published var processing = false
    @Published var status = ""
    @Published var history = Ledger.load()
    @Published var confirmation = false
    @Published var message: String?
    @Published var disk = DiskInfo()
    private var job: Progress?
    private var worker = DispatchQueue(label: "local.maccare.work", qos: .userInitiated)
    private var saved = [Category: ScanResult]()
    var working: Bool { busy || processing }

    struct DiskInfo {
        let total: Int64
        let free: Int64
        init() {
            let v = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
            total = Int64(v?.volumeTotalCapacity ?? 0)
            free = Int64(v?.volumeAvailableCapacity ?? 0)
        }
    }
    var visible: [Candidate] {
        (result?.items ?? []).filter { i in
            (filter == nil || filter == i.category) && (query.isEmpty || i.id.localizedCaseInsensitiveContains(query)
                || i.detail.localizedCaseInsensitiveContains(query))
        }
    }
    var picked: [Candidate] { result?.items.filter { selected.contains($0.id) } ?? [] }
    var selectedSize: String { human(picked.reduce(0) { $0 + $1.bytes }) }

    func change(to category: Category) {
        guard !working, category != tab else { return }
        if !tab.folderScan { saved[tab] = result }
        clear()
        tab = category
        minimum = category == .duplicates ? 1 : 100
        result = saved[category]
        disk = DiskInfo()
    }

    func clear() {
        result = nil; selected.removeAll(); query = ""; filter = nil
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.canCreateDirectories = false
        panel.prompt = "选择文件夹"; panel.message = "仅检查所选文件夹中的本地文件，跳过资源库、隐藏项及软件包。"
        if panel.runModal() == .OK, let url = panel.url {
            clear(); folder = url.resolvingSymlinksInPath()
        }
    }

    func scan() {
        guard !working else { return }
        if tab.folderScan && folder == nil { chooseFolder(); if folder == nil { return } }
        let token = Progress(totalUnitCount: 1)
        let mode = tab, home = self.home, root = folder ?? home
        let threshold = Int64(minimum) * 1_000_000
        clear(); saved.removeValue(forKey: mode)
        busy = true; status = "正在准备…"; job = token
        worker.async {
            var last = Date.distantPast
            let progress: (String) -> Void = { text in
                if Date().timeIntervalSince(last) < 0.12 { return }
                last = Date()
                DispatchQueue.main.async { if !token.isCancelled { self.status = text } }
            }
            var output = ScanResult()
            if mode.folderScan || mode == .apps {
                output = FileScan.scan(root: mode == .apps ? home : root, category: mode, minimum: threshold, cancelled: { token.isCancelled }, progress: progress)
            } else {
                for cat in mode == .overview ? Category.quick : [mode] {
                    if token.isCancelled { break }
                    last = .distantPast
                    progress("正在检查" + cat.title)
                    let partial = CleanerScan.scan(home: home, category: cat, cancelled: { token.isCancelled }, progress: progress)
                    output.items += partial.items
                    output.skipped += partial.skipped
                    output.limited = output.limited || partial.limited
                }
                output.items.sort { $0.bytes > $1.bytes }
            }
            let final = output
            DispatchQueue.main.async {
                self.busy = false; self.job = nil
                if !token.isCancelled { self.result = final }
                self.disk = DiskInfo()
            }
        }
    }
    func cancel() { job?.cancel(); status = "正在停止…" }

    func toggle(_ item: Candidate) {
        if selected.remove(item.id) != nil { return }
        if item.category == .duplicates {
            guard result?.items.contains(where: { $0.group == item.group && $0.id != item.id && !selected.contains($0.id) }) == true else {
                message = "每组至少要保留一份文件。请先取消勾选另一份。"; return
            }
        }
        selected.insert(item.id)
    }
    func selectVisible() {
        if tab == .duplicates {
            guard query.isEmpty else { return }
            let groups = Dictionary(grouping: visible, by: \.group)
            selected = Set(groups.values.flatMap { $0.dropFirst().map(\.id) })
        } else {
            selected.formUnion(visible.map(\.id))
        }
    }

    func moveSelection() {
        guard !working, let items = result?.items, !selected.isEmpty else { return }
        let ids = selected, service = TrashService(home: home, root: folder ?? home)
        confirmation = false; processing = true; status = "正在核对文件…"
        worker.async {
            let report = service.move(items: items, ids: ids, progress: { done, total in
                if done == 1 || done == total || done.isMultiple(of: 15) {
                    DispatchQueue.main.async { self.status = "正在核对并移到废纸篓  \(done) / \(total)" }
                }
            })
            DispatchQueue.main.async {
                self.processing = false
                self.history.insert(contentsOf: report.moved, at: 0)
                self.saved.removeAll(); self.clear()
                self.disk = DiskInfo()
                var note = "已将 \(report.moved.count) 项移到废纸篓。清空废纸篓后才可能释放磁盘空间。"
                if !report.errors.isEmpty {
                    note += "\n\n跳过 \(report.errors.count) 项\n" + report.errors.prefix(5).joined(separator: "\n")
                }
                if !report.moved.isEmpty {
                    do { try Ledger.save(self.history) }
                    catch { note += "\n记录未能保存，请在访达中查看废纸篓。" }
                }
                self.message = note
            }
        }
    }

    func restore(_ r: Receipt) {
        guard let i = history.firstIndex(where: { $0.id == r.id }) else { return }
        do {
            try TrashService.restore(r, home: home)
            history[i].restored = true
            saved.removeAll()
            do { try Ledger.save(history) } catch { message = "已放回原处，但无法保存记录。" }
        } catch { message = error.localizedDescription }
    }
    func eraseHistory() {
        do { try Ledger.save([]); history.removeAll() } catch { message = "操作记录未能清除。" }
    }
    func reveal(_ file: URL) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
}
