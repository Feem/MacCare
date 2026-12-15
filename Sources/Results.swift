import SwiftUI

// Keep Spotlight lookups off the UI thread and bound concurrent work while scrolling.
private actor FileDateReader {
    static let shared = FileDateReader()

    func read(_ item: Candidate) -> FileDates? {
        guard !Task.isCancelled else { return nil }
        return FileDates.read(item)
    }
}

private struct FileDateStrip: View {
    let item: Candidate
    @State private var dates: FileDates?
    @State private var unavailable = false

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    var body: some View {
        Group {
            if unavailable {
                Text("项目已变化或无法读取，请重新扫描").foregroundStyle(.orange)
            } else {
                ViewThatFits(in: .horizontal) {
                    fields(compact: false)
                    fields(compact: true)
                }
            }
        }
        .font(.system(size: 11)).foregroundStyle(muted)
        .help((item.stamp.folder ? "日期属于文件夹本身。" : "") +
              "上次打开取自 macOS 使用记录。无记录也可能是该项目未被索引。")
        .task(id: item, priority: .utility) {
            let result = await FileDateReader.shared.read(item)
            guard !Task.isCancelled else { return }
            dates = result
            unavailable = result == nil
        }
    }

    private func fields(compact: Bool) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                             : AnyLayout(HStackLayout(spacing: 4))
        func field(_ label: String, _ value: Date?) -> some View {
            layout {
                Text(label)
                Text(value.map(Self.clock.string(from:)) ?? (dates == nil ? "读取中…" : "无记录"))
                    .monospacedDigit().foregroundStyle(value == nil ? muted : ink)
            }.accessibilityElement(children: .combine)
        }
        return HStack(spacing: 15) {
            field("最后修改", dates?.modified)
            field("创建", dates?.created)
            field("上次打开", dates?.lastOpened)
        }
    }
}

struct ResultsView: View {
    @ObservedObject var store: CareStore
    let report: ScanResult
    var body: some View {
        let rows = store.visible
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("找到 \(report.items.count) 项").font(.system(size: 18,weight:.semibold))
                Text(human(report.items.reduce(0) { $0 + $1.bytes })).foregroundStyle(sea).font(.title3.weight(.medium))
                Spacer()
                if store.tab == .overview {
                    Picker("",selection:$store.filter) {
                        Text("全部分类").tag(Category?.none)
                        ForEach(Category.quick) { cat in Text(cat.title).tag(Optional(cat)) }
                    }.labelsHidden().frame(width: 123)
                }
                TextField("搜索名称或路径",text:$store.query).textFieldStyle(.roundedBorder).frame(width:175)
            }
            Text(store.tab.hint).font(.system(size: 12)).foregroundStyle(muted)
            if report.skipped > 0 || report.limited {
                Label((report.limited ? "已达扫描上限，以下为部分结果。" : "") +
                      "跳过 \(report.skipped) 项或路径，可能受权限、文件状态或范围限制。",systemImage:"exclamationmark.circle")
                    .font(.callout).foregroundStyle(Color(red:0.62,green:0.36,blue:0.07))
            }
            if rows.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "tray").font(.largeTitle).foregroundStyle(muted)
                    Text(report.items.isEmpty ? "未发现符合条件的项目" : "没有符合筛选条件的项目").font(.headline)
                    if !report.items.isEmpty {
                        Button("清除筛选") { store.query = ""; store.filter = nil }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).panel()
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(Array(rows.enumerated()),id: \.element.id) { offset, item in
                            if store.tab == .duplicates && (offset == 0 || rows[offset-1].group != item.group) {
                                HStack {
                                    Image(systemName:"doc.on.doc")
                                    Text("相同内容 · " + String(item.group.prefix(8))).monospacedDigit()
                                    Spacer()
                                    Text("至少保留一份")
                                }.font(.caption.weight(.medium)).padding(.horizontal,15).frame(height:31)
                                    .background(sea.opacity(0.08))
                            }
                            row(item)
                            Divider().padding(.leading,14)
                        }
                    }
                }.panel().clipShape(RoundedRectangle(cornerRadius: 17))
            }
            HStack(spacing: 12) {
                if store.tab == .duplicates {
                    Button("每组保留首份") { store.selectVisible() }.disabled(!store.query.isEmpty || rows.isEmpty)
                } else if ![Category.apps,.wechat,.large].contains(store.tab) {
                    Button("选择当前列表") { store.selectVisible() }.disabled(rows.isEmpty)
                }
                Button("取消选择") { store.selected.removeAll() }.disabled(store.selected.isEmpty)
                Spacer()
                Text("已选 \(store.selected.count) 项 · \(store.selectedSize)").font(.callout.weight(.medium))
                Button("检查所选项") { store.confirmation = true }.buttonStyle(ActionStyle()).disabled(store.selected.isEmpty)
            }
        }
    }

    func row(_ item: Candidate) -> some View {
        let selected = store.selected.contains(item.id)
        let isSelf = item.url.path == Bundle.main.bundleURL.path
        return HStack(spacing: 12) {
            Toggle("",isOn:Binding(get: { selected }, set: { _ in store.toggle(item) }))
                .toggleStyle(.checkbox).labelsHidden().disabled(isSelf).accessibilityLabel(item.url.lastPathComponent)
            Image(systemName: item.category.symbol).foregroundStyle(item.category.tint).frame(width:22)
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(item.url.lastPathComponent).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    if isSelf { Text("当前工具").font(.caption).foregroundStyle(sea) }
                }
                Text(item.id).font(.system(size:11)).lineLimit(1).truncationMode(.middle).foregroundStyle(muted)
                if item.category != .large && item.category != .duplicates {
                    Text(item.detail).font(.caption).foregroundStyle(muted).lineLimit(1)
                }
                FileDateStrip(item: item)
            }.help(item.id).contextMenu {
                Button("复制路径") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.id,forType:.string) }
                Button("在访达中显示") { store.reveal(item.url) }
            }
            Spacer(minLength: 5)
            Text(human(item.bytes)).font(.callout.weight(.medium)).monospacedDigit().fixedSize()
            Button { store.reveal(item.url) } label: { Image(systemName:"folder").frame(width:22,height:24) }
                .buttonStyle(.plain).foregroundStyle(sea).help("在访达中显示")
        }.padding(.horizontal,15).padding(.vertical,12)
            .background(selected ? sea.opacity(0.055) : Color.clear)
    }
}

struct ReviewView: View {
    @ObservedObject var store: CareStore
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("确认移到废纸篓？").font(.title2.bold())
            Text("共 \(store.selected.count) 项，逻辑大小 \(store.selectedSize)。请先关闭相关应用，确认以下完整清单中没有需要保留的内容。")
                .font(.system(size:14)).lineSpacing(3)
            if store.tab == .apps || store.tab == .wechat {
                Text(store.tab.hint).foregroundStyle(.orange)
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    ForEach(store.picked) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.id).textSelection(.enabled).font(.callout).fixedSize(horizontal:false,vertical:true)
                            Text(item.category.title + " · " + human(item.bytes)).font(.caption).foregroundStyle(muted)
                            FileDateStrip(item: item)
                        }
                        Divider()
                    }
                }.padding(14)
            }.background(.white,in:RoundedRectangle(cornerRadius:12))
            Text("整个目录会连同内部文件一起移走。不会自动清空废纸篓。").font(.callout).foregroundStyle(muted)
            HStack {
                Spacer()
                Button("返回检查") { store.confirmation = false }.keyboardShortcut(.cancelAction).controlSize(.large)
                Button("移到废纸篓") { store.moveSelection() }.buttonStyle(ActionStyle(danger:true))
            }
        }.padding(26).frame(width:580,height:505).background(mist)
    }
}

struct HistoryView: View {
    @ObservedObject var store: CareStore
    @State private var erase = false
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text("清理记录").font(.system(size:26,weight:.bold))
                Spacer()
                Button("打开废纸篓") { NSWorkspace.shared.open(store.home.appendingPathComponent(".Trash",isDirectory:true)) }
                Button("清除记录") { erase = true }.disabled(store.history.isEmpty)
            }
            Text(Category.history.hint).foregroundStyle(muted)
            if store.history.isEmpty {
                VStack(spacing: 15) {
                    Image(systemName:"clock.arrow.circlepath").font(.largeTitle).foregroundStyle(sea)
                    Text("还没有清理记录").font(.headline)
                }.frame(maxWidth:.infinity,maxHeight:.infinity).panel()
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(store.history) { item in
                            HStack {
                                VStack(alignment:.leading,spacing:5) {
                                    Text((item.original as NSString).lastPathComponent).font(.headline).lineLimit(1)
                                    Text(item.original).lineLimit(1).truncationMode(.middle).help(item.original)
                                    Text(item.date.formatted(date:.numeric,time:.shortened) + "   ·   " + human(item.bytes)).font(.caption).foregroundStyle(muted)
                                }
                                Spacer()
                                if item.restored { Text("已放回").foregroundStyle(sea) }
                                else { Button("放回原处") { store.restore(item) } }
                            }.padding(16)
                            Divider()
                        }
                    }
                }.panel()
            }
        }.padding(.horizontal,30).padding(.top,18).padding(.bottom,26)
        .alert("清除本机记录？",isPresented:$erase) {
            Button("取消",role:.cancel) {}
            Button("清除记录",role:.destructive) { store.eraseHistory() }
        } message: { Text("废纸篓中的文件会保留。此后需要在访达中手动恢复。") }
    }
}
