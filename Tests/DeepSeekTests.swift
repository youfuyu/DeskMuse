import DeskMuseTasks
import Foundation
import Testing
@testable import DeskMuse

private struct MockDeepSeekTransport: DeepSeekTransport {
    let chunks: [DeepSeekChunk]
    let error: Error?
    let delayNanoseconds: UInt64

    init(chunks: [DeepSeekChunk] = [], error: Error? = nil, delayNanoseconds: UInt64 = 0) {
        self.chunks = chunks
        self.error = error
        self.delayNanoseconds = delayNanoseconds
    }

    func stream(request: URLRequest, onChunk: @escaping @Sendable (DeepSeekChunk) async -> Void) async throws {
        for chunk in chunks {
            try Task.checkCancellation()
            if delayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
            await onChunk(chunk)
        }
        if let error { throw error }
    }

    func testConnection(request: URLRequest) async throws {
        if let error { throw error }
    }
}

@Test func deepSeekConfigURLNormalizationAndValidation() throws {
    var config = DeepSeekConfig()
    #expect(!config.hasAPIKey)
    #expect(config.maskedKey == "未配置")
    #expect(config.chatCompletionsURL()?.absoluteString == "https://api.deepseek.com/chat/completions")
    try config.validateForSave()
    #expect(throws: DeepSeekError.missingAPIKey) { _ = try config.validated() }

    config.apiKey = "  sk-1234567890abcd  "
    #expect(config.hasAPIKey)
    #expect(config.maskedKey == "sk-123...abcd")
    config.baseURL = "https://api.deepseek.com/v1/"
    #expect(config.chatCompletionsURL()?.absoluteString == "https://api.deepseek.com/v1/chat/completions")

    config.baseURL = "https://example.com/v1/chat/completions"
    #expect(config.chatCompletionsURL()?.absoluteString == "https://example.com/v1/chat/completions")

    config.baseURL = "ftp://api.deepseek.com"
    #expect(config.chatCompletionsURL() == nil)
    #expect(throws: DeepSeekError.invalidBaseURL) { try config.validateForSave() }
    #expect(throws: DeepSeekError.invalidBaseURL) { _ = try config.validated() }

    config.baseURL = DeepSeekConfig.defaultBaseURL
    config.model = "   "
    #expect(throws: DeepSeekError.emptyModel) { try config.validateForSave() }
    #expect(throws: DeepSeekError.emptyModel) { _ = try config.validated() }

    config.model = DeepSeekConfig.defaultModel
    config.systemPrompt = "全局人设"
    config.characterPrompts["chatgpt"] = "ChatGPT 专属人设"
    #expect(config.effectiveSystemPrompt(for: "chatgpt") == "ChatGPT 专属人设")
    #expect(config.effectiveSystemPrompt(for: "other") == "全局人设")
}

@Test func deepSeekStoreEnforces0600AndRejectsSymlink() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("deskmuse-deepseek-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }

    let store = DeepSeekStore(home: home)
    let saved = DeepSeekConfig(
        apiKey: " sk-test-secret-9999 ",
        baseURL: "https://api.deepseek.com/",
        model: "deepseek-reasoner",
        systemPrompt: "你是测试伙伴",
        characterPrompts: ["chatgpt": "小叶子专属"],
        showReplyBubble: false,
        enableEmotionExpression: false,
        maxContextTurns: 10,
        persistHistory: true,
        doubleClickOpensChat: false,
        globalHotkeyEnabled: false
    )
    try store.save(saved)

    let attrs = try fm.attributesOfItem(atPath: store.url.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    #expect((perms & 0o777) == 0o600)

    let loaded = store.load()
    #expect(loaded.apiKey == "sk-test-secret-9999")
    #expect(loaded.baseURL == "https://api.deepseek.com")
    #expect(loaded.model == "deepseek-reasoner")
    #expect(loaded.systemPrompt == "你是测试伙伴")
    #expect(loaded.characterPrompts["chatgpt"] == "小叶子专属")
    #expect(loaded.showReplyBubble == false)
    #expect(loaded.enableEmotionExpression == false)
    #expect(loaded.maxContextTurns == 10)
    #expect(loaded.persistHistory == true)
    #expect(loaded.doubleClickOpensChat == false)
    #expect(loaded.globalHotkeyEnabled == false)

    #expect(throws: DeepSeekError.invalidBaseURL) {
        try store.save(DeepSeekConfig(apiKey: "sk-x", baseURL: "bad://host"))
    }

    let decoy = home.appendingPathComponent("decoy.json")
    try Data("{}".utf8).write(to: decoy)
    try fm.removeItem(at: store.url)
    try fm.createSymbolicLink(at: store.url, withDestinationURL: decoy)
    #expect(throws: DeepSeekError.self) { try store.save(saved) }
    #expect(!store.load().hasAPIKey)
}

@Test func deepSeekStreamParserHandlesSSEAndErrors() {
    #expect(DeepSeekStreamParser.parseLine("") == .ignore)
    #expect(DeepSeekStreamParser.parseLine(": keep-alive") == .ignore)
    #expect(DeepSeekStreamParser.parseLine("data: [DONE]") == .done)

    let reasoningLine = #"data: {"choices":[{"delta":{"reasoning_content":"先分析问题"}}]}"#
    #expect(DeepSeekStreamParser.parseLine(reasoningLine) == .chunk(DeepSeekChunk(reasoning: "先分析问题", content: "")))

    let contentLine = #"data: {"choices":[{"delta":{"content":"你好！"}}]}"#
    #expect(DeepSeekStreamParser.parseLine(contentLine) == .chunk(DeepSeekChunk(reasoning: "", content: "你好！")))

    let errData = Data(#"{"error":{"message":"Authentication Fails"}}"#.utf8)
    #expect(DeepSeekStreamParser.extractErrorMessage(from: errData) == "Authentication Fails")

    let snippet = DeepSeekStreamParser.bubbleSnippet(from: "\n# 标题\n第二行", limit: 10)
    #expect(snippet == "标题")
    let long = DeepSeekStreamParser.bubbleSnippet(from: "这是一段非常非常长的回复内容用来测试截断效果", limit: 8)
    #expect(long == "这是一段非常非常…")
}

@Test func deepSeekMarkdownAndEmotionAnalysis() {
    let md = """
    ## 步骤说明
    - 第一步 **准备**
    > 小提示
    ```swift
    let x = 1
    ```
    最后一段
    """
    let blocks = DeepSeekMarkdownParser.parse(md)
    #expect(blocks == [
        .heading(level: 2, text: "步骤说明"),
        .bullet("第一步 **准备**"),
        .quote("小提示"),
        .code(language: "swift", content: "let x = 1"),
        .paragraph("最后一段")
    ])

    let streamingFence = "先看代码：\n```python\nprint(1)"
    #expect(DeepSeekMarkdownParser.parse(streamingFence) == [
        .paragraph("先看代码："),
        .code(language: "python", content: "print(1)")
    ])

    #expect(DeepSeekEmotionAnalyzer.preferredPose(for: "哈哈太棒了，加油！") == .happy)
    #expect(DeepSeekEmotionAnalyzer.preferredPose(for: "过奖啦，有点不好意思") == .shy)
    #expect(DeepSeekEmotionAnalyzer.preferredPose(for: "交给我，没问题！") == .confidence)
    #expect(DeepSeekEmotionAnalyzer.preferredPose(for: "这里需要注意权限风险") == .thinking)
    #expect(DeepSeekEmotionAnalyzer.preferredPose(for: "下面是整理好的方案") == .idea)
    #expect(DeepSeekEmotionAnalyzer.preferredPose(for: "过奖啦", available: [.rest, .idea]) == .idea)
}

@Test func deepSeekRequestBuilderTrimsContextAndUsesCharacterPrompt() throws {
    let config = DeepSeekConfig(
        apiKey: "sk-abc",
        model: "deepseek-reasoner",
        systemPrompt: "默认提示",
        characterPrompts: ["chatgpt": "角色专属提示"],
        maxContextTurns: 2
    )
    let history = [
        DeepSeekMessage(role: .user, content: "旧问题 1"),
        DeepSeekMessage(role: .assistant, content: "旧回答 1", reasoning: "内部推理不应回传"),
        DeepSeekMessage(role: .user, content: "问题 2"),
        DeepSeekMessage(role: .assistant, content: "回答 2"),
        DeepSeekMessage(role: .user, content: "问题 3"),
        DeepSeekMessage(role: .user, content: "补充 3")
    ]
    let request = try DeepSeekSession.buildRequest(
        config: config,
        history: history,
        stream: true,
        characterID: "chatgpt"
    )
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-abc")
    let body = try #require(request.httpBody)
    let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["model"] as? String == "deepseek-reasoner")
    let messages = try #require(json["messages"] as? [[String: String]])
    #expect(messages == [
        ["role": "system", "content": "角色专属提示"],
        ["role": "user", "content": "问题 2"],
        ["role": "assistant", "content": "回答 2"],
        ["role": "user", "content": "问题 3\n\n补充 3"]
    ])
    #expect(!String(decoding: body, as: UTF8.self).contains("内部推理不应回传"))
    #expect(!String(decoding: body, as: UTF8.self).contains("旧问题 1"))
}

@MainActor @Test func deepSeekSessionDrivesPetTaskLifecycleAndOptionalPersistence() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("deskmuse-chat-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }

    let store = DeepSeekStore(home: home)
    try store.save(DeepSeekConfig(apiKey: "sk-valid-key", model: "deepseek-reasoner", persistHistory: true))

    let center = TaskCenter()
    let source = DeepSeekTaskSource()
    center.connect(source)

    var model = Behavior()
    let mapping = TaskMapping(profiles: [
        "chat": TaskProfile(name: "AI 对话", working: "working", thinking: "thinking", success: "idea", failure: "confused")
    ])
    var observedPoses: [Pose] = []
    center.onChange = { update in
        mapping.present(update, on: &model, at: 10)
        observedPoses.append(model.pose)
    }

    let transport = MockDeepSeekTransport(chunks: [
        DeepSeekChunk(reasoning: "思考步骤 1", content: ""),
        DeepSeekChunk(reasoning: "", content: "太棒了，加油完成它！")
    ])
    let session = DeepSeekSession(store: store, taskSource: source, transport: transport)
    var outcome: ChatReplyOutcome?
    session.onReplyFinished = { outcome = $0 }

    let task = try #require(session.send("你好"))
    await task.value

    #expect(observedPoses == [.thinking, .working, .idea])
    #expect(outcome == ChatReplyOutcome(snippet: "太棒了，加油完成它！", emotion: .happy))
    #expect(session.messages.count == 2)
    #expect(fm.fileExists(atPath: store.historyURL.path))
    let historyPerms = ((try fm.attributesOfItem(atPath: store.historyURL.path))[.posixPermissions] as? NSNumber)?.intValue ?? 0
    #expect((historyPerms & 0o777) == 0o600)

    let restored = DeepSeekSession(store: store, taskSource: DeepSeekTaskSource(), transport: transport)
    #expect(restored.messages.count == 2)
    #expect(restored.messages[1].content == "太棒了，加油完成它！")

    var disablePersist = session.config
    disablePersist.persistHistory = false
    try session.saveConfig(disablePersist)
    #expect(!fm.fileExists(atPath: store.historyURL.path))
}

@MainActor @Test func deepSeekSessionHandlesErrorSafeRetryAndCancellation() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("deskmuse-err-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }

    let store = DeepSeekStore(home: home)
    try store.save(DeepSeekConfig(apiKey: "sk-valid-key"))

    let center = TaskCenter()
    let source = DeepSeekTaskSource()
    center.connect(source)

    var model = Behavior()
    let mapping = TaskMapping(profiles: [
        "chat": TaskProfile(name: "AI 对话", working: "working", thinking: "thinking", success: "idea", failure: "confused")
    ])
    center.onChange = { mapping.present($0, on: &model, at: 20) }

    let failing = DeepSeekSession(
        store: store,
        taskSource: source,
        transport: MockDeepSeekTransport(error: DeepSeekError.httpStatus(401, "Invalid API key"))
    )
    let failTask = try #require(failing.send("第一次提问"))
    await failTask.value
    let failedID = try #require(failing.messages.last?.id)
    #expect(failing.canRetry(messageID: failedID))
    #expect(model.pose == .confused && model.speaking)

    // After sending a newer turn, retrying the superseded failed ID must be ignored.
    let secondTask = try #require(failing.send("第二次提问"))
    await secondTask.value
    #expect(!failing.canRetry(messageID: failedID))
    let countBefore = failing.messages.count
    failing.retry(messageID: failedID)
    #expect(failing.messages.count == countBefore)

    let slow = DeepSeekSession(
        store: store,
        taskSource: source,
        transport: MockDeepSeekTransport(
            chunks: [DeepSeekChunk(reasoning: "慢速思考", content: "")],
            delayNanoseconds: 500_000_000
        )
    )
    let cancelTask = try #require(slow.send("测试取消"))
    #expect(model.pose == .thinking)
    slow.stopGenerating()
    await cancelTask.value
    #expect(!slow.isBusy && center.engine.runs.isEmpty && model.taskPose == nil)
}
