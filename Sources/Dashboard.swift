import SwiftUI

struct Dashboard: View {
    @ObservedObject var store: CareStore
    @State private var checking = false
    private let notes: [Category:String] = [
        .caches: "第三方应用生成的临时缓存",
        .logs: "超过 30 天的日志和崩溃报告",
        .developer: "Xcode 构建及软件包下载缓存",
        .ai: "Codex、Claude 和 Gemini 缓存"
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .leading) {
                Landscape().clipShape(RoundedRectangle(cornerRadius: 21))
                VStack(alignment: .leading, spacing: 10) {
                    Label("当前磁盘可用空间", systemImage: "internaldrive").font(.system(size: 14, weight: .medium))
                    Text(store.disk.total > 0 ? human(store.disk.free) : "暂不可用")
                        .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    if store.disk.total > 0 {
                        let used = max(0,store.disk.total-store.disk.free)
                        ProgressView(value: Double(used), total: Double(store.disk.total)).tint(sea).frame(width: 245)
                        Text("已用 \(human(used))  /  共 \(human(store.disk.total))").font(.callout).foregroundStyle(muted)
                    }
                    Button { store.scan() } label: {
                        Label("快速扫描", systemImage: "sparkle.magnifyingglass")
                    }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction).padding(.top, 12)
                }.padding(.leading, 32)
            }.frame(minHeight: 218, maxHeight: 251)
            HStack(spacing: 13) {
                homeAction("系统优化","查看 CPU 和内存排行，退出高占用应用","waveform.path.ecg",Color(red:0.38,green:0.24,blue:0.69)) {
                    store.change(to:.monitor)
                }
                homeAction("安全检查","检查磁盘加密与系统保护设置","checkmark.shield.fill",sea) {
                    checking = true
                }
            }
            HStack {
                Text("快速扫描范围").font(.system(size: 18,weight: .semibold))
                Spacer()
                Text("4 类项目").font(.callout).foregroundStyle(muted)
            }.padding(.top, 3)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 13),GridItem(.flexible())],spacing: 10) {
                ForEach(Category.quick) { cat in
                    Button { store.change(to: cat) } label: {
                        HStack(spacing: 13) {
                            Image(systemName: cat.symbol).font(.system(size: 21)).foregroundStyle(cat.tint)
                                .frame(width: 45,height: 45).background(RoundedRectangle(cornerRadius: 13).fill(cat.tint.opacity(0.10)))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(cat.title).font(.system(size: 15, weight: .semibold))
                                Text(notes[cat] ?? "").foregroundStyle(muted).font(.system(size: 12)).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(muted.opacity(0.65))
                        }.padding(.horizontal, 18).frame(height: 74).panel().contentShape(Rectangle())
                    }.buttonStyle(.plain).help("单独检查" + cat.title)
                }
            }
            Label("只列出候选项，由你确认后移到废纸篓。文件大小按逻辑大小统计。",systemImage: "checkmark.shield")
                .font(.system(size: 12)).foregroundStyle(muted)
        }.frame(maxHeight: .infinity, alignment: .top)
        .sheet(isPresented:$checking) { BasicCheckView() }
    }

    private func homeAction(_ title:String, _ subtitle:String, _ icon:String, _ color:Color, action: @escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:12) {
                Image(systemName:icon).font(.system(size:20,weight:.medium)).frame(width:42,height:42)
                    .background(.white.opacity(0.16),in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.system(size:16,weight:.bold))
                    Text(subtitle).font(.system(size:12)).lineLimit(2).foregroundStyle(.white.opacity(0.9))
                }
                Spacer(minLength:0)
                Image(systemName:"arrow.up.right").font(.callout.weight(.medium))
            }.padding(.horizontal,17).frame(maxWidth:.infinity).frame(height:82).foregroundStyle(.white)
                .background(LinearGradient(colors:[color,color.opacity(0.84)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:17))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// Original vector landscape, scaled to the width of the home panel.
private struct Landscape: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func p(_ x: CGFloat,_ y: CGFloat) -> CGPoint { CGPoint(x: w*x,y: h*y) }
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .linearGradient(Gradient(colors: [
                Color(red:0.87,green:0.96,blue:0.93), Color(red:0.87,green:0.96,blue:0.96), Color(red:0.57,green:0.84,blue:0.86)
            ]),startPoint:p(0,1),endPoint:p(1,0)))
            let sun = p(0.773,0.335)
            let radius = h*0.146
            for n in [1.6,1.3,1.0] {
                let r = radius*n
                context.fill(Path(ellipseIn: CGRect(x:sun.x-r,y:sun.y-r,width:r*2,height:r*2)),with:.color(n == 1 ? Color(red:1,green:0.953,blue:0.74) : .white.opacity(0.18)))
            }
            func hill(_ a: [CGPoint],_ color: Color) {
                var path = Path()
                path.move(to:a[0])
                var i = 1
                while i+2 < a.count {
                    path.addCurve(to:a[i+2],control1:a[i],control2:a[i+1]); i += 3
                }
                path.addLine(to:p(1,1)); path.addLine(to:p(a[0].x/w,1));path.closeSubpath()
                context.fill(path,with:.color(color))
            }
            hill([p(0.28,1),p(0.48,0.9),p(0.55,0.20),p(0.64,0.38),
                  p(0.77,0.68),p(0.84,0.06),p(1,0.24)],Color(red:0.48,green:0.78,blue:0.77))
            hill([p(0.34,1),p(0.46,0.94),p(0.54,0.46),p(0.68,0.51),
                  p(0.81,0.55),p(0.86,0.34),p(1,0.37)],Color(red:0.28,green:0.66,blue:0.68))
            hill([p(0.37,1),p(0.62,0.38),p(0.67,0.86),p(0.82,0.59),
                  p(0.88,0.47),p(0.96,0.56),p(1,0.48)],Color(red:0.10,green:0.54,blue:0.57))
            hill([p(0.38,1),p(0.58,0.65),p(0.64,0.68),p(0.73,0.72),
                  p(0.85,0.80),p(0.96,0.54),p(1,0.56)],Color(red:0.025,green:0.39,blue:0.41))
            let front = Color(red:0.038,green:0.27,blue:0.31)
            for (x,y,s) in [(0.915,0.84,0.19),(0.951,0.83,0.36),(0.98,0.82,0.24),(0.857,0.9,0.13),(0.892,0.84,0.24),(0.995,0.79,0.43)] {
                var tree = Path()
                for l in [0.0,0.23,0.46] {
                    tree.move(to:p(x,y-s*(1-l)))
                    let b = p(x,y-s*(0.47-l))
                    let d = h*s*(0.115+l*0.12)
                    tree.addLine(to: CGPoint(x:b.x-d,y:b.y))
                    tree.addLine(to: CGPoint(x:b.x+d,y:b.y))
                    tree.closeSubpath()
                }
                context.fill(tree,with:.color(front))
            }
            hill([p(0.56,1),p(0.70,0.84),p(0.88,0.95),p(1,0.68)],front)
            for (x,y) in [(0.65,0.207),(0.678,0.156),(0.699,0.246)] {
                var bird = Path()
                let a = p(x,y)
                bird.move(to:a)
                bird.addQuadCurve(to:CGPoint(x:a.x+6,y:a.y+4), control:CGPoint(x:a.x+4,y:a.y))
                bird.addQuadCurve(to:CGPoint(x:a.x+13,y:a.y-1),control:CGPoint(x:a.x+8,y:a.y))
                context.stroke(bird,with:.color(front.opacity(0.75)),lineWidth:1.45)
            }
            let fog = Color(red:0.89,green:0.969,blue:0.949)
            context.fill(Path(rect), with:.linearGradient(Gradient(colors:[fog,fog.opacity(0.86),fog.opacity(0)]), startPoint:p(0.31,0),endPoint:p(0.61,0)))
        }
    }
}
