import AppKit
import SwiftUI

private enum DeepSeekTheme {
    static let green = Color(red: 0.24, green: 0.41, blue: 0.31)
    static let background = Color(red: 0.945, green: 0.958, blue: 0.93)
    static let softCard = Color(red: 0.89, green: 0.94, blue: 0.87)
    static let codeBg = Color(red: 0.955, green: 0.965, blue: 0.95)
}

struct DeepSeekChatView: View {
    @ObservedObject var session: DeepSeekSession
    let characterName: String
    let avatar: NSImage?
    let openSettings: () -> Void

    private let quickPrompts = [
        "给我一句简短的开工鼓励",
        "帮我列一个高效专注 25 分钟的小计划",
        "用三句话解释 Swift 的 async/await"
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if !session.config.hasAPIKey {
                missingKeyBanner
            }
            if let summary = session.contextSummary {
                contextBanner(summary)
            }
            messageList
            if let error = session.statusError {
                errorBar(error)
            }
            Divider()
            composer
        }
        .background(DeepSeekTheme.background)
        .environment(\.colorScheme, .light)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let avatar {
                Image(nsImage: avatar)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 34, height: 34)
                    .background(Color.white, in: Circle())
                    .overlay(Circle().stroke(DeepSeekTheme.green.opacity(0.2), lineWidth: 1))
            } else {
                Image(systemName: "leaf.fill")
                    .font(.title2)
                    .foregroundStyle(DeepSeekTheme.green)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(characterName) · DeepSeek")
                    .font(.headline)
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                ForEach(DeepSeekConfig.presetModels, id: \.self) { model in
                    Button {
                        session.selectModel(model)
                    } label: {
                        HStack {
                            Text(modelLabel(model))
                            if session.config.model == model {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                if !DeepSeekConfig.presetModels.contains(session.config.model) {
                    Divider()
                    Button(session.config.model) {}
                }
            } label: {
                Label(session.config.model, systemImage: "cpu")
                    .font(.caption)
            }
            .frame(maxWidth: 165)
            .help("快速切换 DeepSeek 模型")

            Button {
                session.clearHistory()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(session.messages.isEmpty && !session.isBusy)
            .help("清空当前对话")

            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("打开 DeepSeek 设置")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var headerSubtitle: String {
        if session.isBusy { return "思考与回复中…" }
        guard session.config.hasAPIKey else { return "未配置 API Key" }
        let suffix = session.config.globalHotkeyEnabled ? " · ⌥⇧D 唤起" : ""
        return "已配置 · \(session.config.model)\(suffix)"
    }

    private var missingKeyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill")
                .foregroundStyle(DeepSeekTheme.green)
            Text("尚未填写 DeepSeek API Key，配置后即可开始对话。")
                .font(.callout)
            Spacer()
            Button("去配置…") { openSettings() }
                .buttonStyle(.borderedProminent)
                .tint(DeepSeekTheme.green)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(DeepSeekTheme.softCard)
    }

    private func contextBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.caption2)
                .foregroundStyle(DeepSeekTheme.green)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(DeepSeekTheme.softCard.opacity(0.55))
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    if session.messages.isEmpty {
                        emptyState
                    } else {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(session.messages) { message in
                                DeepSeekBubbleRow(
                                    message: message,
                                    canRetry: session.canRetry(messageID: message.id),
                                    showReasoning: Binding(
                                        get: { session.expandedReasoningIDs.contains(message.id) },
                                        set: { open in
                                            if open { session.expandedReasoningIDs.insert(message.id) }
                                            else { session.expandedReasoningIDs.remove(message.id) }
                                        }
                                    ),
                                    copied: session.copiedMessageID == message.id,
                                    copiedCodeKey: session.copiedCodeBlockKey,
                                    onCopy: {
                                        copyToPasteboard(message.content)
                                        session.copiedMessageID = message.id
                                        let copiedID = message.id
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                            if session.copiedMessageID == copiedID { session.copiedMessageID = nil }
                                        }
                                    },
                                    onCopyCode: { key, code in
                                        copyToPasteboard(code)
                                        session.copiedCodeBlockKey = key
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                            if session.copiedCodeBlockKey == key { session.copiedCodeBlockKey = nil }
                                        }
                                    },
                                    onRetry: { session.retry(messageID: message.id) }
                                )
                                .id(message.id)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("chat-bottom")
                                .onAppear { session.isNearBottom = true }
                                .onDisappear { session.isNearBottom = false }
                        }
                        .padding(16)
                    }
                }
                .onChange(of: session.messages.count) { _, _ in
                    if session.isNearBottom {
                        scrollToBottom(proxy, animated: true)
                    }
                }
                .onChange(of: session.messages.last?.content) { _, _ in
                    maybeAutoScrollDuringStream(proxy)
                }
                .onChange(of: session.messages.last?.reasoning) { _, _ in
                    maybeAutoScrollDuringStream(proxy)
                }

                if !session.isNearBottom && !session.messages.isEmpty {
                    Button {
                        session.isNearBottom = true
                        scrollToBottom(proxy, animated: true)
                    } label: {
                        Label("回到底部", systemImage: "arrow.down")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .foregroundStyle(Color.white)
                            .background(DeepSeekTheme.green.opacity(0.92), in: Capsule())
                            .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(14)
                }
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        session.lastAutoScrollTime = ProcessInfo.processInfo.systemUptime
        if animated {
            withAnimation(.easeOut(duration: 0.16)) {
                proxy.scrollTo("chat-bottom", anchor: .bottom)
            }
        } else {
            proxy.scrollTo("chat-bottom", anchor: .bottom)
        }
    }

    private func maybeAutoScrollDuringStream(_ proxy: ScrollViewProxy) {
        guard session.isNearBottom else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - session.lastAutoScrollTime >= 0.08 else { return }
        scrollToBottom(proxy, animated: false)
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 28)
            if let avatar {
                Image(nsImage: avatar)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 104)
            }
            Text("和 \(characterName) 聊点什么？")
                .font(.title3.bold())
            Text("提问时桌宠会自动进入「思考」与「认真工作」状态，回复完成后按语气切换表情并可气泡提示。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 350)

            VStack(spacing: 8) {
                ForEach(quickPrompts, id: \.self) { prompt in
                    Button {
                        session.send(prompt)
                    } label: {
                        HStack {
                            Image(systemName: "sparkles")
                                .foregroundStyle(DeepSeekTheme.green)
                            Text(prompt)
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(DeepSeekTheme.green.opacity(0.16), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isBusy || !session.config.hasAPIKey)
                }
            }
            .frame(maxWidth: 350)

            Text(
                session.config.persistHistory
                    ? "仅在发送消息时向 \(session.config.normalizedBaseURL) 发送请求；本地对话记录已开启（0600 权限保存）。"
                    : "仅在发送消息时向 \(session.config.normalizedBaseURL) 发送请求；历史记录仅保留在本次运行内存中。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 350)
            .padding(.top, 4)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }

    private func errorBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(3)
                .textSelection(.enabled)
            Spacer()
            Button("关闭") { session.statusError = nil }
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("输入消息，按 Enter 发送（Shift+Enter 换行）…", text: $session.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(DeepSeekTheme.green.opacity(0.22), lineWidth: 1))
                .onSubmit {
                    if !session.isBusy { session.send() }
                }

            if session.isBusy {
                Button {
                    session.stopGenerating()
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .frame(minWidth: 64)
                }
                .buttonStyle(.bordered)
                .tint(.red)
            } else {
                Button {
                    session.send()
                } label: {
                    Label("发送", systemImage: "paperplane.fill")
                        .frame(minWidth: 64)
                }
                .buttonStyle(.borderedProminent)
                .tint(DeepSeekTheme.green)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func modelLabel(_ model: String) -> String {
        switch model {
        case "deepseek-chat": return "deepseek-chat（对话）"
        case "deepseek-reasoner": return "deepseek-reasoner（深度思考）"
        default: return model
        }
    }
}

private struct DeepSeekMarkdownContent: View {
    let messageID: UUID
    let text: String
    let copiedCodeKey: String?
    let onCopyCode: (String, String) -> Void

    var body: some View {
        let blocks = DeepSeekMarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                switch block {
                case .heading(let level, let heading):
                    Text(DeepSeekMarkdownParser.inlineAttributed(heading))
                        .font(level <= 2 ? .headline : .subheadline.bold())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .paragraph(let paragraph):
                    Text(DeepSeekMarkdownParser.inlineAttributed(paragraph))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .bullet(let item):
                    HStack(alignment: .top, spacing: 7) {
                        Text("•")
                            .fontWeight(.bold)
                            .foregroundStyle(DeepSeekTheme.green)
                        Text(DeepSeekMarkdownParser.inlineAttributed(item))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .quote(let quote):
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(DeepSeekTheme.green.opacity(0.45))
                            .frame(width: 3)
                        Text(DeepSeekMarkdownParser.inlineAttributed(quote))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 2)
                case .code(let language, let code):
                    let key = "\(messageID.uuidString)-\(idx)"
                    let isCopied = copiedCodeKey == key
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(language.isEmpty ? "代码" : language)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                onCopyCode(key, code)
                            } label: {
                                Label(isCopied ? "已复制" : "复制代码", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                                    .font(.caption2)
                                    .foregroundStyle(DeepSeekTheme.green)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DeepSeekTheme.softCard.opacity(0.65))

                        ScrollView(.horizontal, showsIndicators: true) {
                            Text(code)
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .background(DeepSeekTheme.codeBg)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(DeepSeekTheme.green.opacity(0.16), lineWidth: 1))
                }
            }
        }
    }
}

private struct DeepSeekBubbleRow: View {
    let message: DeepSeekMessage
    let canRetry: Bool
    let showReasoning: Binding<Bool>
    let copied: Bool
    let copiedCodeKey: String?
    let onCopy: () -> Void
    let onCopyCode: (String, String) -> Void
    let onRetry: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            if message.role == .user {
                Spacer(minLength: 56)
                Text(message.content)
                    .textSelection(.enabled)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(DeepSeekTheme.green, in: RoundedRectangle(cornerRadius: 14))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if !message.reasoning.isEmpty {
                        DisclosureGroup(isExpanded: showReasoning) {
                            Text(message.reasoning)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "brain")
                                    .foregroundStyle(DeepSeekTheme.green)
                                Text(message.isStreaming && message.content.isEmpty ? "正在深度思考…" : "思考过程")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if !message.content.isEmpty {
                        DeepSeekMarkdownContent(
                            messageID: message.id,
                            text: message.content,
                            copiedCodeKey: copiedCodeKey,
                            onCopyCode: onCopyCode
                        )
                    } else if message.isStreaming && message.reasoning.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("正在思考…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let error = message.error {
                        HStack(spacing: 8) {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                            if canRetry {
                                Button("重试") { onRetry() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }
                    }

                    if !message.isStreaming && !message.content.isEmpty {
                        HStack {
                            Spacer()
                            Button(action: onCopy) {
                                Label(copied ? "已复制" : "复制全文", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(DeepSeekTheme.green.opacity(0.14), lineWidth: 1))
                Spacer(minLength: 42)
            }
        }
    }
}

final class DeepSeekSettingsState: ObservableObject {
    @Published var draft: DeepSeekConfig
    @Published var revealKey = false
    @Published var saveFeedback: String?
    @Published var saveError: String?
    @Published var editingCharacterPrompt = false

    init(_ config: DeepSeekConfig, characterID: String) {
        self.draft = config
        self.editingCharacterPrompt = config.characterPrompts[characterID] != nil
    }
}

struct DeepSeekSettingsView: View {
    @ObservedObject var session: DeepSeekSession
    @ObservedObject var state: DeepSeekSettingsState
    let characterID: String
    let characterName: String
    let openChat: () -> Void
    let close: () -> Void

    private let contextTurnOptions: [(label: String, value: Int)] = [
        ("10 轮", 10), ("20 轮", 20), ("40 轮", 40), ("不限", 0)
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.title)
                    .foregroundStyle(DeepSeekTheme.green)
                VStack(alignment: .leading, spacing: 3) {
                    Text("DeepSeek 设置").font(.title2.bold())
                    Text("配置 API Key、模型、人设提示词与桌宠联动，仅在对话或测试时访问接口。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sectionCard("API Key") {
                        HStack(spacing: 8) {
                            Group {
                                if state.revealKey {
                                    TextField("sk-...", text: $state.draft.apiKey)
                                } else {
                                    SecureField("sk-...", text: $state.draft.apiKey)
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
                                state.draft.apiKey = ""
                            }
                            .disabled(state.draft.trimmedKey.isEmpty)
                        }
                        HStack {
                            Text("当前状态：\(state.draft.maskedKey)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("打开配置目录") {
                                let folder = session.store.url.deletingLastPathComponent()
                                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(folder)
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                        Text("保存路径：\(session.configPath)（权限 0600，仅当前用户可读，不写入项目代码）")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    sectionCard("模型、接口与上下文") {
                        HStack(spacing: 8) {
                            ForEach(DeepSeekConfig.presetModels, id: \.self) { model in
                                Button {
                                    state.draft.model = model
                                } label: {
                                    Text(model == "deepseek-chat" ? "deepseek-chat（对话）" : "deepseek-reasoner（思考）")
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .foregroundStyle(state.draft.trimmedModel == model ? Color.white : DeepSeekTheme.green)
                                        .background(
                                            state.draft.trimmedModel == model ? DeepSeekTheme.green : DeepSeekTheme.green.opacity(0.09),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }

                        HStack {
                            Text("模型名")
                                .font(.callout)
                                .frame(width: 72, alignment: .leading)
                            TextField("deepseek-chat", text: $state.draft.model)
                                .textFieldStyle(.roundedBorder)
                        }

                        HStack {
                            Text("Base URL")
                                .font(.callout)
                                .frame(width: 72, alignment: .leading)
                            TextField(DeepSeekConfig.defaultBaseURL, text: $state.draft.baseURL)
                                .textFieldStyle(.roundedBorder)
                            Button("默认") {
                                state.draft.baseURL = DeepSeekConfig.defaultBaseURL
                            }
                            .controlSize(.small)
                        }

                        if let endpoint = state.draft.chatCompletionsURL() {
                            Text("实际请求地址：\(endpoint.absoluteString)")
                                .font(.caption2)
                                .foregroundStyle(endpoint.scheme == "https" ? Color.secondary : Color.orange)
                        } else {
                            Text("接口地址格式无效，请以 https:// 开头。")
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }

                        HStack(spacing: 8) {
                            Text("上下文轮次")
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
                                        .foregroundStyle(state.draft.maxContextTurns == option.value ? Color.white : DeepSeekTheme.green)
                                        .background(
                                            state.draft.maxContextTurns == option.value ? DeepSeekTheme.green : DeepSeekTheme.green.opacity(0.09),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                    }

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
                                    .foregroundStyle(DeepSeekTheme.green)
                            }
                        }

                        TextEditor(text: activePromptBinding)
                            .font(.callout)
                            .frame(minHeight: 74, maxHeight: 110)
                            .padding(4)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(DeepSeekTheme.green.opacity(0.18), lineWidth: 1))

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
                                    state.draft.systemPrompt = DeepSeekConfig.defaultSystemPrompt
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        }
                    }

                    sectionCard("桌宠联动与唤起方式") {
                        Toggle("回复完成时在桌宠头顶气泡显示简短摘录", isOn: $state.draft.showReplyBubble)
                        Toggle("按回复语气自动切换桌宠表情（开心 / 灵感 / 害羞 / 自信 / 思考）", isOn: $state.draft.enableEmotionExpression)
                        Toggle("双击桌宠快速打开 DeepSeek 对话", isOn: $state.draft.doubleClickOpensChat)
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
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
            }

            if let banner = statusBanner {
                HStack(spacing: 8) {
                    Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(banner.isError ? Color.red : DeepSeekTheme.green)
                    Text(banner.text)
                        .font(.caption)
                        .foregroundStyle(banner.isError ? Color.red : DeepSeekTheme.green)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 8)
                .background(banner.isError ? Color.red.opacity(0.08) : DeepSeekTheme.softCard.opacity(0.7))
            }

            Divider()
            HStack(spacing: 10) {
                Button {
                    Task { await session.testConnection(with: state.draft) }
                } label: {
                    if session.connectionState == .testing {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("测试中…")
                        }
                    } else {
                        Text("测试连接")
                    }
                }
                .disabled(session.connectionState == .testing)

                Spacer()

                Button("打开对话") {
                    if saveDraft() { openChat() }
                }

                Button("保存") {
                    _ = saveDraft()
                }
                .buttonStyle(.borderedProminent)
                .tint(DeepSeekTheme.green)
                .keyboardShortcut("s", modifiers: .command)

                Button("完成") {
                    if saveDraft() { close() }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        .background(DeepSeekTheme.background)
        .environment(\.colorScheme, .light)
        .onAppear {
            session.reloadConfig()
            state.draft = session.config
            state.editingCharacterPrompt = session.config.characterPrompts[characterID] != nil
            session.connectionState = .idle
        }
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
        if let saveError = state.saveError {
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
                .foregroundStyle(selected ? Color.white : DeepSeekTheme.green)
                .background(selected ? DeepSeekTheme.green : DeepSeekTheme.green.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sectionCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(DeepSeekTheme.green)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(DeepSeekTheme.green.opacity(0.12), lineWidth: 1))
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

extension App {
    private var isVerifying: Bool { CommandLine.arguments.contains("--verify") }

    func toggleDeepSeekChat() {
        if let window = chatWindow, window.isVisible, window.isKeyWindow, NSApp.isActive {
            window.orderOut(nil)
        } else {
            openDeepSeekChat()
        }
    }

    func openDeepSeekChat() {
        deepSeekSession.reloadConfig()
        if let window = chatWindow, window.isVisible {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let avatar = catalog.pictures[.greet] ?? catalog.pictures[catalog.fallback]
        let content = DeepSeekChatView(
            session: deepSeekSession,
            characterName: catalog.info.name,
            avatar: avatar,
            openSettings: { [weak self] in self?.openDeepSeekSettings() }
        )
        let window = chatWindow ?? {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "DeskMuse · DeepSeek 对话"
            created.isReleasedWhenClosed = false
            created.contentMinSize = NSSize(width: 400, height: 460)
            if isVerifying || !created.setFrameAutosaveName("DeskMuse.DeepSeekChat") {
                created.center()
            }
            return created
        }()
        window.contentView = NSHostingView(rootView: content)
        chatWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func openDeepSeekSettings() {
        deepSeekSession.reloadConfig()
        if let window = deepSeekSettingsWindow, window.isVisible {
            deepSeekSettingsState?.draft = deepSeekSession.config
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let settingsState = DeepSeekSettingsState(deepSeekSession.config, characterID: catalog.info.id)
        deepSeekSettingsState = settingsState
        let content = DeepSeekSettingsView(
            session: deepSeekSession,
            state: settingsState,
            characterID: catalog.info.id,
            characterName: catalog.info.name,
            openChat: { [weak self] in self?.openDeepSeekChat() },
            close: { [weak self] in self?.deepSeekSettingsWindow?.close() }
        )
        let window = deepSeekSettingsWindow ?? {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 610, height: 690),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "DeskMuse · DeepSeek 设置"
            created.isReleasedWhenClosed = false
            created.contentMinSize = NSSize(width: 520, height: 540)
            if isVerifying || !created.setFrameAutosaveName("DeskMuse.DeepSeekSettings") {
                created.center()
            }
            return created
        }()
        window.contentView = NSHostingView(rootView: content)
        deepSeekSettingsWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func syncSettingsStateIfOpen(with config: DeepSeekConfig) {
        guard deepSeekSettingsWindow?.isVisible == true, let state = deepSeekSettingsState else { return }
        if state.draft.model != config.model {
            state.draft.model = config.model
        }
    }

    func refreshChatWindowChrome() {
        if let window = chatWindow {
            let avatar = catalog.pictures[.greet] ?? catalog.pictures[catalog.fallback]
            let content = DeepSeekChatView(
                session: deepSeekSession,
                characterName: catalog.info.name,
                avatar: avatar,
                openSettings: { [weak self] in self?.openDeepSeekSettings() }
            )
            window.contentView = NSHostingView(rootView: content)
        }
        if let window = deepSeekSettingsWindow, window.isVisible {
            let settingsState = DeepSeekSettingsState(deepSeekSession.config, characterID: catalog.info.id)
            deepSeekSettingsState = settingsState
            let content = DeepSeekSettingsView(
                session: deepSeekSession,
                state: settingsState,
                characterID: catalog.info.id,
                characterName: catalog.info.name,
                openChat: { [weak self] in self?.openDeepSeekChat() },
                close: { [weak self] in self?.deepSeekSettingsWindow?.close() }
            )
            window.contentView = NSHostingView(rootView: content)
        }
    }
}
