import SwiftUI
import AppKit

private enum PulsePage: String, CaseIterable {
    case apps = "应用排行"
    case processes = "进程明细"
    case system = "整机概览"
}

struct MonitorView: View {
    @State private var page = PulsePage.apps
    @State private var ranks = Rankings()
    @State private var metric = RankMetric.cpu
    @State private var query = ""
    @State private var paused = false
    @State private var updated: Date?
    @State private var expanded = Set<ProcessKey>()
    @State private var quitChoice: AppTarget?
    @State private var pending: AppTarget?
    @State private var feedback = ""
    private let purple = Color(red:0.38,green:0.32,blue:0.73)

    private var processes: Bool { page == .processes }
    private var rows: [PulseRow] { processes ? ranks.processes : ranks.apps }
    private var sampling: Bool { page != .system && !paused && quitChoice == nil }
    private var headline: String? {
        let hot = ranks.processes.filter(\.hot)
        if hot.contains(where: { $0.name == "replayd" || $0.name.contains("SkyComputerUse") }) {
            return "屏幕捕获相关进程持续占用 CPU。请检查录屏、共享屏幕或电脑控制是否仍在运行。"
        }
        if let row = PulseRow.order(hot,by:.cpu).first(where: { $0.name.localizedCaseInsensitiveContains("renderer") }) {
            return (row.owner?.name ?? "浏览器或桌面应用") + " 的渲染进程持续占用 CPU。可先关闭闲置标签页或窗口。"
        }
        return nil
    }

    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack(spacing:12) {
                Text("系统优化").font(.system(size:26,weight:.bold))
                Spacer()
                Picker("查看范围",selection:$page) {
                    ForEach(PulsePage.allCases,id:\.self) { p in Text(p.rawValue).tag(p) }
                }.pickerStyle(.segmented).labelsHidden().frame(width:300)
            }
            if page == .system {
                MachineView()
            } else {
                HStack(spacing:12) { leader(.cpu); leader(.memory) }
                HStack(spacing:10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(muted)
                    TextField("搜索应用、进程或 PID", text:$query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                    }
                    Spacer(minLength:2)
                    Text(paused ? "已暂停" : (updated == nil ? "正在读取" : "每 2 秒刷新"))
                        .font(.caption).foregroundStyle(muted).fixedSize()
                    Button { paused.toggle() } label: {
                        Label(paused ? "继续" : "暂停", systemImage:paused ? "play.fill" : "pause.fill")
                    }.help("暂停刷新可固定当前顺序")
                    Picker("排序",selection:$metric) {
                        ForEach(RankMetric.allCases,id:\.self) { m in Text(m.rawValue + " ↓").tag(m) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width:146)
                }.padding(.horizontal, 12).frame(height:42).panel()
                if !feedback.isEmpty || headline != nil {
                    HStack {
                        Image(systemName: "info.circle")
                        Text(feedback.isEmpty ? (headline ?? "") : feedback).lineLimit(2)
                        Spacer()
                        if !feedback.isEmpty && pending == nil {
                            Button { feedback = "" } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                        }
                    }.font(.callout).foregroundStyle(sea)
                }
                table
                VStack(alignment:.leading,spacing:4) {
                    Text(processes ? "只列可读取的进程。辅助进程和系统服务仅供查看，退出请在应用排行中操作。"
                         : "按应用及可识别的子进程合计。点应用名查看明细，点「退出」后还需确认。")
                    Text("CPU 100% 表示占满一个核心。常驻内存（RSS）不含已压缩的部分，应用合计可能重复计算共享页。")
                }.font(.system(size:11.5)).foregroundStyle(muted)
            }
        }
        .padding(.horizontal,26).padding(.top,18).padding(.bottom,20)
        .onChange(of:page) { _,_ in query = ""; paused = false; expanded.removeAll() }
        .task(id:sampling) {
            guard sampling else { return }
            var prior: ProcessFrame?
            while !Task.isCancelled {
                let before = prior, previous = ranks, targets = PulseQuit.targets()
                let (frame, next) = await Task.detached(priority:.utility) {
                    let snapshot = PulseSample.read()
                    return (snapshot,Rankings.measure(snapshot,after:before,targets:targets,last:previous))
                }.value
                guard !Task.isCancelled else { return }
                ranks = next
                updated = Date()
                prior = frame
                do { try await Task.sleep(for:.seconds(2)) } catch { return }
            }
        }
        .alert(item:$quitChoice) { choice in
            Alert(title:Text("退出“\(choice.name)”？"),
                  message:Text("将向应用主进程（PID \(choice.key.pid)）发送正常退出请求，所有窗口都可能关闭。请先保存工作，注意应用自己的保存提示。"),
                  primaryButton:.destructive(Text("退出应用")) { requestQuit(choice) },
                  secondaryButton:.cancel(Text("取消")))
        }
        .task(id:pending) {
            guard let target = pending else { return }
            for _ in 0..<16 {
                do { try await Task.sleep(for:.milliseconds(500)) } catch { return }
                guard !Task.isCancelled else { return }
                if !PulseQuit.active(target) {
                    feedback = "“\(target.name)”的原进程已结束。"
                    pending = nil
                    return
                }
            }
            feedback = "“\(target.name)”仍在运行。请检查保存提示或切换到应用处理，轻理不会强制关闭。"
            pending = nil
        }
    }

    @MainActor private func requestQuit(_ target: AppTarget) {
        do {
            try PulseQuit.request(target)
            paused = false
            feedback = "已请求“\(target.name)”正常退出，正在确认…"
            pending = target
        } catch { feedback = error.localizedDescription }
    }

    private func leader(_ kind: RankMetric) -> some View {
        let active = kind == metric
        let isCPU = kind == .cpu
        let accent = isCPU ? sea : purple
        let first = PulseRow.order(rows,by:kind).first
        let value = first.map { isCPU ? $0.cpuLabel : $0.sizeLabel } ?? "—"
        return Button {
            query = ""; metric = kind
        } label: {
            VStack(alignment:.leading,spacing:11) {
                HStack(spacing:7) {
                    Image(systemName:isCPU ? "cpu" : "memorychip")
                    Text(isCPU ? "CPU 占用最高" : "常驻内存占用最高").font(.system(size:13,weight:.medium))
                    Spacer()
                    if active { Image(systemName:"arrow.down").font(.caption.bold()) }
                }.foregroundStyle(accent)
                HStack(spacing:8) {
                    Text(isCPU && !ranks.sampled ? "等待第二次采样" : (first?.name ?? "暂无数据"))
                        .lineLimit(1).truncationMode(.middle).font(.system(size:16,weight:.semibold))
                    Spacer(minLength:2)
                    Text(isCPU && !ranks.sampled ? "—" : value)
                        .font(.system(size:21,weight:.bold,design:.rounded)).monospacedDigit()
                        .foregroundStyle(accent).fixedSize()
                }
            }.padding(.horizontal,17).frame(height:88).frame(maxWidth:.infinity)
                .background(RoundedRectangle(cornerRadius:16).fill(accent.opacity(0.075)))
                .overlay(RoundedRectangle(cornerRadius:16).stroke(accent.opacity(active ? 0.4 : 0.1)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("切换到" + kind.rawValue + "降序排列并清除搜索")
    }

    private var table: some View {
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let visible = PulseRow.order(rows.filter { $0.matches(q) },by:metric)
        return VStack(spacing:0) {
            HStack(spacing:10) {
                Text((processes ? "进程" : "应用") + " · \(visible.count)").padding(.leading,4)
                Spacer()
                Text("CPU").frame(width:81,alignment:.trailing)
                Text("内存 (RSS)").frame(width:92,alignment:.trailing)
                Text(processes ? "PID" : "操作").frame(width:77,alignment:.center)
            }.font(.callout.weight(.medium)).foregroundStyle(muted).padding(.horizontal,15).frame(height:36)
            Divider()
            if visible.isEmpty {
                Text(updated == nil ? "正在读取…" : (q.isEmpty ? "没有可读取的项目" : "没有匹配的项目"))
                    .foregroundStyle(muted).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(visible) { row in
                            summary(row)
                            if !processes && (expanded.contains(row.id) || (!q.isEmpty && row.children.contains { $0.name.localizedCaseInsensitiveContains(q) || String($0.id.pid).contains(q) })) {
                                ForEach(PulseRow.order(row.children,by:metric)) { child in
                                    childLine(child, main: child.id == row.id)
                                }
                            }
                            Divider().padding(.leading,15)
                        }
                    }
                }.id(page.rawValue + metric.rawValue + q)
            }
        }.panel().clipShape(RoundedRectangle(cornerRadius:17))
    }

    @ViewBuilder private func numbers(_ row: PulseRow) -> some View {
        Text(row.cpuLabel).foregroundStyle(row.hot ? Color.orange : (metric == .cpu ? sea : ink))
            .frame(width:81,alignment:.trailing)
            .help(row.hot ? "连续三个采样间隔达到单核的 60% 或以上" : "CPU 使用率")
        Text(row.sizeLabel).foregroundStyle(metric == .memory ? purple : ink).frame(width:92,alignment:.trailing)
    }

    private func summary(_ row: PulseRow) -> some View {
        let open = expanded.contains(row.id)
        return HStack(spacing:10) {
            Button {
                if open { expanded.remove(row.id) } else { expanded.insert(row.id) }
            } label: {
                HStack(spacing:9) {
                    if !processes {
                        Image(systemName:open ? "chevron.down" : "chevron.right").font(.caption).frame(width:10)
                        if let icon = NSRunningApplication(processIdentifier:row.id.pid)?.icon {
                            Image(nsImage:icon).resizable().frame(width:30,height:30)
                        }
                    } else {
                        Image(systemName:"gearshape.2").foregroundStyle(muted).frame(width:24)
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(row.name).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                        Text(processes ? (row.owner?.name ?? "独立进程或系统服务") :
                                "\(row.children.count) 个进程   ·   PID \(row.id.pid)").font(.caption).foregroundStyle(muted).lineLimit(1)
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).allowsHitTesting(!processes).help(row.name)
            if row.hot { Text("持续高占用").font(.caption).foregroundStyle(.orange) }
            numbers(row)
            Group {
                if processes {
                    Text(String(row.id.pid)).font(.callout).foregroundStyle(muted)
                } else if let target = row.target, target.blocked == nil {
                    Button("退出") { quitChoice = target }.disabled(pending != nil)
                        .help("请求“\(row.name)”正常退出")
                } else {
                    Text(row.target?.blocked ?? "仅查看").font(.caption).foregroundStyle(muted)
                }
            }.frame(width:77)
        }.monospacedDigit().padding(.horizontal,15).frame(height:54)
    }

    private func childLine(_ row: PulseRow, main: Bool) -> some View {
        HStack(spacing:10) {
            Image(systemName:"arrow.turn.down.right").foregroundStyle(muted).padding(.leading,22)
            Text(row.name + (main ? " · 主进程" : "")).lineLimit(1).truncationMode(.middle).help(row.name)
            Spacer(minLength:0)
            numbers(row)
            Text(String(row.id.pid)).foregroundStyle(muted).frame(width:77).help("进程 PID")
        }.font(.callout).monospacedDigit().padding(.horizontal,15).frame(height:32).background(mist.opacity(0.9))
    }
}
extension AppTarget: Identifiable { var id: ProcessKey { key } }
