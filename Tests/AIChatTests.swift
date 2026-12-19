import DeskMuseTasks
import Foundation
import Testing
@testable import DeskMuse

private struct MockAITransport: AITransport {
    let chunks: [AIChunk]
    let error: Error?
    let delayNanoseconds: UInt64

    init(chunks: [AIChunk] = [], error: Error? = nil, delayNanoseconds: UInt64 = 0) {
        self.chunks = chunks
        self.error = error
        self.delayNanoseconds = delayNanoseconds
    }

    func stream(
        request: URLRequest,
        adapter: any AIProviderAdapter,
        onChunk: @escaping @Sendable (AIChunk) async -> Void
    ) async throws {
        for chunk in chunks {
            try Task.checkCancellation()
            if delayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
            await onChunk(chunk)
        }
        if let error { throw error }
    }

    func testConnection(request: URLRequest, adapter: any AIProviderAdapter) async throws {
        if let error { throw error }
    }
}

@Test func aiProviderEndpointsValidationAndLocalModelSupport() throws {
    var openai = AIProviderTemplate.openai.makeProfile()
    #expect(!openai.isReady)
    #expect(openai.endpointURL()?.absoluteString == "https://api.openai.com/v1/chat/completions")
    #expect(throws: AIChatError.missingAPIKey("OpenAI")) { _ = try openai.validatedForRequest() }

    openai.apiKey = "  sk-1234567890abcd  "
    #expect(openai.isReady && openai.maskedKey == "sk-123...abcd")
    openai.baseURL = "https://proxy.example.com/v1/chat/completions"
    #expect(openai.endpointURL()?.absoluteString == "https://proxy.example.com/v1/chat/completions")

    var claude = AIProviderTemplate.anthropic.makeProfile()
    #expect(claude.endpointURL()?.absoluteString == "https://api.anthropic.com/v1/messages")
    claude.baseURL = "https://api.anthropic.com"
    #expect(claude.endpointURL()?.absoluteString == "https://api.anthropic.com/v1/messages")
    claude.baseURL = "ftp://bad.host"
    #expect(claude.endpointURL() == nil)
    #expect(throws: AIChatError.invalidBaseURL) { try claude.validateForSave() }

    // Local Ollama requires no API key and omits Authorization header.
    let ollama = AIProviderTemplate.ollama.makeProfile()
    #expect(ollama.isReady && ollama.maskedKey == "无需密钥")
    let request = try OpenAICompatibleAdapter().makeRequest(
        provider: ollama,
        systemPrompt: "",
        turns: [ConversationTurn(role: "user", content: "hello")],
        stream: true,
        maxTokens: nil
    )
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(request.url?.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
}

@Test func aiStoreEnforces0600RejectsSymlinkAndMigratesLegacyDeepSeekConfig() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("deskmuse-ai-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }

    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    let legacyJSON = """
    {
      "apiKey": "sk-legacy-migrated-key",
      "baseURL": "https://api.deepseek.com",
      "model": "deepseek-reasoner",
      "systemPrompt": "旧版人设",
      "showReplyBubble": false
    }
    """
    let store = AIConfigStore(home: home)
    try Data(legacyJSON.utf8).write(to: store.legacyConfigURL)

    // Loading without ai.json migrates legacy deepseek.json into 0600 ai.json seamlessly.
    let migrated = store.load()
    #expect(migrated.activeProvider.id == "deepseek")
    #expect(migrated.activeProvider.apiKey == "sk-legacy-migrated-key")
    #expect(migrated.activeProvider.model == "deepseek-reasoner")
    #expect(migrated.systemPrompt == "旧版人设")
    #expect(migrated.showReplyBubble == false)
    #expect(fm.fileExists(atPath: store.url.path))
    let migratedPerms = ((try fm.attributesOfItem(atPath: store.url.path))[.posixPermissions] as? NSNumber)?.intValue ?? 0
    #expect((migratedPerms & 0o777) == 0o600)

    var claude = AIProviderTemplate.anthropic.makeProfile()
    claude.apiKey = "sk-ant-test"
    var multi = migrated
    multi.providers.append(claude)
    multi.activeProviderID = claude.id
    multi.characterPrompts["chatgpt"] = "专属人设"
    try store.save(multi)

    let reloaded = store.load()
    #expect(reloaded.providers.count == 2)
    #expect(reloaded.activeProvider.id == "anthropic")
    #expect(reloaded.effectiveSystemPrompt(for: "chatgpt") == "专属人设")
    #expect(reloaded.effectiveSystemPrompt(for: "other") == "旧版人设")

    var broken = multi
    broken.providers[0].baseURL = "bad://host"
    #expect(throws: AIChatError.invalidBaseURL) { try store.save(broken) }

    let decoy = home.appendingPathComponent("decoy.json")
    try Data("{}".utf8).write(to: decoy)
    try fm.removeItem(at: store.url)
    try fm.createSymbolicLink(at: store.url, withDestinationURL: decoy)
    #expect(throws: AIChatError.self) { try store.save(multi) }
}

@Test func openAIAndAnthropicAdaptersParseStreamsAndBuildRequests() throws {
    let openAI = OpenAICompatibleAdapter()
    #expect(openAI.parseStreamLine("") == .ignore)
    #expect(openAI.parseStreamLine(": keep-alive") == .ignore)
    #expect(openAI.parseStreamLine("data: [DONE]") == .done)
    #expect(
        openAI.parseStreamLine(#"data: {"choices":[{"delta":{"reasoning_content":"先推理"}}]}"#)
            == .chunk(AIChunk(reasoning: "先推理", content: ""))
    )
    #expect(
        openAI.parseStreamLine(#"data: {"choices":[{"delta":{"content":"你好！"}}]}"#)
            == .chunk(AIChunk(reasoning: "", content: "你好！"))
    )

    let anthropic = AnthropicAdapter()
    var claude = AIProviderTemplate.anthropic.makeProfile()
    claude.apiKey = "sk-ant-secret"
    let request = try anthropic.makeRequest(
        provider: claude,
        systemPrompt: "Claude 提示词",
        turns: [ConversationTurn(role: "user", content: "hi")],
        stream: true,
        maxTokens: 256
    )
    #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-secret")
    #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    let body = try #require(request.httpBody)
    let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["system"] as? String == "Claude 提示词")
    #expect(json["max_tokens"] as? Int == 256)

    #expect(
        anthropic.parseStreamLine(#"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"思考中"}}"#)
            == .chunk(AIChunk(reasoning: "思考中", content: ""))
    )
    #expect(
        anthropic.parseStreamLine(#"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"答复内容"}}"#)
            == .chunk(AIChunk(reasoning: "", content: "答复内容"))
    )
    #expect(anthropic.parseStreamLine(#"data: {"type":"message_stop"}"#) == .done)

    let nonStream = Data(#"{"content":[{"type":"thinking","thinking":"步骤"},{"type":"text","text":"结论"}]}"#.utf8)
    #expect(anthropic.parseNonStreamBody(nonStream) == AIChunk(reasoning: "步骤", content: "结论"))
}

@Test func aiMarkdownFormattingAndEmotionAnalysis() {
    let md = """
    ## 步骤说明
    - 第一步 **准备**
    > 小提示
    ```swift
    let x = 1
    ```
    最后一段
    """
    #expect(AIMarkdownParser.parse(md) == [
        .heading(level: 2, text: "步骤说明"),
        .bullet("第一步 **准备**"),
        .quote("小提示"),
        .code(language: "swift", content: "let x = 1"),
        .paragraph("最后一段")
    ])

    let streamingFence = "先看代码：\n```python\nprint(1)"
    #expect(AIMarkdownParser.parse(streamingFence) == [
        .paragraph("先看代码："),
        .code(language: "python", content: "print(1)")
    ])

    #expect(AIEmotionAnalyzer.preferredPose(for: "哈哈太棒了，加油！") == .happy)
    #expect(AIEmotionAnalyzer.preferredPose(for: "过奖啦，有点不好意思") == .shy)
    #expect(AIEmotionAnalyzer.preferredPose(for: "交给我，没问题！") == .confidence)
    #expect(AIEmotionAnalyzer.preferredPose(for: "这里需要注意权限风险") == .thinking)
    #expect(AIEmotionAnalyzer.preferredPose(for: "下面是整理好的方案") == .idea)
    #expect(AIEmotionAnalyzer.preferredPose(for: "过奖啦", available: [.rest, .idea]) == .idea)

    #expect(AIConversationFormatter.bubbleSnippet(from: "\n# 标题\n第二行", limit: 10) == "标题")
    #expect(AIConversationFormatter.bubbleSnippet(from: "这是一段非常非常长的回复内容用来测试截断效果", limit: 8) == "这是一段非常非常…")
}

@Test func aiRequestBuilderTrimsContextAndUsesCharacterPrompt() throws {
    var provider = AIProviderTemplate.deepseek.makeProfile()
    provider.apiKey = "sk-abc"
    provider.model = "deepseek-reasoner"
    let config = AIChatConfig(
        activeProviderID: provider.id,
        providers: [provider],
        systemPrompt: "默认提示",
        characterPrompts: ["chatgpt": "角色专属提示"],
        maxContextTurns: 2
    )
    let history = [
        AIMessage(role: .user, content: "旧问题 1"),
        AIMessage(role: .assistant, content: "旧回答 1", reasoning: "内部推理不应回传"),
        AIMessage(role: .user, content: "问题 2"),
        AIMessage(role: .assistant, content: "回答 2"),
        AIMessage(role: .user, content: "问题 3"),
        AIMessage(role: .user, content: "补充 3")
    ]
    let built = try AIChatSession.buildRequest(
        config: config,
        history: history,
        stream: true,
        characterID: "chatgpt"
    )
    #expect(built.request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-abc")
    let body = try #require(built.request.httpBody)
    let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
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

@MainActor @Test func aiSessionLifecycleProviderSwitchAndOptionalPersistence() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("deskmuse-chat-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }

    var p1 = AIProviderTemplate.deepseek.makeProfile()
    p1.apiKey = "sk-valid-key"
    let p2 = AIProviderTemplate.ollama.makeProfile()
    let store = AIConfigStore(home: home)
    try store.save(AIChatConfig(activeProviderID: p1.id, providers: [p1, p2], persistHistory: true))

    let center = TaskCenter()
    let source = AIChatTaskSource()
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

    let transport = MockAITransport(chunks: [
        AIChunk(reasoning: "思考步骤 1", content: ""),
        AIChunk(reasoning: "", content: "太棒了，加油完成它！")
    ])
    let session = AIChatSession(store: store, taskSource: source, transport: transport)
    var outcome: ChatReplyOutcome?
    session.onReplyFinished = { outcome = $0 }

    let task = try #require(session.send("你好"))
    await task.value

    #expect(observedPoses == [.thinking, .working, .idea])
    #expect(outcome == ChatReplyOutcome(snippet: nil, emotion: .happy))
    #expect(session.messages.count == 2)
    #expect(fm.fileExists(atPath: store.historyURL.path))
    let historyPerms = ((try fm.attributesOfItem(atPath: store.historyURL.path))[.posixPermissions] as? NSNumber)?.intValue ?? 0
    #expect((historyPerms & 0o777) == 0o600)

    session.selectProvider(p2.id)
    #expect(session.activeProvider.id == p2.id)

    let restored = AIChatSession(store: store, taskSource: AIChatTaskSource(), transport: transport)
    #expect(restored.activeProvider.id == p2.id)
    #expect(restored.messages.count == 2)

    var disablePersist = session.config
    disablePersist.persistHistory = false
    try session.saveConfig(disablePersist)
    #expect(!fm.fileExists(atPath: store.historyURL.path))
}

@MainActor @Test func aiSessionHandlesErrorSafeRetryAndCancellation() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("deskmuse-err-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }

    var provider = AIProviderTemplate.openai.makeProfile()
    provider.apiKey = "sk-valid-key"
    let store = AIConfigStore(home: home)
    try store.save(AIChatConfig(activeProviderID: provider.id, providers: [provider]))

    let center = TaskCenter()
    let source = AIChatTaskSource()
    center.connect(source)

    var model = Behavior()
    let mapping = TaskMapping(profiles: [
        "chat": TaskProfile(name: "AI 对话", working: "working", thinking: "thinking", success: "idea", failure: "confused")
    ])
    center.onChange = { mapping.present($0, on: &model, at: 20) }

    let failing = AIChatSession(
        store: store,
        taskSource: source,
        transport: MockAITransport(error: AIChatError.httpStatus(401, "Invalid API key"))
    )
    let failTask = try #require(failing.send("第一次提问"))
    await failTask.value
    let failedID = try #require(failing.messages.last?.id)
    #expect(failing.canRetry(messageID: failedID))
    #expect(model.pose == .confused && model.speaking)

    let secondTask = try #require(failing.send("第二次提问"))
    await secondTask.value
    #expect(!failing.canRetry(messageID: failedID))
    let countBefore = failing.messages.count
    failing.retry(messageID: failedID)
    #expect(failing.messages.count == countBefore)

    let slow = AIChatSession(
        store: store,
        taskSource: source,
        transport: MockAITransport(
            chunks: [AIChunk(reasoning: "慢速思考", content: "")],
            delayNanoseconds: 500_000_000
        )
    )
    let cancelTask = try #require(slow.send("测试取消"))
    #expect(model.pose == .thinking)
    slow.stopGenerating()
    await cancelTask.value
    #expect(!slow.isBusy && center.engine.runs.isEmpty && model.taskPose == nil)
}

@MainActor @Test func aiSessionMultiThreadsRegenerateAndPersistence() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("deskmuse-threads-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }

    var provider = AIProviderTemplate.openai.makeProfile()
    provider.apiKey = "sk-thread-test"
    let store = AIConfigStore(home: home)
    try store.save(AIChatConfig(activeProviderID: provider.id, providers: [provider], persistHistory: true))

    let transport = MockAITransport(chunks: [AIChunk(content: "这是回复内容")])
    let session = AIChatSession(store: store, taskSource: AIChatTaskSource(), transport: transport)

    let firstThreadID = session.activeThreadID
    let t1 = try #require(session.send("第一个话题问题"))
    await t1.value
    #expect(session.threads.first(where: { $0.id == firstThreadID })?.title == "第一个话题问题")
    let assistantID = try #require(session.messages.last?.id)
    #expect(session.messages.last?.modelName == provider.model)
    #expect((session.messages.last?.durationSeconds ?? 0) > 0)
    #expect(session.canRegenerate(messageID: assistantID))

    let regen = try #require(session.regenerate(messageID: assistantID))
    await regen.value
    #expect(session.messages.count == 2 && session.messages[1].content == "这是回复内容")

    session.newThread()
    let secondThreadID = session.activeThreadID
    #expect(secondThreadID != firstThreadID && session.messages.isEmpty)
    let t2 = try #require(session.send("第二个话题"))
    await t2.value
    #expect(session.threads.count == 2)

    session.selectThread(firstThreadID)
    #expect(session.messages.first?.content == "第一个话题问题")

    let reloaded = AIChatSession(store: store, taskSource: AIChatTaskSource(), transport: transport)
    #expect(reloaded.threads.count == 2)

    session.deleteThread(firstThreadID)
    #expect(session.threads.count == 1 && session.activeThreadID == secondThreadID)
}
