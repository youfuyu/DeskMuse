import Combine
import DeskMuseTasks
import Foundation

enum AIChatError: LocalizedError, Equatable {
    case missingAPIKey(String)
    case emptyProviderName
    case invalidBaseURL
    case emptyModel
    case httpStatus(Int, String)
    case network(String)
    case emptyResponse
    case invalidResponse(String)
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "尚未配置 \(provider) 的 API Key，请先在「AI 模型设置」中填写。"
        case .emptyProviderName:
            return "请填写服务商名称。"
        case .invalidBaseURL:
            return "接口地址无效，请填写以 https:// 或 http:// 开头的有效地址。"
        case .emptyModel:
            return "请指定要使用的模型名称。"
        case .httpStatus(let code, let detail):
            if code == 401 { return "API Key 无效或已过期（HTTP 401）：\(detail)" }
            if code == 402 { return "服务商账户余额不足（HTTP 402）：\(detail)" }
            if code == 429 { return "请求过于频繁或触发限流（HTTP 429）：\(detail)" }
            return detail.isEmpty ? "接口返回错误（HTTP \(code)）。" : "接口返回错误（HTTP \(code)）：\(detail)"
        case .network(let detail):
            return "网络请求失败：\(detail)"
        case .invalidResponse(let message):
            return message
        case .emptyResponse:
            return "模型未返回有效内容。"
        case .storage(let detail):
            return detail
        }
    }
}

struct AIMessage: Identifiable, Equatable, Sendable {
    enum Role: String, Codable, Sendable {
        case system, user, assistant
    }

    let id: UUID
    let role: Role
    var content: String
    var reasoning: String
    var isStreaming: Bool
    var error: String?
    let timestamp: Date
    var modelName: String?
    var durationSeconds: Double?

    init(
        id: UUID = UUID(),
        role: Role,
        content: String,
        reasoning: String = "",
        isStreaming: Bool = false,
        error: String? = nil,
        timestamp: Date = Date(),
        modelName: String? = nil,
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.isStreaming = isStreaming
        self.error = error
        self.timestamp = timestamp
        self.modelName = modelName
        self.durationSeconds = durationSeconds
    }
}

struct AIConversationThread: Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var updatedAt: Date
    var messages: [AIMessage]

    init(
        id: UUID = UUID(),
        title: String? = nil,
        updatedAt: Date = Date(),
        messages: [AIMessage] = []
    ) {
        self.id = id
        self.messages = messages
        self.updatedAt = updatedAt
        self.title = title ?? Self.derivedTitle(from: messages)
    }

    static func derivedTitle(from messages: [AIMessage]) -> String {
        guard let firstUser = messages.first(where: { $0.role == .user })?.content
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !firstUser.isEmpty else {
            return "新对话"
        }
        let firstLine = firstUser.components(separatedBy: .newlines).first ?? firstUser
        return firstLine.count <= 18 ? firstLine : String(firstLine.prefix(18)) + "…"
    }
}

struct AIChunk: Equatable, Sendable {
    var reasoning: String = ""
    var content: String = ""
    var isEmpty: Bool { reasoning.isEmpty && content.isEmpty }
}

enum AIStreamLine: Equatable, Sendable {
    case chunk(AIChunk)
    case done
    case failure(String)
    case ignore
}

struct ChatReplyOutcome: Equatable, Sendable {
    let snippet: String?
    let emotion: Pose?
}

struct ConversationTurn: Encodable, Equatable, Sendable {
    let role: String
    let content: String
}

enum AIConversationFormatter {
    static func normalize(history: [AIMessage], maxTurns: Int) -> [ConversationTurn] {
        var turns: [ConversationTurn] = []
        for message in history {
            guard message.role == .user || message.role == .assistant else { continue }
            let text = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if turns.last?.role == message.role.rawValue {
                let merged = turns.removeLast().content + "\n\n" + text
                turns.append(ConversationTurn(role: message.role.rawValue, content: merged))
            } else {
                turns.append(ConversationTurn(role: message.role.rawValue, content: text))
            }
        }
        if maxTurns > 0 {
            let limit = maxTurns * 2
            if turns.count > limit {
                turns = Array(turns.suffix(limit))
                while turns.first?.role == "assistant" {
                    turns.removeFirst()
                }
            }
        }
        return turns
    }

    static func bubbleSnippet(from reply: String, limit: Int = 26) -> String? {
        let lines = reply.components(separatedBy: .newlines)
            .map { line in
                line.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "#*>-` "))
            }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        if first.count <= limit { return first }
        return String(first.prefix(limit)) + "…"
    }

    static func extractErrorMessage(from data: Data) -> String {
        struct ErrorPayload: Decodable {
            struct Inner: Decodable { let message: String? }
            let error: Inner?
            let message: String?
        }
        if let decoded = try? JSONDecoder().decode(ErrorPayload.self, from: data) {
            if let msg = decoded.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty {
                return msg
            }
            if let msg = decoded.message?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty {
                return msg
            }
        }
        return String(decoding: data.prefix(240), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

protocol AIProviderAdapter: Sendable {
    func makeRequest(
        provider: AIProviderProfile,
        systemPrompt: String,
        turns: [ConversationTurn],
        stream: Bool,
        maxTokens: Int?
    ) throws -> URLRequest

    func parseStreamLine(_ rawLine: String) -> AIStreamLine
    func parseNonStreamBody(_ data: Data) -> AIChunk?
    func extractErrorMessage(from data: Data) -> String
}

private struct StreamError: Decodable {
    let message: String?
    var description: String { message ?? "服务商返回流式错误。" }
}

struct OpenAICompatibleAdapter: AIProviderAdapter {
    private struct RequestBody: Encodable {
        let model: String
        let messages: [ConversationTurn]
        let stream: Bool
        let max_tokens: Int?
    }

    private struct StreamPayload: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
                let reasoning_content: String?
            }
            struct Message: Decodable {
                let content: String?
                let reasoning_content: String?
            }
            let delta: Delta?
            let message: Message?
        }
        let choices: [Choice]?
        let type: String?
        let error: StreamError?
    }

    func makeRequest(
        provider: AIProviderProfile,
        systemPrompt: String,
        turns: [ConversationTurn],
        stream: Bool,
        maxTokens: Int?
    ) throws -> URLRequest {
        let (url, apiKey, model) = try provider.validatedForRequest()
        var payloadMessages: [ConversationTurn] = []
        let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSystem.isEmpty {
            payloadMessages.append(ConversationTurn(role: "system", content: trimmedSystem))
        }
        payloadMessages.append(contentsOf: turns)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(
            RequestBody(model: model, messages: payloadMessages, stream: stream, max_tokens: maxTokens)
        )
        return request
    }

    func parseStreamLine(_ rawLine: String) -> AIStreamLine {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("data:") else { return .ignore }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard !payload.isEmpty else { return .ignore }
        guard let decoded = try? JSONDecoder().decode(StreamPayload.self, from: Data(payload.utf8)) else {
            return .failure("无法解析流式响应。")
        }
        if decoded.type == "error" || decoded.error != nil {
            return .failure(decoded.error?.description ?? "服务商返回流式错误。")
        }
        guard let chunk = chunk(from: decoded), !chunk.isEmpty else { return .ignore }
        return .chunk(chunk)
    }

    func parseNonStreamBody(_ data: Data) -> AIChunk? {
        guard let decoded = try? JSONDecoder().decode(StreamPayload.self, from: data),
              decoded.error == nil, decoded.type != "error",
              let message = decoded.choices?.first?.message else { return nil }
        return AIChunk(reasoning: message.reasoning_content ?? "", content: message.content ?? "")
    }

    private func chunk(from decoded: StreamPayload) -> AIChunk? {
        guard let first = decoded.choices?.first else { return nil }
        let content = first.delta?.content ?? first.message?.content ?? ""
        let reasoning = first.delta?.reasoning_content ?? first.message?.reasoning_content ?? ""
        return AIChunk(reasoning: reasoning, content: content)
    }

    func extractErrorMessage(from data: Data) -> String {
        AIConversationFormatter.extractErrorMessage(from: data)
    }
}

struct AnthropicAdapter: AIProviderAdapter {
    private struct RequestBody: Encodable {
        let model: String
        let max_tokens: Int
        let system: String?
        let messages: [ConversationTurn]
        let stream: Bool
    }

    private struct StreamEvent: Decodable {
        struct Delta: Decodable {
            let type: String?
            let text: String?
            let thinking: String?
        }
        let type: String?
        let error: StreamError?
        let delta: Delta?
    }

    private struct NonStreamResponse: Decodable {
        struct Block: Decodable {
            let type: String?
            let text: String?
            let thinking: String?
        }
        let type: String?
        let error: StreamError?
        let content: [Block]?
    }

    func makeRequest(
        provider: AIProviderProfile,
        systemPrompt: String,
        turns: [ConversationTurn],
        stream: Bool,
        maxTokens: Int?
    ) throws -> URLRequest {
        let (url, apiKey, model) = try provider.validatedForRequest()
        let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        }
        request.httpBody = try JSONEncoder().encode(
            RequestBody(
                model: model,
                max_tokens: maxTokens ?? 4096,
                system: trimmedSystem.isEmpty ? nil : trimmedSystem,
                messages: turns,
                stream: stream
            )
        )
        return request
    }

    func parseStreamLine(_ rawLine: String) -> AIStreamLine {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("data:") else { return .ignore }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return .ignore }
        guard let event = try? JSONDecoder().decode(StreamEvent.self, from: Data(payload.utf8)) else {
            return .failure("无法解析流式响应。")
        }
        if event.type == "error" || event.error != nil {
            return .failure(event.error?.description ?? "服务商返回流式错误。")
        }
        switch event.type {
        case "message_stop":
            return .done
        case "content_block_delta":
            let content = event.delta?.text ?? ""
            let reasoning = event.delta?.thinking ?? ""
            let chunk = AIChunk(reasoning: reasoning, content: content)
            return chunk.isEmpty ? .ignore : .chunk(chunk)
        default:
            return .ignore
        }
    }

    func parseNonStreamBody(_ data: Data) -> AIChunk? {
        guard let decoded = try? JSONDecoder().decode(NonStreamResponse.self, from: data),
              decoded.type != "error", decoded.error == nil, let blocks = decoded.content else { return nil }
        let reasoning = blocks.compactMap(\.thinking).joined()
        let content = blocks.compactMap(\.text).joined()
        return AIChunk(reasoning: reasoning, content: content)
    }

    func extractErrorMessage(from data: Data) -> String {
        AIConversationFormatter.extractErrorMessage(from: data)
    }
}

enum AIProviderAdapters {
    static func adapter(for apiProtocol: AIProtocol) -> any AIProviderAdapter {
        switch apiProtocol {
        case .openAICompatible: return OpenAICompatibleAdapter()
        case .anthropic: return AnthropicAdapter()
        }
    }
}

protocol AITransport: Sendable {
    func stream(
        request: URLRequest,
        adapter: any AIProviderAdapter,
        onChunk: @escaping @Sendable (AIChunk) async -> Void
    ) async throws
    func testConnection(request: URLRequest, adapter: any AIProviderAdapter) async throws
}

final class URLSessionAITransport: AITransport {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 300
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    func stream(
        request: URLRequest,
        adapter: any AIProviderAdapter,
        onChunk: @escaping @Sendable (AIChunk) async -> Void
    ) async throws {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AIChatError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AIChatError.network("未收到有效的 HTTP 响应。")
        }

        if !(200..<300).contains(http.statusCode) {
            var body = Data()
            for try await byte in bytes {
                if body.count >= 16_384 { break }
                body.append(byte)
            }
            throw AIChatError.httpStatus(http.statusCode, adapter.extractErrorMessage(from: body))
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("application/json") && !contentType.contains("text/event-stream") {
            var body = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                body.append(byte)
            }
            guard let chunk = adapter.parseNonStreamBody(body), !chunk.isEmpty else {
                throw AIChatError.emptyResponse
            }
            await onChunk(chunk)
            return
        }

        do {
            var errorEvent = false
            for try await rawLine in bytes.lines {
                try Task.checkCancellation()
                if rawLine.hasPrefix("event:") {
                    errorEvent = rawLine.dropFirst(6).trimmingCharacters(in: .whitespaces) == "error"
                    continue
                }
                if errorEvent && rawLine.hasPrefix("data:") {
                    let detail = adapter.extractErrorMessage(from: Data(rawLine.dropFirst(5).utf8))
                    throw AIChatError.invalidResponse(detail.isEmpty ? "服务商返回流式错误。" : detail)
                }
                switch adapter.parseStreamLine(rawLine) {
                case .chunk(let chunk):
                    await onChunk(chunk)
                case .done:
                    return
                case .failure(let detail):
                    throw AIChatError.invalidResponse(detail)
                case .ignore:
                    continue
                }
            }
            try Task.checkCancellation()
            throw AIChatError.invalidResponse("回复在结束标记前中断，请重试。")
        } catch let error as AIChatError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AIChatError.network(error.localizedDescription)
        }
    }

    func testConnection(request: URLRequest, adapter: any AIProviderAdapter) async throws {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AIChatError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AIChatError.network("未收到有效的 HTTP 响应。")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AIChatError.httpStatus(http.statusCode, adapter.extractErrorMessage(from: data))
        }
        guard http.mimeType != "text/html", let chunk = adapter.parseNonStreamBody(data),
              !chunk.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
              !chunk.reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIChatError.invalidResponse("未收到当前协议的有效模型回复，请检查接口地址和服务商配置。")
        }
    }
}

@MainActor
final class AIChatTaskSource: TaskSource {
    let sourceID = "ai-chat"
    private var emit: TaskEmitter?
    private var activeRun: String?
    private var activePhase: TaskRun.Phase?
    var onStop: (() -> Void)?

    func start(emit: @escaping TaskEmitter) {
        self.emit = emit
    }

    func stop() {
        onStop?()
        activeRun = nil
        activePhase = nil
        emit = nil
    }

    func begin(run: String) {
        cancelActive()
        activeRun = run
        activePhase = .thinking
        emit?(TaskEvent(task: "chat", run: run, action: .start, initialPhase: .thinking))
    }

    func markWorking(run: String) {
        guard activeRun == run, activePhase != .working else { return }
        activePhase = .working
        emit?(TaskEvent(task: "chat", run: run, action: .progress))
    }

    func finish(run: String, success: Bool) {
        guard activeRun == run else { return }
        activeRun = nil
        activePhase = nil
        emit?(TaskEvent(task: "chat", run: run, action: success ? .success : .failure))
    }

    func cancel(run: String) {
        guard activeRun == run else { return }
        activeRun = nil
        activePhase = nil
        emit?(TaskEvent(task: "chat", run: run, action: .cancel))
    }

    func cancelActive() {
        guard let run = activeRun else { return }
        cancel(run: run)
    }
}

@MainActor
final class AIChatSession: ObservableObject {
    enum ConnectionState: Equatable {
        case idle
        case testing
        case success(String)
        case failure(String)
    }

    @Published private(set) var config: AIChatConfig
    @Published var threads: [AIConversationThread] = []
    @Published var activeThreadID: UUID
    @Published var messages: [AIMessage] = []
    @Published var draft: String = ""
    @Published private(set) var isBusy = false
    @Published var statusError: String?
    @Published private(set) var configLoadError: String?
    @Published var connectionState: ConnectionState = .idle
    @Published var expandedReasoningIDs: Set<UUID> = []
    @Published var copiedMessageID: UUID?
    @Published var copiedCodeBlockKey: String?
    @Published var isNearBottom = true
    @Published var focusTrigger: Int = 0
    @Published var composerHeight: CGFloat = 36

    let store: AIConfigStore
    private let transport: any AITransport
    private let taskSource: AIChatTaskSource
    private var currentTask: Task<Void, Never>?
    private var currentRunID: String?
    private var currentAssistantID: UUID?
    private var replacingAssistantID: UUID?
    private var bufferedReasoning = ""
    private var bufferedContent = ""
    private var flushScheduled = false
    private var lastFlushTime: TimeInterval = 0
    private var lastConfigModified: Date?
    var lastAutoScrollTime: TimeInterval = 0

    var activeCharacterID: String?
    var availablePoses: Set<Pose> = Set(Pose.standard)
    var onReplyFinished: ((ChatReplyOutcome) -> Void)?
    var onConfigChanged: ((AIChatConfig) -> Void)?

    init(
        store: AIConfigStore,
        taskSource: AIChatTaskSource,
        transport: any AITransport = URLSessionAITransport()
    ) {
        self.store = store
        self.taskSource = taskSource
        self.transport = transport
        let loaded: AIChatConfig
        do {
            loaded = try store.load()
        } catch {
            loaded = AIChatConfig()
            self.configLoadError = error.localizedDescription
        }
        self.config = loaded
        self.lastConfigModified = store.configModificationDate()
        let restored = loaded.persistHistory ? store.loadThreads() : []
        if let first = restored.first {
            self.threads = restored
            self.activeThreadID = first.id
            self.messages = first.messages
        } else {
            let initial = AIConversationThread()
            self.threads = [initial]
            self.activeThreadID = initial.id
            self.messages = []
        }
        self.taskSource.onStop = { [weak self] in
            if self?.isBusy == true { self?.stopGenerating() }
        }
    }

    var configPath: String { store.url.path }
    var activeProvider: AIProviderProfile { config.activeProvider }

    var contextSummary: String? {
        let userTurns = messages.filter { $0.role == .user }.count
        guard config.maxContextTurns > 0, userTurns > config.maxContextTurns else { return nil }
        return "上下文自动保留最近 \(config.maxContextTurns) 轮（当前共 \(userTurns) 轮）"
    }

    func reloadConfig() {
        let loaded: AIChatConfig
        do {
            loaded = try store.load()
            configLoadError = nil
        } catch {
            configLoadError = error.localizedDescription
            return
        }
        lastConfigModified = store.configModificationDate()
        if loaded != config {
            config = loaded
            onConfigChanged?(loaded)
        }
    }

    func reloadConfigIfChanged() {
        let modified = store.configModificationDate()
        guard modified != lastConfigModified else { return }
        reloadConfig()
    }

    func saveConfig(_ newConfig: AIChatConfig) throws {
        try newConfig.validateForSave()
        let sanitized = newConfig.sanitized()
        let wasPersisting = config.persistHistory
        try store.save(sanitized)
        configLoadError = nil
        lastConfigModified = store.configModificationDate()
        config = sanitized
        statusError = nil
        if sanitized.persistHistory {
            persistHistoryIfEnabled()
        } else if wasPersisting {
            store.clearHistory()
        }
        onConfigChanged?(sanitized)
    }

    func selectProvider(_ providerID: String) {
        guard config.providers.contains(where: { $0.id == providerID }) else { return }
        var updated = config
        updated.activeProviderID = providerID
        try? saveConfig(updated)
    }

    func selectModel(_ model: String) {
        var updated = config
        var provider = updated.activeProvider
        provider.model = model
        updated.activeProvider = provider
        try? saveConfig(updated)
    }

    func requestComposerFocus() {
        focusTrigger &+= 1
    }

    private func syncActiveThreadFromMessages() {
        let now = Date()
        if let index = threads.firstIndex(where: { $0.id == activeThreadID }) {
            threads[index].messages = messages
            threads[index].updatedAt = now
            threads[index].title = AIConversationThread.derivedTitle(from: messages)
        } else {
            let created = AIConversationThread(id: activeThreadID, updatedAt: now, messages: messages)
            threads.insert(created, at: 0)
        }
    }

    func newThread() {
        stopGenerating()
        syncActiveThreadFromMessages()
        if messages.isEmpty {
            requestComposerFocus()
            return
        }
        let fresh = AIConversationThread()
        threads.insert(fresh, at: 0)
        activeThreadID = fresh.id
        messages = []
        expandedReasoningIDs.removeAll()
        copiedMessageID = nil
        copiedCodeBlockKey = nil
        statusError = nil
        isNearBottom = true
        requestComposerFocus()
    }

    func selectThread(_ id: UUID) {
        guard id != activeThreadID, let target = threads.first(where: { $0.id == id }) else { return }
        stopGenerating()
        syncActiveThreadFromMessages()
        activeThreadID = target.id
        messages = target.messages
        expandedReasoningIDs.removeAll()
        copiedMessageID = nil
        copiedCodeBlockKey = nil
        statusError = nil
        isNearBottom = true
        requestComposerFocus()
    }

    func deleteThread(_ id: UUID) {
        if id == activeThreadID {
            stopGenerating()
        }
        threads.removeAll { $0.id == id }
        if threads.isEmpty {
            let fresh = AIConversationThread()
            threads = [fresh]
            activeThreadID = fresh.id
            messages = []
        } else if id == activeThreadID {
            activeThreadID = threads[0].id
            messages = threads[0].messages
        }
        statusError = nil
        isNearBottom = true
        persistHistoryIfEnabled()
    }

    func clearHistory() {
        stopGenerating()
        messages.removeAll()
        let fresh = AIConversationThread()
        threads = [fresh]
        activeThreadID = fresh.id
        expandedReasoningIDs.removeAll()
        copiedMessageID = nil
        copiedCodeBlockKey = nil
        statusError = nil
        isNearBottom = true
        store.clearHistory()
    }

    func stopGenerating() {
        flushBufferedChunks()
        currentTask?.cancel()
        currentTask = nil
        currentAssistantID = nil
        if let run = currentRunID {
            taskSource.cancel(run: run)
            currentRunID = nil
        }
        isBusy = false
        if let index = messages.indices.last, messages[index].isStreaming {
            messages[index].isStreaming = false
            if replacingAssistantID != nil || (messages[index].content.isEmpty && messages[index].reasoning.isEmpty) {
                messages.remove(at: index)
            }
        }
        replacingAssistantID = nil
        persistHistoryIfEnabled()
    }

    private func persistHistoryIfEnabled() {
        syncActiveThreadFromMessages()
        guard config.persistHistory else { return }
        let snapshot = threads.map { thread in
            AIConversationThread(
                id: thread.id,
                title: thread.title,
                updatedAt: thread.updatedAt,
                messages: thread.messages.filter { !$0.isStreaming }
            )
        }
        try? store.saveThreads(snapshot)
    }

    nonisolated static func buildRequest(
        config: AIChatConfig,
        history: [AIMessage],
        stream: Bool,
        maxTokens: Int? = nil,
        characterID: String? = nil
    ) throws -> (request: URLRequest, adapter: any AIProviderAdapter) {
        let provider = config.activeProvider
        let adapter = AIProviderAdapters.adapter(for: provider.apiProtocol)
        let turns = AIConversationFormatter.normalize(history: history, maxTurns: config.maxContextTurns)
        let prompt = config.effectiveSystemPrompt(for: characterID)
        let request = try adapter.makeRequest(
            provider: provider,
            systemPrompt: prompt,
            turns: turns,
            stream: stream,
            maxTokens: maxTokens
        )
        return (request, adapter)
    }

    @discardableResult
    func send(_ explicitText: String? = nil) -> Task<Void, Never>? {
        let text = (explicitText ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusy else { return nil }
        let task = startRequest(userMessage: AIMessage(role: .user, content: text))
        if task != nil && explicitText == nil { draft = "" }
        return task
    }

    private func startRequest(userMessage: AIMessage, replacing previousID: UUID? = nil) -> Task<Void, Never>? {
        // Keep the original pair visible and durable until its replacement succeeds.
        let built: (request: URLRequest, adapter: any AIProviderAdapter)
        let historyForRequest = messages.dropLast(previousID == nil ? 0 : 2)
            .filter { $0.error == nil && !$0.isStreaming } + [userMessage]
        do {
            built = try Self.buildRequest(
                config: config,
                history: historyForRequest,
                stream: true,
                characterID: activeCharacterID
            )
        } catch {
            statusError = error.localizedDescription
            return nil
        }

        statusError = nil
        isNearBottom = true
        let usedModel = config.activeProvider.trimmedModel
        let startedAt = ProcessInfo.processInfo.systemUptime
        replacingAssistantID = previousID
        if previousID == nil { messages.append(userMessage) }
        let assistantID = UUID()
        messages.append(AIMessage(id: assistantID, role: .assistant, content: "", isStreaming: true, modelName: usedModel))

        let runID = UUID().uuidString
        currentRunID = runID
        currentAssistantID = assistantID
        bufferedReasoning = ""
        bufferedContent = ""
        flushScheduled = false
        lastFlushTime = 0
        isBusy = true
        taskSource.begin(run: runID)

        let transport = self.transport
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await transport.stream(request: built.request, adapter: built.adapter) { [weak self] chunk in
                    await self?.applyChunk(chunk, assistantID: assistantID, runID: runID)
                }
                guard self.currentRunID == runID else { return }
                self.flushBufferedChunks()
                guard let index = self.messages.firstIndex(where: { $0.id == assistantID }) else {
                    throw CancellationError()
                }
                let content = self.messages[index].content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { throw AIChatError.emptyResponse }
                self.messages[index].isStreaming = false
                self.messages[index].durationSeconds = max(0.05, ProcessInfo.processInfo.systemUptime - startedAt)
                if let previousID { self.messages.removeAll { $0.id == previousID } }
                self.endRequest()
                let snippet = self.config.showReplyBubble ? AIConversationFormatter.bubbleSnippet(from: content) : nil
                let emotion = self.config.enableEmotionExpression
                    ? AIEmotionAnalyzer.preferredPose(for: content, available: self.availablePoses)
                    : nil
                self.onReplyFinished?(ChatReplyOutcome(snippet: snippet, emotion: emotion))
                self.taskSource.finish(run: runID, success: true)
            } catch is CancellationError {
                guard self.currentRunID == runID else { return }
                self.stopGenerating()
            } catch {
                guard self.currentRunID == runID else { return }
                self.flushBufferedChunks()
                self.statusError = error.localizedDescription
                if previousID != nil {
                    self.messages.removeAll { $0.id == assistantID }
                } else if let index = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[index].isStreaming = false
                    self.messages[index].error = error.localizedDescription
                }
                self.endRequest()
                self.taskSource.finish(run: runID, success: false)
            }
        }
        currentTask = task
        return task
    }

    private func endRequest() {
        currentTask = nil
        currentRunID = nil
        currentAssistantID = nil
        replacingAssistantID = nil
        isBusy = false
        persistHistoryIfEnabled()
    }

    private func applyChunk(_ chunk: AIChunk, assistantID: UUID, runID: String) {
        guard currentRunID == runID, currentAssistantID == assistantID else { return }
        if !chunk.reasoning.isEmpty {
            bufferedReasoning += chunk.reasoning
        }
        if !chunk.content.isEmpty {
            bufferedContent += chunk.content
            taskSource.markWorking(run: runID)
        }
        let now = ProcessInfo.processInfo.systemUptime
        if lastFlushTime == 0 || now - lastFlushTime >= 0.05 {
            flushBufferedChunks()
        } else if !flushScheduled {
            flushScheduled = true
            let delay = max(0.01, 0.05 - (now - lastFlushTime))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                self.flushScheduled = false
                self.flushBufferedChunks()
            }
        }
    }

    private func flushBufferedChunks() {
        guard !bufferedReasoning.isEmpty || !bufferedContent.isEmpty else { return }
        defer {
            bufferedReasoning = ""
            bufferedContent = ""
            lastFlushTime = ProcessInfo.processInfo.systemUptime
        }
        guard let assistantID = currentAssistantID,
              let index = messages.firstIndex(where: { $0.id == assistantID }) else { return }
        if !bufferedReasoning.isEmpty {
            messages[index].reasoning += bufferedReasoning
        }
        if !bufferedContent.isEmpty {
            messages[index].content += bufferedContent
        }
    }

    func canRetry(messageID: UUID) -> Bool {
        guard !isBusy, let last = messages.last else { return false }
        return last.id == messageID && last.role == .assistant && last.error != nil
    }

    func canRegenerate(messageID: UUID) -> Bool {
        guard !isBusy, messages.count >= 2, let last = messages.last else { return false }
        return last.id == messageID && last.role == .assistant && !last.isStreaming && last.error == nil
    }

    @discardableResult
    func retry(messageID: UUID? = nil) -> Task<Void, Never>? {
        guard let id = messageID ?? messages.last?.id, canRetry(messageID: id) else { return nil }
        return replaceAnswer(id)
    }

    @discardableResult
    func regenerate(messageID: UUID) -> Task<Void, Never>? {
        guard canRegenerate(messageID: messageID) else { return nil }
        return replaceAnswer(messageID)
    }

    private func replaceAnswer(_ id: UUID) -> Task<Void, Never>? {
        guard let user = messages.dropLast().last, user.role == .user else { return nil }
        return startRequest(userMessage: user, replacing: id)
    }

    func testConnection(for candidate: AIProviderProfile) async {
        connectionState = .testing
        do {
            try candidate.validateForSave()
            let sanitized = candidate.sanitized()
            let adapter = AIProviderAdapters.adapter(for: sanitized.apiProtocol)
            let probe = [ConversationTurn(role: "user", content: "ping")]
            let request = try adapter.makeRequest(
                provider: sanitized,
                systemPrompt: "",
                turns: probe,
                stream: false,
                maxTokens: 16
            )
            try await transport.testConnection(request: request, adapter: adapter)
            connectionState = .success("连接成功（\(sanitized.name) · \(sanitized.model)）")
        } catch {
            connectionState = .failure(error.localizedDescription)
        }
    }
}
