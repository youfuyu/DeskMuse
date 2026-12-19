import Combine
import DeskMuseTasks
import Foundation

enum DeepSeekError: LocalizedError, Equatable {
    case missingAPIKey
    case invalidBaseURL
    case emptyModel
    case httpStatus(Int, String)
    case network(String)
    case emptyResponse
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "尚未配置 DeepSeek API Key，请先在「DeepSeek 设置」中填写。"
        case .invalidBaseURL:
            return "接口地址无效，请填写以 https:// 开头的有效地址。"
        case .emptyModel:
            return "请指定要使用的模型名称（如 deepseek-chat）。"
        case .httpStatus(let code, let detail):
            if code == 401 { return "API Key 无效或已过期（HTTP 401）：\(detail)" }
            if code == 402 { return "DeepSeek 账户余额不足（HTTP 402）：\(detail)" }
            if code == 429 { return "请求过于频繁或触发限流（HTTP 429）：\(detail)" }
            return detail.isEmpty ? "接口返回错误（HTTP \(code)）。" : "接口返回错误（HTTP \(code)）：\(detail)"
        case .network(let detail):
            return "网络请求失败：\(detail)"
        case .emptyResponse:
            return "模型未返回有效内容。"
        case .storage(let detail):
            return detail
        }
    }
}

struct DeepSeekMessage: Identifiable, Equatable, Sendable {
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

    init(
        id: UUID = UUID(),
        role: Role,
        content: String,
        reasoning: String = "",
        isStreaming: Bool = false,
        error: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.isStreaming = isStreaming
        self.error = error
        self.timestamp = timestamp
    }
}

struct DeepSeekChunk: Equatable, Sendable {
    var reasoning: String = ""
    var content: String = ""
    var isEmpty: Bool { reasoning.isEmpty && content.isEmpty }
}

struct ChatReplyOutcome: Equatable, Sendable {
    let snippet: String?
    let emotion: Pose?
}

enum DeepSeekStreamParser {
    enum Line: Equatable {
        case chunk(DeepSeekChunk)
        case done
        case ignore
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
    }

    private struct ErrorPayload: Decodable {
        struct Inner: Decodable {
            let message: String?
        }
        let error: Inner?
        let message: String?
    }

    static func parseLine(_ rawLine: String) -> Line {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("data:") else { return .ignore }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard !payload.isEmpty, let chunk = parseJSON(Data(payload.utf8)) else { return .ignore }
        return chunk.isEmpty ? .ignore : .chunk(chunk)
    }

    static func parseJSON(_ data: Data) -> DeepSeekChunk? {
        guard let decoded = try? JSONDecoder().decode(StreamPayload.self, from: data),
              let first = decoded.choices?.first else { return nil }
        let content = first.delta?.content ?? first.message?.content ?? ""
        let reasoning = first.delta?.reasoning_content ?? first.message?.reasoning_content ?? ""
        return DeepSeekChunk(reasoning: reasoning, content: content)
    }

    static func extractErrorMessage(from data: Data) -> String {
        if let decoded = try? JSONDecoder().decode(ErrorPayload.self, from: data) {
            if let message = decoded.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
                return message
            }
            if let message = decoded.message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
                return message
            }
        }
        let text = String(decoding: data.prefix(240), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text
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
}

protocol DeepSeekTransport: Sendable {
    func stream(request: URLRequest, onChunk: @escaping @Sendable (DeepSeekChunk) async -> Void) async throws
    func testConnection(request: URLRequest) async throws
}

final class URLSessionDeepSeekTransport: DeepSeekTransport {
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

    func stream(request: URLRequest, onChunk: @escaping @Sendable (DeepSeekChunk) async -> Void) async throws {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw DeepSeekError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw DeepSeekError.network("未收到有效的 HTTP 响应。")
        }

        if !(200..<300).contains(http.statusCode) {
            var body = Data()
            for try await byte in bytes {
                if body.count >= 16_384 { break }
                body.append(byte)
            }
            throw DeepSeekError.httpStatus(http.statusCode, DeepSeekStreamParser.extractErrorMessage(from: body))
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("application/json") && !contentType.contains("text/event-stream") {
            var body = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                body.append(byte)
            }
            guard let chunk = DeepSeekStreamParser.parseJSON(body), !chunk.isEmpty else {
                throw DeepSeekError.emptyResponse
            }
            await onChunk(chunk)
            return
        }

        do {
            for try await rawLine in bytes.lines {
                try Task.checkCancellation()
                switch DeepSeekStreamParser.parseLine(rawLine) {
                case .chunk(let chunk):
                    await onChunk(chunk)
                case .done:
                    return
                case .ignore:
                    continue
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw DeepSeekError.network(error.localizedDescription)
        }
    }

    func testConnection(request: URLRequest) async throws {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw DeepSeekError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw DeepSeekError.network("未收到有效的 HTTP 响应。")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DeepSeekError.httpStatus(http.statusCode, DeepSeekStreamParser.extractErrorMessage(from: data))
        }
    }
}

@MainActor
final class DeepSeekTaskSource: TaskSource {
    let sourceID = "deepseek"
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
final class DeepSeekSession: ObservableObject {
    enum ConnectionState: Equatable {
        case idle
        case testing
        case success(String)
        case failure(String)
    }

    @Published private(set) var config: DeepSeekConfig
    @Published var messages: [DeepSeekMessage] = []
    @Published var draft: String = ""
    @Published private(set) var isBusy = false
    @Published var statusError: String?
    @Published var connectionState: ConnectionState = .idle
    @Published var expandedReasoningIDs: Set<UUID> = []
    @Published var copiedMessageID: UUID?
    @Published var copiedCodeBlockKey: String?
    @Published var isNearBottom = true

    let store: DeepSeekStore
    private let transport: any DeepSeekTransport
    private let taskSource: DeepSeekTaskSource
    private var currentTask: Task<Void, Never>?
    private var currentRunID: String?
    private var lastConfigModified: Date?
    var lastAutoScrollTime: TimeInterval = 0

    var activeCharacterID: String?
    var availablePoses: Set<Pose> = Set(Pose.standard)
    var onReplyFinished: ((ChatReplyOutcome) -> Void)?
    var onConfigChanged: ((DeepSeekConfig) -> Void)?

    init(
        store: DeepSeekStore,
        taskSource: DeepSeekTaskSource,
        transport: any DeepSeekTransport = URLSessionDeepSeekTransport()
    ) {
        self.store = store
        self.taskSource = taskSource
        self.transport = transport
        let loaded = store.load()
        self.config = loaded
        self.lastConfigModified = store.configModificationDate()
        if loaded.persistHistory {
            self.messages = store.loadHistory()
        }
        self.taskSource.onStop = { [weak self] in
            self?.currentTask?.cancel()
            self?.currentTask = nil
            self?.currentRunID = nil
            self?.isBusy = false
        }
    }

    var configPath: String { store.url.path }

    var contextSummary: String? {
        let userTurns = messages.filter { $0.role == .user }.count
        guard config.maxContextTurns > 0, userTurns > config.maxContextTurns else { return nil }
        return "上下文自动保留最近 \(config.maxContextTurns) 轮（当前共 \(userTurns) 轮）"
    }

    func reloadConfig() {
        let loaded = store.load()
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

    func saveConfig(_ newConfig: DeepSeekConfig) throws {
        try newConfig.validateForSave()
        let sanitized = newConfig.sanitized()
        let wasPersisting = config.persistHistory
        try store.save(sanitized)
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

    func selectModel(_ model: String) {
        var updated = config
        updated.model = model
        try? saveConfig(updated)
    }

    func clearHistory() {
        stopGenerating()
        messages.removeAll()
        expandedReasoningIDs.removeAll()
        copiedMessageID = nil
        copiedCodeBlockKey = nil
        statusError = nil
        isNearBottom = true
        store.clearHistory()
    }

    func stopGenerating() {
        currentTask?.cancel()
        currentTask = nil
        if let run = currentRunID {
            taskSource.cancel(run: run)
            currentRunID = nil
        }
        isBusy = false
        if let index = messages.indices.last, messages[index].isStreaming {
            messages[index].isStreaming = false
            if messages[index].content.isEmpty && messages[index].reasoning.isEmpty {
                messages.remove(at: index)
            }
        }
        persistHistoryIfEnabled()
    }

    private func persistHistoryIfEnabled() {
        guard config.persistHistory else { return }
        let completed = messages.filter { !$0.isStreaming }
        try? store.saveHistory(completed)
    }

    nonisolated static func buildRequest(
        config: DeepSeekConfig,
        history: [DeepSeekMessage],
        stream: Bool,
        maxTokens: Int? = nil,
        characterID: String? = nil
    ) throws -> URLRequest {
        let (url, apiKey, model) = try config.validated()

        struct PayloadMessage: Encodable {
            let role: String
            let content: String
        }
        struct RequestBody: Encodable {
            let model: String
            let messages: [PayloadMessage]
            let stream: Bool
            let max_tokens: Int?
        }

        var normalizedConversation: [PayloadMessage] = []
        for message in history {
            guard message.role == .user || message.role == .assistant else { continue }
            let text = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if normalizedConversation.last?.role == message.role.rawValue {
                let merged = normalizedConversation.removeLast().content + "\n\n" + text
                normalizedConversation.append(PayloadMessage(role: message.role.rawValue, content: merged))
            } else {
                normalizedConversation.append(PayloadMessage(role: message.role.rawValue, content: text))
            }
        }

        if config.maxContextTurns > 0 {
            let limit = config.maxContextTurns * 2
            if normalizedConversation.count > limit {
                normalizedConversation = Array(normalizedConversation.suffix(limit))
                while normalizedConversation.first?.role == "assistant" {
                    normalizedConversation.removeFirst()
                }
            }
        }

        var payloadMessages: [PayloadMessage] = []
        let prompt = config.effectiveSystemPrompt(for: characterID)
        if !prompt.isEmpty {
            payloadMessages.append(PayloadMessage(role: "system", content: prompt))
        }
        payloadMessages.append(contentsOf: normalizedConversation)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            RequestBody(model: model, messages: payloadMessages, stream: stream, max_tokens: maxTokens)
        )
        return request
    }

    @discardableResult
    func send(_ explicitText: String? = nil) -> Task<Void, Never>? {
        let raw = explicitText ?? draft
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusy else { return nil }

        let request: URLRequest
        let userMessage = DeepSeekMessage(role: .user, content: text)
        let historyForRequest = messages.filter { $0.error == nil && !$0.isStreaming } + [userMessage]
        do {
            request = try Self.buildRequest(
                config: config,
                history: historyForRequest,
                stream: true,
                characterID: activeCharacterID
            )
        } catch {
            statusError = error.localizedDescription
            return nil
        }

        if explicitText == nil { draft = "" }
        statusError = nil
        isNearBottom = true
        messages.append(userMessage)
        let assistantID = UUID()
        messages.append(DeepSeekMessage(id: assistantID, role: .assistant, content: "", isStreaming: true))

        let runID = UUID().uuidString
        currentRunID = runID
        isBusy = true
        taskSource.begin(run: runID)

        let transport = self.transport
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await transport.stream(request: request) { [weak self] chunk in
                    await self?.applyChunk(chunk, assistantID: assistantID, runID: runID)
                }
                guard self.currentRunID == runID else { return }
                self.currentTask = nil
                self.currentRunID = nil
                self.isBusy = false
                if let index = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[index].isStreaming = false
                    let finalContent = self.messages[index].content.trimmingCharacters(in: .whitespacesAndNewlines)
                    if finalContent.isEmpty {
                        self.messages[index].error = DeepSeekError.emptyResponse.localizedDescription
                        self.statusError = DeepSeekError.emptyResponse.localizedDescription
                        self.persistHistoryIfEnabled()
                        self.taskSource.finish(run: runID, success: false)
                    } else {
                        self.persistHistoryIfEnabled()
                        let snippet = self.config.showReplyBubble ? DeepSeekStreamParser.bubbleSnippet(from: finalContent) : nil
                        let emotion = self.config.enableEmotionExpression
                            ? DeepSeekEmotionAnalyzer.preferredPose(for: finalContent, available: self.availablePoses)
                            : nil
                        self.onReplyFinished?(ChatReplyOutcome(snippet: snippet, emotion: emotion))
                        self.taskSource.finish(run: runID, success: true)
                    }
                } else {
                    self.persistHistoryIfEnabled()
                    self.taskSource.finish(run: runID, success: true)
                }
            } catch is CancellationError {
                guard self.currentRunID == runID else { return }
                self.currentTask = nil
                self.currentRunID = nil
                self.isBusy = false
                self.persistHistoryIfEnabled()
                self.taskSource.cancel(run: runID)
            } catch {
                guard self.currentRunID == runID else { return }
                self.currentTask = nil
                self.currentRunID = nil
                self.isBusy = false
                let description = error.localizedDescription
                self.statusError = description
                if let index = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[index].isStreaming = false
                    self.messages[index].error = description
                }
                self.persistHistoryIfEnabled()
                self.taskSource.finish(run: runID, success: false)
            }
        }
        currentTask = task
        return task
    }

    private func applyChunk(_ chunk: DeepSeekChunk, assistantID: UUID, runID: String) {
        guard currentRunID == runID,
              let index = messages.firstIndex(where: { $0.id == assistantID }) else { return }
        if !chunk.reasoning.isEmpty {
            messages[index].reasoning += chunk.reasoning
        }
        if !chunk.content.isEmpty {
            messages[index].content += chunk.content
            taskSource.markWorking(run: runID)
        }
    }

    func canRetry(messageID: UUID) -> Bool {
        guard !isBusy, let last = messages.last else { return false }
        return last.id == messageID && last.role == .assistant && last.error != nil
    }

    func retry(messageID: UUID? = nil) {
        guard !isBusy else { return }
        if let messageID, !canRetry(messageID: messageID) { return }
        if let last = messages.last, last.role == .assistant, last.error != nil {
            messages.removeLast()
        }
        guard let lastUser = messages.last, lastUser.role == .user else { return }
        let prompt = lastUser.content
        messages.removeLast()
        send(prompt)
    }

    func testConnection(with candidate: DeepSeekConfig) async {
        connectionState = .testing
        do {
            try candidate.validateForSave()
            let probe = DeepSeekMessage(role: .user, content: "ping")
            var probeConfig = candidate.sanitized()
            probeConfig.systemPrompt = ""
            probeConfig.characterPrompts = [:]
            let request = try Self.buildRequest(config: probeConfig, history: [probe], stream: false, maxTokens: 16)
            try await transport.testConnection(request: request)
            connectionState = .success("连接成功（\(probeConfig.model)）")
        } catch {
            connectionState = .failure(error.localizedDescription)
        }
    }
}
