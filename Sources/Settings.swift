import SwiftUI

final class Selection: ObservableObject {
    @Published var current: Expressions
    @Published var history: [Expressions] = []
    init(_ value: Expressions) { current = value }
}

struct ExpressionSettings: View {
    let catalog: Catalog
    let roles: [CharacterInfo]
    let edit: (LibraryAction) -> Void
    @ObservedObject var selection: Selection
    var choices: Expressions { selection.current }
    let save: (Expressions) -> Void
    let close: () -> Void

    private let green = Color(red:0.24,green:0.41,blue:0.31)

    private func apply(_ value: Expressions) {
        selection.history.append(choices)
        selection.current = value
        save(value)
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"leaf.fill").font(.title).foregroundStyle(green)
                VStack(alignment:.leading,spacing:4) {
                    Text("表情设置").font(.title2.bold())
                    Text("点图片设为待机。闲置和点击可多选，每组至少保留一张。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                batch("闲置", \.idle)
                batch("点击", \.click)
            }.padding(.horizontal,22).padding(.vertical,14)
            HStack(spacing:12) {
                Menu {
                    ForEach(roles,id: \.id) { role in
                        Button(role.name) { edit(.select(role.id)) }
                    }
                } label: { Label(catalog.info.name,systemImage:"person.crop.circle") }
                .frame(width:155)
                Menu("角色管理") {
                    Button("导入角色包…") { edit(.importCharacter) }
                    Button("导出当前角色…") { edit(.exportCharacter) }
                    Divider()
                    Button("打开角色目录") { edit(.folder) }
                    Button("重新载入") { edit(.reload) }
                }.frame(width:110)
                Spacer()
                Text("点卡片右上角 ··· 管理图片和动作").font(.callout).foregroundStyle(.secondary)
                Button("添加表情包…") { edit(.add) }
            }.padding(.horizontal,22).padding(.bottom,10)
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:176),spacing:12)],spacing:12) {
                    ForEach(catalog.poses,id: \.self) { p in card(p) }
                }.padding(.horizontal,20).padding(.vertical,4)
            }
            HStack {
                Button("恢复默认") { apply(catalog.choices()) }
                Button("撤销") {
                    if let previous = selection.history.popLast() { selection.current = previous; save(previous) }
                }.disabled(selection.history.isEmpty).keyboardShortcut("z")
                Spacer()
                Label("自动保存",systemImage:"checkmark.circle").foregroundStyle(.secondary)
                Button("完成",action:close).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).tint(green)
            }.padding(.horizontal,22).padding(.vertical,14)
        }
        .background(Color(red:0.945,green:0.958,blue:0.93))
        .environment(\.colorScheme,.light)
    }

    private func batch(_ title:String,_ key:WritableKeyPath<Expressions,[Pose]>) -> some View {
        Menu {
            Button("全选") { var c = choices; c[keyPath:key] = catalog.poses; apply(c) }
            Button("只留待机表情") { var c = choices; c[keyPath:key] = [c.base]; apply(c) }
            Button("恢复本组默认") { var c = choices; c[keyPath:key] = catalog.choices()[keyPath:key]; apply(c) }
        } label: { Text("\(title) · \(choices[keyPath:key].count)/\(catalog.poses.count)") }.frame(width:112)
    }

    private func card(_ p:Pose) -> some View {
        let name = catalog.styles[p.rawValue]!.name
        let base = choices.base == p
        return VStack(spacing:7) {
            Button {
                var c = choices
                c.base = p
                apply(c)
            } label: {
                VStack(spacing:3) {
                    Image(nsImage:catalog.pictures[p]!).resizable().scaledToFit().frame(height:108)
                    Text(name).font(.headline)
                }.frame(maxWidth:.infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("设为待机，"+name)
            HStack(spacing:5) {
                pill("待机",base,radio:true) { var c = choices; c.base = p; apply(c) }
                multi("闲置",p,\.idle)
                multi("点击",p,\.click)
            }
        }
        .padding(10)
        .background(base ? Color(red:0.89,green:0.94,blue:0.87) : Color.white,in:RoundedRectangle(cornerRadius:15))
        .overlay(RoundedRectangle(cornerRadius:15).stroke(base ? green : green.opacity(0.12),lineWidth:base ? 2 : 1))

        .overlay(alignment:.topTrailing) {
            Menu {
                Button("预览表情与动作") { edit(.preview(p)) }
                Divider()
                Button("只换图片…") { edit(.replaceImage(p)) }
                Button("替换表情与动作…") { edit(.replacePose(p)) }
                Button("导出表情与动作…") { edit(.exportPose(p)) }
                if catalog.replaced.contains(p) {
                    Divider()
                    Button("撤销自定义版本") { edit(.restore(p)) }
                }
            } label: {
                Image(systemName:"ellipsis.circle").font(.title3)
                    .foregroundStyle(catalog.replaced.contains(p) ? green : Color.secondary)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(8)
                .help(name+" · 管理图片和动作")
        }
    }

    private func multi(_ title:String,_ p:Pose,_ key:WritableKeyPath<Expressions,[Pose]>) -> some View {
        let pool = choices[keyPath:key]
        let on = pool.contains(p)
        return pill(title,on) {
            var c = choices
            c[keyPath:key] = on ? pool.filter { $0 != p } : pool + [p]
            apply(c)
        }.disabled(on && pool.count == 1)
    }

    private func pill(_ title:String,_ on:Bool,radio:Bool = false,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:3) {
                Image(systemName:radio ? (on ? "circle.inset.filled" : "circle") : (on ? "checkmark.square.fill" : "square"))
                Text(title)
            }.font(.system(size:12,weight:.medium)).fixedSize()
                .frame(maxWidth:.infinity,minHeight:25)
                .foregroundStyle(on ? Color.white : green)
                .background(on ? green : green.opacity(0.08),in:Capsule())
        }.buttonStyle(.plain).accessibilityValue(on ? "已选" : "未选")
    }
}

extension App {
    func settingsContent() -> ExpressionSettings {
        ExpressionSettings(catalog:catalog,roles:store.list(),edit:{ [weak self] action in
            DispatchQueue.main.async { self?.edit(action) }
        },selection:Selection(model.expressions),save:{ [weak self] choices in
            guard let self else { return }
            choices.save(self.prefs,prefix:self.catalog.prefix)
            self.reset()
        },close:{ [weak self] in self?.settingsWindow?.close() })
    }
    func openSettings() {
        if let window = settingsWindow, window.isVisible {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let content = settingsContent()
        let frame = NSScreen.main?.visibleFrame
        let width = min(1024,(frame?.width ?? 1064)-40)
        let height = min(710,(frame?.height ?? 800)-50)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),
                              styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = "DeskMuse · 表情设置"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView:content)
        window.contentMinSize = NSSize(width:800,height:410)
        window.center()
        settingsWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
