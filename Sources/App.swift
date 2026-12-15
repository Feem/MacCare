import SwiftUI
import AppKit

let sea = Color(red: 0.022, green: 0.46, blue: 0.42)
let ink = Color(red: 0.09, green: 0.19, blue: 0.26)
let mist = Color(red: 0.965, green: 0.973, blue: 0.985)
let muted = Color(red: 0.34, green: 0.42, blue: 0.49)

extension Category {
    var tint: Color {
        switch self {
        case .logs, .duplicates: return Color(red: 0.28, green: 0.40, blue: 0.82)
        case .developer, .apps: return Color(red: 0.57, green: 0.34, blue: 0.76)
        case .installers, .large: return Color(red: 0.84, green: 0.39, blue: 0.12)
        case .ai: return Color(red: 0.12, green: 0.51, blue: 0.68)
        default: return sea
        }
    }
}
struct ActionStyle: ButtonStyle {
    var danger = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 21).frame(height: 40)
            .foregroundStyle(Color.white)
            .background(RoundedRectangle(cornerRadius: 12).fill(danger ? Color(red: 0.78, green: 0.24, blue: 0.20) : sea))
            .opacity(!enabled ? 0.35 : (configuration.isPressed ? 0.75 : 1))
    }
}
extension View {
    func panel() -> some View {
        background(RoundedRectangle(cornerRadius: 17).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 17).stroke(ink.opacity(0.065)))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MacCare: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var store = CareStore()
    var body: some Scene {
        Window("轻理", id: "main") {
            MainView(store: store)
                .frame(minWidth: 954, minHeight: 669)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1050, height: 726)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .sidebar) {
                Button("智能呵护") { store.change(to: .overview) }.keyboardShortcut("1")
                Button("系统优化") { store.change(to: .monitor) }.keyboardShortcut("2")
            }
        }
    }
}

struct MainView: View {
    @ObservedObject var store: CareStore
    var body: some View {
        HStack(spacing: 0) {
            SidePanel(store: store).frame(width: 196)
            Group {
                if store.tab == .monitor { MonitorView() }
                else if store.tab == .history { HistoryView(store: store) }
                else { WorkView(store: store) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(mist).foregroundStyle(ink).tint(sea)
        .sheet(isPresented: $store.confirmation) { ReviewView(store: store) }
        .alert("轻理", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("知道了") { store.message = nil }
        } message: { Text(store.message ?? "") }
    }
}

struct SidePanel: View {
    @ObservedObject var store: CareStore
    @State private var hover: Category?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                Text("轻理").font(.system(size: 23, weight: .bold)).tracking(2)
            }.padding(.leading, 5).padding(.top, 12).padding(.bottom, 18)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    row(.overview)
                    row(.monitor)
                    group("空间清理", [.caches,.logs,.developer,.ai,.wechat,.installers])
                    group("文件与应用", [.large,.duplicates,.apps])
                    group("工具", [.history])
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.caption2)
                Text("仅在本机处理").font(.caption)
            }.foregroundStyle(.white.opacity(0.72)).padding(.vertical, 16).padding(.leading, 15)
        }
        .padding(.horizontal, 13).foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.055, green: 0.22, blue: 0.25),
                                         Color(red: 0.065, green: 0.14, blue: 0.21)], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea())
    }
    @ViewBuilder func group(_ name: String, _ tabs: [Category]) -> some View {
        Text(name).font(.system(size: 11,weight: .medium)).foregroundStyle(.white.opacity(0.58))
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14).padding(.top, 14).padding(.bottom, 5)
        ForEach(tabs) { row($0) }
    }
    func row(_ tab: Category) -> some View {
        let active = store.tab == tab
        return Button { store.change(to: tab) } label: {
            HStack(spacing: 11) {
                Image(systemName: tab.symbol).frame(width: 21).foregroundStyle(active ? Color.white : Color(red: 0.55, green: 0.85, blue: 0.83))
                Text(tab.title).font(.system(size: 14, weight: active ? .semibold : .regular))
                Spacer()
            }.padding(.horizontal, 12).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(active ? sea : Color.white.opacity(tab == hover ? 0.09 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(store.working)
        .onHover { hover = $0 ? tab : nil }
    }
}

struct WorkView: View {
    @ObservedObject var store: CareStore
    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack {
                Text(store.tab.title).font(.system(size: 26, weight: .bold))
                if store.tab == .overview && store.result != nil && !store.working {
                    Button("返回首页") { store.clear() }.buttonStyle(.link)
                }
                Spacer()
                if store.result != nil && !store.working {
                    Button { store.scan() } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
                        .buttonStyle(.bordered).controlSize(.large)
                } else if !store.working {
                    Label("只读扫描", systemImage: "eye").font(.callout).foregroundStyle(muted)
                }
            }
            if store.working {
                Spacer()
                VStack(spacing: 23) {
                    ProgressView().controlSize(.large)
                    Text(store.status).font(.title3.weight(.medium)).lineLimit(2).truncationMode(.middle)
                    if store.busy { Button("停止扫描") { store.cancel() }.controlSize(.large) }
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                if store.tab.folderScan { folderBar }
                if let report = store.result {
                    ResultsView(store: store, report: report)
                } else if store.tab == .overview {
                    Dashboard(store: store)
                } else { ready }
            }
        }.padding(.horizontal, 30).padding(.top, 18).padding(.bottom, 26)
    }

    var folderBar: some View {
        HStack(spacing: 10) {
            Button { store.chooseFolder() } label: { Label("选择文件夹", systemImage: "folder") }.controlSize(.large)
            Text(store.folder?.path ?? "尚未选择").font(.callout).lineLimit(1).truncationMode(.middle)
                .help(store.folder?.path ?? "").foregroundStyle(muted)
            Spacer()
            Picker("最小大小", selection: $store.minimum) {
                if store.tab == .duplicates { Text("不限").tag(0) }
                ForEach([1, 10, 50, 100, 500, 1000], id: \.self) { size in Text("\(size) MB").tag(size) }
            }.fixedSize().onChange(of: store.minimum) { _,_ in store.clear() }
        }.padding(14).panel()
    }

    var ready: some View {
        VStack(spacing: 20) {
            Image(systemName: store.tab.symbol).font(.system(size: 42,weight: .medium))
                .frame(width: 106, height: 106).foregroundStyle(store.tab.tint)
                .background(Circle().fill(store.tab.tint.opacity(0.10)))
            Text(store.tab.title).font(.system(size: 23,weight: .semibold))
            Text(store.tab.hint).foregroundStyle(muted).font(.system(size: 14)).lineSpacing(5)
                .multilineTextAlignment(.center).frame(maxWidth: 410)
            Button { store.scan() } label: {
                Label(store.tab.folderScan && store.folder == nil ? "选择文件夹并扫描" : "开始扫描", systemImage: "magnifyingglass")
            }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
            Text("先预览结果，再决定是否移到废纸篓").font(.callout).foregroundStyle(muted)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }
}
