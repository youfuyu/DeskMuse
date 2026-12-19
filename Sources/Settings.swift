import AppKit
import CodexBridge
import DeskMuseTasks
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case expressions
    case hooks
    case ai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用与外观"
        case .expressions: return "角色与表情"
        case .hooks: return "客户端钩子"
        case .ai: return "AI 模型与对话"
        }
    }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .expressions: return "face.smiling"
        case .hooks: return "cable.connector"
        case .ai: return "sparkles"
        }
    }
}

final class Selection: ObservableObject {
    @Published var current: Expressions
    @Published var history: [Expressions] = []
    init(_ value: Expressions) { current = value }
}

final class SettingsCenterState: ObservableObject {
    @Published var selectedTab: SettingsTab
    @Published var size: Double
    @Published var opacity: Double
    @Published var hideFullscreen: Bool
    @Published var top: Bool
    @Published var pass: Bool
    @Published var pause: Bool
    @Published var visible: Bool
    @Published var blink: Bool
    @Published var typing: Bool
    @Published var dream: Bool
    @Published var gesture: Bool
    @Published var accent: Bool
    @Published var reduce: Bool
    @Published var idle: Bool
    @Published var lines: Bool
    @Published var wander: Bool
    @Published var sleepMinutes: Int
    @Published var launchAtLogin: Bool
    @Published var launchNotice: String?
    @Published var hooksEnabled: Bool
    @Published var hookConfig: ClientHookConfig
    @Published var liveRevision: Int = 0
    @Published var showingAddClient = false
    @Published var newClientID = ""
    @Published var newClientName = ""
    @Published var newClientSummary = ""
    @Published var hookNotice: String?
    @Published var hookError: String?
    @Published var copiedClientKey: String?
    @Published var expandedSnippetClientIDs: Set<String> = []
    @Published var installedHookClientIDs: Set<String> = []
    @Published var showLocalTasks = false

    let selection: Selection
    let aiState: AISettingsState

    init(
        tab: SettingsTab,
        expressions: Expressions,
        aiConfig: AIChatConfig,
        characterID: String,
        hookConfig: ClientHookConfig,
        installedHookClientIDs: Set<String>,
        prefs: UserDefaults,
        visible: Bool,
        launchAtLogin: Bool
    ) {
        self.selectedTab = tab
        self.selection = Selection(expressions)
        self.aiState = AISettingsState(aiConfig, characterID: characterID)
        self.size = Double(max(100, min(280, prefs.integer(forKey: "size"))))
        self.opacity = Double(max(60, min(100, prefs.integer(forKey: "opacity"))))
        self.hideFullscreen = prefs.bool(forKey: "hideFullscreen")
        self.top = prefs.bool(forKey: "top")
        self.pass = prefs.bool(forKey: "pass")
        self.pause = prefs.bool(forKey: "pause")
        self.visible = visible
        self.blink = prefs.bool(forKey: "blink")
        self.typing = prefs.bool(forKey: "typing")
        self.dream = prefs.bool(forKey: "dream")
        self.gesture = prefs.bool(forKey: "gesture")
        self.accent = prefs.bool(forKey: "accent")
        self.reduce = prefs.bool(forKey: "reduce")
        self.idle = prefs.bool(forKey: "idle")
        self.lines = prefs.bool(forKey: "lines")
        self.wander = prefs.bool(forKey: "wander")
        self.sleepMinutes = prefs.integer(forKey: "sleep")
        self.launchAtLogin = launchAtLogin
        self.hooksEnabled = prefs.bool(forKey: "codexEnabled")
        self.hookConfig = hookConfig
        self.installedHookClientIDs = installedHookClientIDs
    }
}

struct SettingsActions {
    let setBoolPref: (String, Bool) -> Void
    let setSize: (Int) -> Void
    let setOpacity: (Int) -> Void
    let setSleepMinutes: (Int) -> Void
    let setLaunchAtLogin: (Bool) -> String?
    let toggleVisible: () -> Void
    let goHome: () -> Void
    let triggerStroll: () -> Void
    let triggerTurn: () -> Void
    let stopTrip: () -> Void
    let isTripping: () -> Bool
    let saveExpressions: (Expressions) -> Void
    let editLibrary: (LibraryAction) -> Void
    let setHooksEnabled: (Bool) -> Void
    let resetHooks: () -> Void
    let saveHookConfig: (ClientHookConfig) throws -> Void
    let simulateClientHook: (String) -> Void
    let clientStatus: (String) -> String
    let channelSummary: () -> String
    let helperPath: (String) -> String
    let refreshInstalledHooks: () -> Void
    let taskProfiles: () -> [(id: String, name: String)]
    let runningLocalTask: (String) -> String?
    let sendLocalTaskEvent: (TaskEvent) -> Void
    let openTaskFolder: () -> Void
    let reloadTasks: () -> Void
    let openChat: () -> Void
}

enum SettingsTheme {
    static let green = Color(red: 0.24, green: 0.41, blue: 0.31)
    static let background = Color(red: 0.945, green: 0.958, blue: 0.93)
    static let sidebar = Color(red: 0.905, green: 0.932, blue: 0.892)
    static let softCard = Color(red: 0.89, green: 0.94, blue: 0.87)
}

struct SettingsCenterView: View {
    let catalog: Catalog
    let roles: [CharacterInfo]
    @ObservedObject var state: SettingsCenterState
    @ObservedObject var aiSession: AIChatSession
    let actions: SettingsActions

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SettingsTheme.background)
        .environment(\.colorScheme, .light)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "leaf.fill")
                    .font(.title2)
                    .foregroundStyle(SettingsTheme.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text("DeskMuse").font(.headline.bold())
                    Text("当前角色 · \(catalog.info.name)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 16)

            VStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    let active = state.selectedTab == tab
                    Button {
                        state.selectedTab = tab
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.icon)
                                .frame(width: 18)
                            Text(tab.title)
                                .font(.callout.weight(active ? .semibold : .regular))
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .foregroundStyle(active ? Color.white : Color.primary)
                        .background(
                            active ? SettingsTheme.green : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            VStack(spacing: 8) {
                Button {
                    actions.openChat()
                } label: {
                    Label("打开 AI 对话", systemImage: "bubble.left.and.bubble.right.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(SettingsTheme.green)
            }
            .padding(14)
        }
        .frame(width: 192)
        .background(SettingsTheme.sidebar)
    }

    @ViewBuilder
    private var detailPane: some View {
        switch state.selectedTab {
        case .general:
            GeneralBehaviorTab(catalog: catalog, state: state, aiSession: aiSession, actions: actions)
        case .expressions:
            ExpressionSettings(
                catalog: catalog,
                roles: roles,
                edit: actions.editLibrary,
                selection: state.selection,
                save: actions.saveExpressions
            )
        case .hooks:
            ClientHooksTab(catalog: catalog, state: state, actions: actions)
        case .ai:
            AISettingsPanel(
                session: aiSession,
                state: state.aiState,
                characterID: catalog.info.id,
                characterName: catalog.info.name
            )
        }
    }
}

private struct GeneralBehaviorTab: View {
    let catalog: Catalog
    @ObservedObject var state: SettingsCenterState
    @ObservedObject var aiSession: AIChatSession
    let actions: SettingsActions

    private let sleepOptions: [(title: String, minutes: Int)] = [
        ("关闭", 0), ("1 分钟", 1), ("5 分钟", 5), ("10 分钟", 10), ("20 分钟", 20), ("30 分钟", 30), ("60 分钟", 60)
    ]

    var body: some View {
        VStack(spacing: 0) {
            tabHeader(
                icon: "slider.horizontal.3",
                title: "通用与外观",
                subtitle: "调整角色尺寸、窗口行为、动画节奏与快速唤起方式；所有选项即时生效。"
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    card("尺寸与窗口") {
                        HStack(spacing: 12) {
                            Text("角色大小")
                                .font(.callout)
                                .frame(width: 68, alignment: .leading)
                            Slider(
                                value: Binding(
                                    get: { state.size },
                                    set: { val in
                                        let snapped = Int((val / 10).rounded()) * 10
                                        state.size = Double(snapped)
                                        actions.setSize(snapped)
                                    }
                                ),
                                in: 100...280,
                                step: 10
                            )
                            .tint(SettingsTheme.green)
                            Text("\(Int(state.size)) pt")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 50, alignment: .trailing)
                        }

                        HStack(spacing: 12) {
                            Text("不透明度")
                                .font(.callout)
                                .frame(width: 68, alignment: .leading)
                            Slider(
                                value: Binding(
                                    get: { state.opacity },
                                    set: { val in
                                        let snapped = Int((val / 5).rounded()) * 5
                                        state.opacity = Double(snapped)
                                        actions.setOpacity(snapped)
                                    }
                                ),
                                in: 60...100,
                                step: 5
                            )
                            .tint(SettingsTheme.green)
                            Text("\(Int(state.opacity))%")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 50, alignment: .trailing)
                        }

                        HStack(spacing: 8) {
                            Button(state.visible ? "隐藏桌宠" : "显示桌宠") {
                                actions.toggleVisible()
                            }
                            Button("回到主屏幕右下角") {
                                actions.goHome()
                            }
                            if actions.isTripping() {
                                Button("停在这里") { actions.stopTrip() }
                            } else {
                                Button("散步一圈") { actions.triggerStroll() }
                                    .disabled(!catalog.travel)
                                Button("原地转身") { actions.triggerTurn() }
                                    .disabled(!catalog.travel)
                            }
                            Spacer()
                        }

                        Divider()
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                            prefToggle("始终置顶", key: "top", binding: $state.top)
                            prefToggle("鼠标穿透", key: "pass", binding: $state.pass)
                            prefToggle("暂停动画与自动动作", key: "pause", binding: $state.pause)
                            prefToggle("全屏应用时自动隐藏", key: "hideFullscreen", binding: $state.hideFullscreen)
                        }
                        Text("开启「鼠标穿透」后，点击会穿过桌宠窗口；可随时从顶部菜单栏叶子图标关闭穿透。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    card("动画与日常行为") {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                            prefToggle("自然眨眼", key: "blink", binding: $state.blink)
                            prefToggle("打字动画", key: "typing", binding: $state.typing)
                            prefToggle("睡眠动画", key: "dream", binding: $state.dream)
                            prefToggle("表情手势", key: "gesture", binding: $state.gesture)
                            prefToggle("表情特效", key: "accent", binding: $state.accent)
                            prefToggle("减少动态效果", key: "reduce", binding: $state.reduce)
                            prefToggle("随机闲置", key: "idle", binding: $state.idle)
                            prefToggle("显示台词气泡", key: "lines", binding: $state.lines)
                            prefToggle("自动散步", key: "wander", binding: $state.wander)
                                .disabled(!catalog.travel)
                        }

                        Divider()

                        VStack(alignment: .leading, spacing: 7) {
                            Text("自动小憩（无互动后进入睡眠）")
                                .font(.callout)
                            HStack(spacing: 6) {
                                ForEach(sleepOptions, id: \.minutes) { opt in
                                    let selected = state.sleepMinutes == opt.minutes
                                    Button {
                                        state.sleepMinutes = opt.minutes
                                        actions.setSleepMinutes(opt.minutes)
                                    } label: {
                                        Text(opt.title)
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .foregroundStyle(selected ? Color.white : SettingsTheme.green)
                                            .background(selected ? SettingsTheme.green : SettingsTheme.green.opacity(0.09), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer()
                            }
                        }
                    }

                    card("启动与快捷唤起") {
                        Toggle(
                            "登录 macOS 时自动启动 DeskMuse",
                            isOn: Binding(
                                get: { state.launchAtLogin },
                                set: { enabled in
                                    let message = actions.setLaunchAtLogin(enabled)
                                    state.launchNotice = message
                                    state.launchAtLogin = message == nil ? enabled : state.launchAtLogin
                                }
                            )
                        )
                        if let notice = state.launchNotice {
                            Text(notice)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        Toggle(
                            "双击桌宠快速打开 AI 对话",
                            isOn: Binding(
                                get: { aiSession.config.doubleClickOpensChat },
                                set: { enabled in
                                    var updated = aiSession.config
                                    updated.doubleClickOpensChat = enabled
                                    try? aiSession.saveConfig(updated)
                                    state.aiState.draft = aiSession.config
                                }
                            )
                        )
                        Toggle(
                            "全局快捷键唤起 / 收起 AI 对话（⌥⇧D，无需辅助功能权限）",
                            isOn: Binding(
                                get: { aiSession.config.globalHotkeyEnabled },
                                set: { enabled in
                                    var updated = aiSession.config
                                    updated.globalHotkeyEnabled = enabled
                                    try? aiSession.saveConfig(updated)
                                    state.aiState.draft = aiSession.config
                                }
                            )
                        )
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 18)
            }
        }
    }

    private func prefToggle(_ title: String, key: String, binding: Binding<Bool>) -> some View {
        Toggle(
            title,
            isOn: Binding(
                get: { binding.wrappedValue },
                set: { newValue in
                    binding.wrappedValue = newValue
                    actions.setBoolPref(key, newValue)
                }
            )
        )
    }
}

func tabHeader(icon: String, title: String, subtitle: String) -> some View {
    HStack(spacing: 12) {
        Image(systemName: icon)
            .font(.title2)
            .foregroundStyle(SettingsTheme.green)
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.bold())
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
        }
        Spacer()
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 14)
}

func card<Content: View>(_ title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 9) {
        if let title {
            Text(title)
                .font(.headline)
                .foregroundStyle(SettingsTheme.green)
        }
        content()
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(SettingsTheme.green.opacity(0.12), lineWidth: 1))
}

struct ExpressionSettings: View {
    let catalog: Catalog
    let roles: [CharacterInfo]
    let edit: (LibraryAction) -> Void
    @ObservedObject var selection: Selection
    var choices: Expressions { selection.current }
    let save: (Expressions) -> Void

    private func apply(_ value: Expressions) {
        selection.history.append(choices)
        selection.current = value
        save(value)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "face.smiling")
                    .font(.title2)
                    .foregroundStyle(SettingsTheme.green)
                VStack(alignment: .leading, spacing: 3) {
                    Text("角色与表情").font(.title2.bold())
                    Text("点图片设为待机；闲置和点击可多选，每组至少保留一张。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                batch("闲置", \.idle)
                batch("点击", \.click)
            }.padding(.horizontal, 22).padding(.vertical, 14)

            HStack(spacing: 10) {
                Menu {
                    ForEach(roles, id: \.id) { role in
                        Button(role.name) { edit(.select(role.id)) }
                    }
                } label: { Label(catalog.info.name, systemImage: "person.crop.circle") }
                .frame(width: 150)

                Menu("角色管理") {
                    Button("导入角色包…") { edit(.importCharacter) }
                    Button("导出当前角色…") { edit(.exportCharacter) }
                    Divider()
                    Button("打开角色目录") { edit(.folder) }
                    Button("重新载入") { edit(.reload) }
                }.frame(width: 106)

                Spacer()
                Text("点卡片右上角 ··· 或右键卡片管理图片和动作").font(.caption).foregroundStyle(.secondary)
                Button("添加表情包…") { edit(.add) }
            }.padding(.horizontal, 22).padding(.bottom, 10)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 12)], spacing: 12) {
                    ForEach(catalog.poses, id: \.self) { p in cardView(p) }
                }.padding(.horizontal, 20).padding(.vertical, 4)
            }

            Divider()
            HStack {
                Button("恢复默认勾选") { apply(catalog.choices()) }
                    .help("仅恢复当前角色的待机、闲置与点击表情默认勾选，不影响自定义图片与其他设置")
                Button("撤销") {
                    if let previous = selection.history.popLast() { selection.current = previous; save(previous) }
                }.disabled(selection.history.isEmpty).keyboardShortcut("z")
                Spacer()
                Label("更改自动保存", systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }.padding(.horizontal, 22).padding(.vertical, 12)
        }
    }

    private func batch(_ title: String, _ key: WritableKeyPath<Expressions, [Pose]>) -> some View {
        Menu {
            Button("全选") { var c = choices; c[keyPath: key] = catalog.poses; apply(c) }
            Button("只留待机表情") { var c = choices; c[keyPath: key] = [c.base]; apply(c) }
            Button("恢复本组默认") { var c = choices; c[keyPath: key] = catalog.choices()[keyPath: key]; apply(c) }
        } label: { Text("\(title) · \(choices[keyPath: key].count)/\(catalog.poses.count)") }.frame(width: 108)
    }

    private func cardView(_ p: Pose) -> some View {
        let name = catalog.styles[p.rawValue]!.name
        let base = choices.base == p
        return VStack(spacing: 7) {
            Button {
                var c = choices
                c.base = p
                apply(c)
            } label: {
                VStack(spacing: 3) {
                    Image(nsImage: catalog.pictures[p]!).resizable().scaledToFit().frame(height: 102)
                    Text(name).font(.headline)
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("设为待机，" + name)
            HStack(spacing: 5) {
                pill("待机", base, radio: true) { var c = choices; c.base = p; apply(c) }
                multi("闲置", p, \.idle)
                multi("点击", p, \.click)
            }
        }
        .padding(10)
        .background(base ? SettingsTheme.softCard : Color.white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(base ? SettingsTheme.green : SettingsTheme.green.opacity(0.12), lineWidth: base ? 2 : 1))
        .overlay(alignment: .topTrailing) {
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
                Image(systemName: "ellipsis.circle").font(.title3)
                    .foregroundStyle(catalog.replaced.contains(p) ? SettingsTheme.green : Color.secondary)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(8)
                .help(name + " · 管理图片和动作")
        }
        .contextMenu {
            Button("预览表情与动作") { edit(.preview(p)) }
            Button("设为待机") {
                var c = choices
                c.base = p
                apply(c)
            }
            .disabled(base)
            Divider()
            Button("只换图片…") { edit(.replaceImage(p)) }
            Button("替换表情与动作…") { edit(.replacePose(p)) }
            Button("导出表情与动作…") { edit(.exportPose(p)) }
            if catalog.replaced.contains(p) {
                Divider()
                Button("撤销自定义版本") { edit(.restore(p)) }
            }
        }
    }

    private func multi(_ title: String, _ p: Pose, _ key: WritableKeyPath<Expressions, [Pose]>) -> some View {
        let pool = choices[keyPath: key]
        let on = pool.contains(p)
        return pill(title, on) {
            var c = choices
            c[keyPath: key] = on ? pool.filter { $0 != p } : pool + [p]
            apply(c)
        }.disabled(on && pool.count == 1)
    }

    private func pill(_ title: String, _ on: Bool, radio: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: radio ? (on ? "circle.inset.filled" : "circle") : (on ? "checkmark.square.fill" : "square"))
                Text(title)
            }.font(.system(size: 12, weight: .medium)).fixedSize()
                .frame(maxWidth: .infinity, minHeight: 25)
                .foregroundStyle(on ? Color.white : SettingsTheme.green)
                .background(on ? SettingsTheme.green : SettingsTheme.green.opacity(0.08), in: Capsule())
        }.buttonStyle(.plain).accessibilityValue(on ? "已选" : "未选")
    }
}

extension App {
    private var isVerifyingSettings: Bool { CommandLine.arguments.contains("--verify") }

    func makeSettingsActions() -> SettingsActions {
        SettingsActions(
            setBoolPref: { [weak self] key, value in
                self?.setBoolPreference(key, value)
            },
            setSize: { [weak self] pt in
                self?.setPetSize(pt)
            },
            setOpacity: { [weak self] percent in
                self?.setPetOpacity(percent)
            },
            setSleepMinutes: { [weak self] minutes in
                self?.setSleepTimeout(minutes)
            },
            setLaunchAtLogin: { [weak self] enabled in
                guard let self else { return nil }
                let msg = self.setLaunchAtLogin(enabled)
                self.settingsState?.launchAtLogin = self.launchAtLoginEnabled
                return msg
            },
            toggleVisible: { [weak self] in
                self?.togglePetVisibility()
            },
            goHome: { [weak self] in
                self?.movePetHome()
            },
            triggerStroll: { [weak self] in
                self?.startTrip(.stroll)
            },
            triggerTurn: { [weak self] in
                self?.startTrip(.turn)
            },
            stopTrip: { [weak self] in
                self?.render(restart: true)
            },
            isTripping: { [weak self] in
                self?.trip != nil
            },
            saveExpressions: { [weak self] choices in
                guard let self else { return }
                choices.save(self.prefs, prefix: self.catalog.prefix)
                self.reset()
            },
            editLibrary: { [weak self] action in
                DispatchQueue.main.async { self?.edit(action) }
            },
            setHooksEnabled: { [weak self] enabled in
                self?.setCodexEnabled(enabled)
            },
            resetHooks: { [weak self] in
                self?.setCodexEnabled(true)
            },
            saveHookConfig: { [weak self] config in
                try self?.saveClientHookConfig(config)
            },
            simulateClientHook: { [weak self] clientID in
                self?.simulateClientHook(clientID)
            },
            clientStatus: { [weak self] clientID in
                self?.codex.statusText(for: clientID) ?? "未连接"
            },
            channelSummary: { [weak self] in
                self?.codex.summary ?? "已关闭"
            },
            helperPath: { clientID in
                let name = clientID == "codex" ? "DeskMuseCodex" : "DeskMuseHook"
                return Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name)").path
            },
            refreshInstalledHooks: { [weak self] in
                guard let self else { return }
                self.settingsState?.installedHookClientIDs = self.computeInstalledHookClientIDs()
            },
            taskProfiles: { [weak self] in
                guard let self else { return [] }
                return self.taskMapping.profiles.keys.sorted().map { id in
                    (id: id, name: self.taskMapping.profiles[id]?.name ?? id)
                }
            },
            runningLocalTask: { [weak self] taskID in
                guard let self else { return nil }
                return self.taskCenter.engine.runs.values.first {
                    $0.key.source == self.localTasks.sourceID && $0.task == taskID
                }?.key.run
            },
            sendLocalTaskEvent: { [weak self] event in
                self?.localTasks.send(event)
                self?.bumpSettingsLiveRevision()
            },
            openTaskFolder: { [weak self] in
                guard let self else { return }
                do {
                    try FileManager.default.createDirectory(at: self.userTasks, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(self.userTasks)
                } catch {
                    NSAlert(error: error).runModal()
                }
            },
            reloadTasks: { [weak self] in
                guard let self else { return }
                do {
                    try self.reloadTasks()
                    self.bumpSettingsLiveRevision()
                } catch {
                    NSAlert(error: error).runModal()
                }
            },
            openChat: { [weak self] in
                self?.openAIChat()
            }
        )
    }

    func settingsCenterContent(state: SettingsCenterState) -> SettingsCenterView {
        SettingsCenterView(
            catalog: catalog,
            roles: store.list(),
            state: state,
            aiSession: aiSession,
            actions: makeSettingsActions()
        )
    }

    func computeInstalledHookClientIDs() -> Set<String> {
        guard !isVerifyingSettings else { return [] }
        var installed: Set<String> = []
        for client in hookConfig.clients where ClientHookInstaller.supportsAutoInstall(client.id) {
            let name = client.id == "codex" ? "DeskMuseCodex" : "DeskMuseHook"
            let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name)").path
            if ClientHookInstaller.isInstalled(clientID: client.id, helperPath: helper) {
                installed.insert(client.id)
            }
        }
        return installed
    }

    func openSettings(tab: SettingsTab = .general) {
        aiSession.reloadConfig()
        if let window = settingsWindow, window.isVisible, let existing = settingsState {
            existing.selectedTab = tab
            if tab == .hooks {
                existing.installedHookClientIDs = computeInstalledHookClientIDs()
            }
            syncSettingsUI()
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let state = SettingsCenterState(
            tab: tab,
            expressions: model.expressions,
            aiConfig: aiSession.config,
            characterID: catalog.info.id,
            hookConfig: hookConfig,
            installedHookClientIDs: computeInstalledHookClientIDs(),
            prefs: prefs,
            visible: visible,
            launchAtLogin: launchAtLoginEnabled
        )
        settingsState = state
        let content = settingsCenterContent(state: state)
        let window = settingsWindow ?? {
            let frame = NSScreen.main?.visibleFrame
            let width = min(980, (frame?.width ?? 1040) - 40)
            let height = min(690, (frame?.height ?? 760) - 50)
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "DeskMuse · 设置"
            created.isReleasedWhenClosed = false
            created.contentMinSize = NSSize(width: 760, height: 520)
            if isVerifyingSettings || !created.setFrameAutosaveName("DeskMuse.SettingsCenter") {
                created.center()
            }
            return created
        }()
        window.contentView = NSHostingView(rootView: content)
        settingsWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func rebuildSettingsContentIfOpen() {
        guard let window = settingsWindow, window.isVisible else { return }
        let previousTab = settingsState?.selectedTab ?? .general
        let state = SettingsCenterState(
            tab: previousTab,
            expressions: model.expressions,
            aiConfig: aiSession.config,
            characterID: catalog.info.id,
            hookConfig: hookConfig,
            installedHookClientIDs: computeInstalledHookClientIDs(),
            prefs: prefs,
            visible: visible,
            launchAtLogin: launchAtLoginEnabled
        )
        settingsState = state
        window.contentView = NSHostingView(rootView: settingsCenterContent(state: state))
    }

    func syncSettingsUI() {
        guard let state = settingsState else { return }
        state.size = Double(max(100, min(280, prefs.integer(forKey: "size"))))
        state.opacity = Double(max(60, min(100, prefs.integer(forKey: "opacity"))))
        state.hideFullscreen = prefs.bool(forKey: "hideFullscreen")
        state.top = prefs.bool(forKey: "top")
        state.pass = prefs.bool(forKey: "pass")
        state.pause = prefs.bool(forKey: "pause")
        state.visible = visible
        state.blink = prefs.bool(forKey: "blink")
        state.typing = prefs.bool(forKey: "typing")
        state.dream = prefs.bool(forKey: "dream")
        state.gesture = prefs.bool(forKey: "gesture")
        state.accent = prefs.bool(forKey: "accent")
        state.reduce = prefs.bool(forKey: "reduce")
        state.idle = prefs.bool(forKey: "idle")
        state.lines = prefs.bool(forKey: "lines")
        state.wander = prefs.bool(forKey: "wander")
        state.sleepMinutes = prefs.integer(forKey: "sleep")
        state.launchAtLogin = launchAtLoginEnabled
        state.hooksEnabled = prefs.bool(forKey: "codexEnabled")
        state.hookConfig = hookConfig
        state.aiState.draft = aiSession.config
        state.liveRevision &+= 1
    }

    func bumpSettingsLiveRevision() {
        settingsState?.liveRevision &+= 1
    }
}
