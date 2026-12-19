import AppKit
import SwiftUI

final class AISettingsState: ObservableObject {
    @Published var draft: AIChatConfig
    @Published var revealKey = false
    @Published var saveFeedback: String?
    @Published var saveError: String?
    @Published var editingCharacterPrompt = false

    init(_ config: AIChatConfig, characterID: String) {
        self.draft = config
        self.editingCharacterPrompt = config.characterPrompts[characterID] != nil
    }
}

struct AISettingsPanel: View {
    @ObservedObject var session: AIChatSession
    @ObservedObject var state: AISettingsState
    let characterID: String
    let characterName: String

    private let contextTurnOptions: [(label: String, value: Int)] = [
        ("10 轮", 10), ("20 轮", 20), ("40 轮", 40), ("不限", 0)
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.title)
                    .foregroundStyle(AIChatTheme.green)
                VStack(alignment: .leading, spacing: 3) {
                    Text("AI 模型设置").font(.title2.bold())
                    Text("支持多服务商并存切换（OpenAI 兼容 / Anthropic / 本地模型），仅在对话或测试时访问接口。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    providerCard
                    conversationCard
                    promptCard
                    linkageCard
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
            }

            if let banner = statusBanner {
                HStack(spacing: 8) {
                    Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(banner.isError ? Color.red : AIChatTheme.green)
                    Text(banner.text)
                        .font(.caption)
                        .foregroundStyle(banner.isError ? Color.red : AIChatTheme.green)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 8)
                .background(banner.isError ? Color.red.opacity(0.08) : AIChatTheme.softCard.opacity(0.7))
            }

            Divider()
            HStack(spacing: 10) {
                Button {
                    Task { await session.testConnection(for: state.draft.activeProvider) }
                } label: {
                    if session.connectionState == .testing {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("测试中…")
                        }
                    } else {
                        Text("测试当前服务商")
                    }
                }
                .disabled(session.connectionState == .testing)

                Spacer()

                Button("保存") {
                    _ = saveDraft()
                }
                .buttonStyle(.borderedProminent)
                .tint(AIChatTheme.green)
                .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        .background(AIChatTheme.background)
        .environment(\.colorScheme, .light)
        .onAppear {
            session.reloadConfig()
            state.draft = session.config
            state.editingCharacterPrompt = session.config.characterPrompts[characterID] != nil
            session.connectionState = .idle
        }
    }

    private var providerCard: some View {
        sectionCard("AI 服务商与模型") {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(state.draft.providers) { provider in
                            let selected = provider.id == state.draft.activeProvider.id
                            Button {
                                state.draft.activeProviderID = provider.id
                                session.connectionState = .idle
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(provider.isReady ? (selected ? Color.white : AIChatTheme.green) : Color.orange)
                                        .frame(width: 6, height: 6)
                                    Text(provider.name)
                                        .font(.caption.weight(.medium))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(selected ? Color.white : AIChatTheme.green)
                                .background(selected ? AIChatTheme.green : AIChatTheme.green.opacity(0.09), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Menu {
                    ForEach(AIProviderTemplate.allCases) { template in
                        Button(template.title) {
                            let existing = Set(state.draft.providers.map(\.id))
                            let added = template.makeProfile(existingIDs: existing)
                            state.draft.providers.append(added)
                            state.draft.activeProviderID = added.id
                            session.connectionState = .idle
                        }
                    }
                } label: {
                    Label("添加", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .frame(width: 78)

                Button {
                    removeActiveProvider()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(state.draft.providers.count <= 1)
                .help("删除当前服务商配置")
            }

            Divider()

            HStack {
                Text("名称")
                    .font(.callout)
                    .frame(width: 72, alignment: .leading)
                TextField("服务商名称", text: activeProviderBinding(\.name))
                    .textFieldStyle(.roundedBorder)

                Picker("协议", selection: activeProviderBinding(\.apiProtocol)) {
                    ForEach(AIProtocol.allCases, id: \.self) { proto in
                        Text(proto.displayName).tag(proto)
                    }
                }
                .labelsHidden()
                .frame(width: 155)
            }

            HStack {
                Text("Base URL")
                    .font(.callout)
                    .frame(width: 72, alignment: .leading)
                TextField("https://api.example.com/v1", text: activeProviderBinding(\.baseURL))
                    .textFieldStyle(.roundedBorder)
            }

            if let endpoint = state.draft.activeProvider.endpointURL() {
                Text("实际请求地址：\(endpoint.absoluteString)")
                    .font(.caption2)
                    .foregroundStyle(endpoint.scheme == "https" ? Color.secondary : Color.orange)
            } else {
                Text("接口地址格式无效，请填写以 https:// 或 http:// 开头的有效地址。")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 8) {
                Text("API Key")
                    .font(.callout)
                    .frame(width: 72, alignment: .leading)
                Group {
                    if state.revealKey {
                        TextField(state.draft.activeProvider.requiresAPIKey ? "sk-..." : "本地模型可留空", text: activeProviderBinding(\.apiKey))
                    } else {
                        SecureField(state.draft.activeProvider.requiresAPIKey ? "sk-..." : "本地模型可留空", text: activeProviderBinding(\.apiKey))
                    }
                }
                .textFieldStyle(.roundedBorder)

                Button {
                    state.revealKey.toggle()
                } label: {
                    Image(systemName: state.revealKey ? "eye.slash" : "eye")
                }
                .buttonStyle(.bordered)
                .help(state.revealKey ? "隐藏 API Key" : "显示 API Key")

                Button("清除") {
                    var current = state.draft.activeProvider
                    current.apiKey = ""
                    state.draft.activeProvider = current
                }
                .disabled(state.draft.activeProvider.trimmedKey.isEmpty)
            }

            HStack {
                Toggle("此服务商需要 API Key", isOn: activeProviderBinding(\.requiresAPIKey))
                    .font(.caption)
                Spacer()
                Text("密钥状态：\(state.draft.activeProvider.maskedKey)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("模型名")
                    .font(.callout)
                    .frame(width: 72, alignment: .leading)
                TextField("输入模型 ID", text: activeProviderBinding(\.model))
                    .textFieldStyle(.roundedBorder)
            }

            if !state.draft.activeProvider.presetModels.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(state.draft.activeProvider.presetModels, id: \.self) { model in
                            let selected = state.draft.activeProvider.trimmedModel == model
                            Button {
                                var current = state.draft.activeProvider
                                current.model = model
                                state.draft.activeProvider = current
                            } label: {
                                Text(model)
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .foregroundStyle(selected ? Color.white : AIChatTheme.green)
                                    .background(selected ? AIChatTheme.green : AIChatTheme.green.opacity(0.09), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            HStack {
                Text("保存路径：\(session.configPath)（权限 0600，仅当前用户可读）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
                Button("打开配置目录") {
                    let folder = session.store.url.deletingLastPathComponent()
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(folder)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
    }

    private var conversationCard: some View {
        sectionCard("上下文长度") {
            HStack(spacing: 8) {
                Text("保留轮次")
                    .font(.callout)
                    .frame(width: 72, alignment: .leading)
                ForEach(contextTurnOptions, id: \.value) { option in
                    Button {
                        state.draft.maxContextTurns = option.value
                    } label: {
                        Text(option.label)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .foregroundStyle(state.draft.maxContextTurns == option.value ? Color.white : AIChatTheme.green)
                            .background(
                                state.draft.maxContextTurns == option.value ? AIChatTheme.green : AIChatTheme.green.opacity(0.09),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
    }

    private var promptCard: some View {
        sectionCard("人设提示词（System Prompt）") {
            HStack(spacing: 8) {
                promptScopePill("通用默认人设", selected: !state.editingCharacterPrompt) {
                    state.editingCharacterPrompt = false
                }
                promptScopePill("\(characterName) 专属人设", selected: state.editingCharacterPrompt) {
                    state.editingCharacterPrompt = true
                }
                Spacer()
                if state.draft.characterPrompts[characterID] != nil {
                    Text("已启用角色专属")
                        .font(.caption2)
                        .foregroundStyle(AIChatTheme.green)
                }
            }

            TextEditor(text: activePromptBinding)
                .font(.callout)
                .frame(minHeight: 74, maxHeight: 110)
                .padding(4)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(AIChatTheme.green.opacity(0.18), lineWidth: 1))

            HStack {
                Text(
                    state.editingCharacterPrompt
                        ? "仅对当前角色「\(characterName)」生效，未设置专属时继承通用人设。"
                        : "作为所有未单独配置角色的默认系统提示词，留空则不附加。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                if state.editingCharacterPrompt {
                    Button("改回继承通用") {
                        state.draft.characterPrompts.removeValue(forKey: characterID)
                        state.editingCharacterPrompt = false
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .disabled(state.draft.characterPrompts[characterID] == nil)
                } else {
                    Button("恢复默认人设") {
                        state.draft.systemPrompt = AIChatConfig.defaultSystemPrompt
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
    }

    private var linkageCard: some View {
        sectionCard("桌宠联动与唤起方式") {
            Toggle("回复完成时在桌宠头顶显示简短气泡文字（默认关闭，仅联动表情）", isOn: $state.draft.showReplyBubble)
            Toggle("按回复语气自动切换桌宠表情（开心 / 灵感 / 害羞 / 自信 / 思考）", isOn: $state.draft.enableEmotionExpression)
            Toggle("双击桌宠快速打开 AI 对话", isOn: $state.draft.doubleClickOpensChat)
            Toggle("全局快捷键唤起 / 收起对话窗（⌥⇧D，无需辅助功能权限）", isOn: $state.draft.globalHotkeyEnabled)
            Divider()
            HStack {
                Toggle("重启后保留本地对话记录（0600 权限，默认关闭）", isOn: $state.draft.persistHistory)
                Spacer()
                Button("清除本地记录") {
                    session.clearHistory()
                    state.saveFeedback = "已清除本地记录"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { state.saveFeedback = nil }
                }
                .controlSize(.small)
            }
        }
    }

    private func activeProviderBinding<Value>(_ keyPath: WritableKeyPath<AIProviderProfile, Value>) -> Binding<Value> {
        Binding(
            get: { state.draft.activeProvider[keyPath: keyPath] },
            set: { newValue in
                var current = state.draft.activeProvider
                current[keyPath: keyPath] = newValue
                state.draft.activeProvider = current
            }
        )
    }

    private func removeActiveProvider() {
        guard state.draft.providers.count > 1 else { return }
        let removingID = state.draft.activeProvider.id
        state.draft.providers.removeAll { $0.id == removingID }
        state.draft.activeProviderID = state.draft.providers[0].id
        session.connectionState = .idle
    }

    private var activePromptBinding: Binding<String> {
        Binding(
            get: {
                if state.editingCharacterPrompt {
                    return state.draft.characterPrompts[characterID] ?? state.draft.systemPrompt
                }
                return state.draft.systemPrompt
            },
            set: { value in
                if state.editingCharacterPrompt {
                    state.draft.characterPrompts[characterID] = value
                } else {
                    state.draft.systemPrompt = value
                }
            }
        )
    }

    private var statusBanner: (text: String, isError: Bool)? {
        if let saveError = state.saveError ?? session.configLoadError {
            return (saveError, true)
        }
        if let saveFeedback = state.saveFeedback {
            return (saveFeedback, false)
        }
        switch session.connectionState {
        case .idle, .testing:
            return nil
        case .success(let message):
            return (message, false)
        case .failure(let message):
            return (message, true)
        }
    }

    private func promptScopePill(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(selected ? Color.white : AIChatTheme.green)
                .background(selected ? AIChatTheme.green : AIChatTheme.green.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sectionCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(AIChatTheme.green)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(AIChatTheme.green.opacity(0.12), lineWidth: 1))
    }

    @discardableResult
    private func saveDraft() -> Bool {
        state.saveError = nil
        do {
            try session.saveConfig(state.draft)
            state.draft = session.config
            state.saveFeedback = "已保存"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { state.saveFeedback = nil }
            return true
        } catch {
            state.saveError = error.localizedDescription
            return false
        }
    }
}
