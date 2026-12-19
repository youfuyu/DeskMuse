import AppKit
import SwiftUI

private enum AIChatTheme {
    static let green = Color(red: 0.24, green: 0.41, blue: 0.31)
    static let background = Color(red: 0.945, green: 0.958, blue: 0.93)
    static let softCard = Color(red: 0.89, green: 0.94, blue: 0.87)
    static let codeBg = Color(red: 0.955, green: 0.965, blue: 0.95)
}

struct AIChatView: View {
    @ObservedObject var session: AIChatSession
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
            if !session.activeProvider.isReady {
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
        .background(AIChatTheme.background)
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
                    .overlay(Circle().stroke(AIChatTheme.green.opacity(0.2), lineWidth: 1))
            } else {
                Image(systemName: "leaf.fill")
                    .font(.title2)
                    .foregroundStyle(AIChatTheme.green)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(characterName)
                    .font(.headline)
                    .lineLimit(1)
                if let subtitle = headerSubtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Menu {
                Section("切换服务商") {
                    ForEach(session.config.providers) { provider in
                        Button {
                            session.selectProvider(provider.id)
                        } label: {
                            HStack {
                                Text("\(provider.name) · \(provider.model)")
                                if provider.id == session.activeProvider.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                if !session.activeProvider.presetModels.isEmpty {
                    Section("\(session.activeProvider.name) 常用模型") {
                        ForEach(session.activeProvider.presetModels, id: \.self) { model in
                            Button {
                                session.selectModel(model)
                            } label: {
                                HStack {
                                    Text(model)
                                    if session.activeProvider.model == model {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
                Divider()
                Button("管理服务商与模型…") { openSettings() }
            } label: {
                Label(session.activeProvider.model, systemImage: "cpu")
                    .font(.caption)
            }
            .frame(maxWidth: 185)
            .help("快速切换 AI 服务商或模型")

            Menu {
                Button {
                    session.newThread()
                } label: {
                    Label("新建对话", systemImage: "square.and.pencil")
                }
                if !session.threads.isEmpty {
                    Divider()
                    Section("最近会话") {
                        ForEach(session.threads) { thread in
                            Button {
                                session.selectThread(thread.id)
                            } label: {
                                HStack {
                                    Text(thread.title)
                                    if thread.id == session.activeThreadID {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
                if session.threads.count > 1 {
                    Divider()
                    Button("删除当前会话", role: .destructive) {
                        session.deleteThread(session.activeThreadID)
                    }
                }
                if !session.messages.isEmpty || session.threads.count > 1 {
                    Button("清空全部会话", role: .destructive) {
                        session.clearHistory()
                    }
                }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("切换或管理会话")

            Button {
                session.newThread()
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .buttonStyle(.borderless)
            .disabled(session.messages.isEmpty && !session.isBusy)
            .help("新建对话")

            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("打开 AI 模型设置")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var headerSubtitle: String? {
        if session.isBusy {
            let hasContent = session.messages.last.map { !$0.content.isEmpty } ?? false
            return hasContent ? "回复中…" : "思考中…"
        }
        if !session.activeProvider.isReady {
            return "未配置模型密钥"
        }
        return nil
    }

    private var missingKeyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill")
                .foregroundStyle(AIChatTheme.green)
            Text("尚未填写 \(session.activeProvider.name) 的 API Key，配置后即可开始对话。")
                .font(.callout)
            Spacer()
            Button("去配置…") { openSettings() }
                .buttonStyle(.borderedProminent)
                .tint(AIChatTheme.green)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(AIChatTheme.softCard)
    }

    private func contextBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.caption2)
                .foregroundStyle(AIChatTheme.green)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(AIChatTheme.softCard.opacity(0.55))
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
                                AIBubbleRow(
                                    message: message,
                                    canRetry: session.canRetry(messageID: message.id),
                                    canRegenerate: session.canRegenerate(messageID: message.id),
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
                                    onRetry: { session.retry(messageID: message.id) },
                                    onRegenerate: { session.regenerate(messageID: message.id) }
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
                            .background(AIChatTheme.green.opacity(0.92), in: Capsule())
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
            Text("提问时桌宠会自动联动思考、打字与完成表情。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            VStack(spacing: 8) {
                ForEach(quickPrompts, id: \.self) { prompt in
                    Button {
                        session.send(prompt)
                    } label: {
                        HStack {
                            Image(systemName: "sparkles")
                                .foregroundStyle(AIChatTheme.green)
                            Text(prompt)
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AIChatTheme.green.opacity(0.16), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isBusy || !session.activeProvider.isReady)
                }
            }
            .frame(maxWidth: 360)

            Text(
                session.config.persistHistory
                    ? "仅在发送时请求已配置接口 · 已开启本地 0600 记录保存"
                    : "仅在发送时请求已配置接口 · 记录仅保存在本次内存中"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)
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
            ZStack(alignment: .topLeading) {
                AIComposerInput(
                    text: $session.draft,
                    focusTrigger: session.focusTrigger,
                    isDisabled: session.isBusy,
                    onSubmit: {
                        if !session.isBusy { session.send() }
                    }
                )
                .frame(height: composerHeight)

                if session.draft.isEmpty {
                    Text("输入消息，按 Enter 发送（Shift+Enter 换行）…")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary.opacity(0.75))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .allowsHitTesting(false)
                }
            }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(AIChatTheme.green.opacity(0.22), lineWidth: 1))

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
                .tint(AIChatTheme.green)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var composerHeight: CGFloat {
        let lines = max(1, session.draft.components(separatedBy: .newlines).count)
        let extraWraps = max(0, session.draft.count / 36)
        let estimated = CGFloat(min(5, max(lines, 1 + extraWraps))) * 19 + 17
        return min(112, max(36, estimated))
    }
}

/// Native NSTextView composer: auto-focus on open, IME-safe Enter, and Esc-to-dismiss.
private final class ComposerNSTextView: NSTextView {
    var onSubmit: (() -> Void)?

    override func doCommand(by selector: Selector) {
        if selector == #selector(insertNewline(_:)) {
            if hasMarkedText() {
                super.doCommand(by: selector)
                return
            }
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) || flags.contains(.option) {
                insertNewlineIgnoringFieldEditor(nil)
            } else {
                onSubmit?()
            }
            return
        }
        if selector == #selector(cancelOperation(_:)) {
            if hasMarkedText() {
                super.doCommand(by: selector)
            } else {
                window?.orderOut(nil)
            }
            return
        }
        super.doCommand(by: selector)
    }
}

private final class AIChatWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

private struct AIComposerInput: NSViewRepresentable {
    @Binding var text: String
    let focusTrigger: Int
    let isDisabled: Bool
    let onSubmit: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AIComposerInput
        var lastFocusTrigger: Int = -1
        weak var textView: ComposerNSTextView?

        init(_ parent: AIComposerInput) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            if parent.text != tv.string {
                parent.text = tv.string
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let tv = ComposerNSTextView()
        tv.delegate = context.coordinator
        tv.drawsBackground = false
        tv.isRichText = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.allowsUndo = true
        tv.font = .systemFont(ofSize: 13.5)
        tv.textColor = NSColor(red: 0.12, green: 0.16, blue: 0.13, alpha: 1)
        tv.insertionPointColor = NSColor(red: 0.24, green: 0.41, blue: 0.31, alpha: 1)
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.string = text
        tv.onSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSubmit()
        }

        scroll.documentView = tv
        context.coordinator.textView = tv
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView else { return }
        if tv.string != text && !tv.hasMarkedText() {
            tv.string = text
        }
        tv.isEditable = !isDisabled
        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async {
                tv.window?.makeFirstResponder(tv)
            }
        }
    }
}

private struct AIMarkdownContent: View {
    let messageID: UUID
    let text: String
    let copiedCodeKey: String?
    let onCopyCode: (String, String) -> Void

    var body: some View {
        let blocks = AIMarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                switch block {
                case .heading(let level, let heading):
                    Text(AIMarkdownParser.inlineAttributed(heading))
                        .font(level <= 2 ? .headline : .subheadline.bold())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .paragraph(let paragraph):
                    Text(AIMarkdownParser.inlineAttributed(paragraph))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .bullet(let item):
                    HStack(alignment: .top, spacing: 7) {
                        Text("•")
                            .fontWeight(.bold)
                            .foregroundStyle(AIChatTheme.green)
                        Text(AIMarkdownParser.inlineAttributed(item))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .quote(let quote):
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(AIChatTheme.green.opacity(0.45))
                            .frame(width: 3)
                        Text(AIMarkdownParser.inlineAttributed(quote))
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
                                    .foregroundStyle(AIChatTheme.green)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AIChatTheme.softCard.opacity(0.65))

                        ScrollView(.horizontal, showsIndicators: true) {
                            Text(code)
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .background(AIChatTheme.codeBg)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(AIChatTheme.green.opacity(0.16), lineWidth: 1))
                }
            }
        }
    }
}

private struct AIBubbleRow: View {
    let message: AIMessage
    let canRetry: Bool
    let canRegenerate: Bool
    let showReasoning: Binding<Bool>
    let copied: Bool
    let copiedCodeKey: String?
    let onCopy: () -> Void
    let onCopyCode: (String, String) -> Void
    let onRetry: () -> Void
    let onRegenerate: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            if message.role == .user {
                Spacer(minLength: 56)
                Text(message.content)
                    .textSelection(.enabled)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(AIChatTheme.green, in: RoundedRectangle(cornerRadius: 14))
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
                                    .foregroundStyle(AIChatTheme.green)
                                Text(message.isStreaming && message.content.isEmpty ? "正在深度思考…" : "思考过程")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if !message.content.isEmpty {
                        AIMarkdownContent(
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
                        HStack(spacing: 12) {
                            if let meta = metadataText {
                                Text(meta)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary.opacity(0.8))
                                    .lineLimit(1)
                            }
                            Spacer()
                            if canRegenerate {
                                Button(action: onRegenerate) {
                                    Label("重新生成", systemImage: "arrow.clockwise")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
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
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(AIChatTheme.green.opacity(0.14), lineWidth: 1))
                Spacer(minLength: 42)
            }
        }
    }

    private var metadataText: String? {
        var parts: [String] = []
        if let model = message.modelName, !model.isEmpty {
            parts.append(model)
        }
        if let seconds = message.durationSeconds {
            parts.append(String(format: "%.1fs", seconds))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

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

extension App {
    private var isVerifying: Bool { CommandLine.arguments.contains("--verify") }

    func toggleAIChat() {
        if let window = chatWindow, window.isVisible, window.isKeyWindow, NSApp.isActive {
            window.orderOut(nil)
        } else {
            openAIChat()
        }
    }

    func openAIChat() {
        aiSession.reloadConfig()
        if let window = chatWindow, window.isVisible {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            aiSession.requestComposerFocus()
            return
        }
        let avatar = catalog.pictures[.greet] ?? catalog.pictures[catalog.fallback]
        let content = AIChatView(
            session: aiSession,
            characterName: catalog.info.name,
            avatar: avatar,
            openSettings: { [weak self] in self?.openAISettings() }
        )
        let window = chatWindow ?? {
            let created = AIChatWindow(
                contentRect: NSRect(x: 0, y: 0, width: 510, height: 630),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "DeskMuse · AI 对话"
            created.isReleasedWhenClosed = false
            created.contentMinSize = NSSize(width: 410, height: 460)
            if isVerifying || !created.setFrameAutosaveName("DeskMuse.AIChat") {
                created.center()
            }
            return created
        }()
        window.contentView = NSHostingView(rootView: content)
        chatWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        aiSession.requestComposerFocus()
    }

    func openAISettings() {
        openSettings(tab: .ai)
    }

    func syncAISettingsStateIfOpen(with config: AIChatConfig) {
        guard settingsWindow?.isVisible == true, let state = settingsState?.aiState else { return }
        if state.draft.activeProviderID != config.activeProviderID ||
           state.draft.activeProvider.model != config.activeProvider.model {
            state.draft = config
        }
    }

    func refreshChatWindowChrome() {
        if let window = chatWindow {
            let avatar = catalog.pictures[.greet] ?? catalog.pictures[catalog.fallback]
            let content = AIChatView(
                session: aiSession,
                characterName: catalog.info.name,
                avatar: avatar,
                openSettings: { [weak self] in self?.openAISettings() }
            )
            window.contentView = NSHostingView(rootView: content)
        }
    }
}
