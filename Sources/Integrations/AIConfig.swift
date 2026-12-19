import Darwin
import Foundation

enum AIProtocol: String, Codable, CaseIterable, Sendable {
    case openAICompatible = "openai-compatible"
    case anthropic = "anthropic"

    var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI 兼容"
        case .anthropic: return "Anthropic Messages"
        }
    }
}

struct AIProviderProfile: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var apiProtocol: AIProtocol
    var baseURL: String
    var apiKey: String
    var requiresAPIKey: Bool
    var model: String
    var presetModels: [String]

    init(
        id: String,
        name: String,
        apiProtocol: AIProtocol = .openAICompatible,
        baseURL: String,
        apiKey: String = "",
        requiresAPIKey: Bool = true,
        model: String,
        presetModels: [String] = []
    ) {
        self.id = id
        self.name = name
        self.apiProtocol = apiProtocol
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.requiresAPIKey = requiresAPIKey
        self.model = model
        self.presetModels = presetModels
    }

    enum CodingKeys: String, CodingKey {
        case id, name, apiProtocol, baseURL, apiKey, requiresAPIKey, model, presetModels
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "自定义模型"
        apiProtocol = try c.decodeIfPresent(AIProtocol.self, forKey: .apiProtocol) ?? .openAICompatible
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        requiresAPIKey = try c.decodeIfPresent(Bool.self, forKey: .requiresAPIKey) ?? true
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        presetModels = try c.decodeIfPresent([String].self, forKey: .presetModels) ?? []
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasAPIKey: Bool { !trimmedKey.isEmpty }
    var isReady: Bool { !requiresAPIKey || hasAPIKey }

    var maskedKey: String {
        let key = trimmedKey
        if key.isEmpty { return requiresAPIKey ? "未配置" : "无需密钥" }
        if key.count <= 10 { return String(repeating: "•", count: key.count) }
        return "\(key.prefix(6))...\(key.suffix(4))"
    }

    var normalizedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func endpointURL() -> URL? {
        let base = normalizedBaseURL
        guard !base.isEmpty,
              let parsed = URL(string: base),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = parsed.host, !host.isEmpty else {
            return nil
        }
        let lowerPath = parsed.path.lowercased()
        switch apiProtocol {
        case .openAICompatible:
            if lowerPath.hasSuffix("/chat/completions") { return parsed }
            return parsed.appendingPathComponent("chat").appendingPathComponent("completions")
        case .anthropic:
            if lowerPath.hasSuffix("/messages") { return parsed }
            if lowerPath.hasSuffix("/v1") { return parsed.appendingPathComponent("messages") }
            return parsed.appendingPathComponent("v1").appendingPathComponent("messages")
        }
    }

    func validateForSave() throws {
        guard !trimmedName.isEmpty else { throw AIChatError.emptyProviderName }
        guard endpointURL() != nil else { throw AIChatError.invalidBaseURL }
        guard !trimmedModel.isEmpty else { throw AIChatError.emptyModel }
    }

    func validatedForRequest() throws -> (url: URL, apiKey: String, model: String) {
        if requiresAPIKey && !hasAPIKey { throw AIChatError.missingAPIKey(trimmedName.isEmpty ? "当前服务商" : trimmedName) }
        guard let url = endpointURL() else { throw AIChatError.invalidBaseURL }
        let chosen = trimmedModel
        guard !chosen.isEmpty else { throw AIChatError.emptyModel }
        return (url, trimmedKey, chosen)
    }

    func sanitized() -> AIProviderProfile {
        let cleanedPresets = presetModels
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return AIProviderProfile(
            id: id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? UUID().uuidString.lowercased() : id,
            name: trimmedName.isEmpty ? "自定义服务商" : trimmedName,
            apiProtocol: apiProtocol,
            baseURL: normalizedBaseURL,
            apiKey: trimmedKey,
            requiresAPIKey: requiresAPIKey,
            model: trimmedModel,
            presetModels: cleanedPresets
        )
    }
}

enum AIProviderTemplate: String, CaseIterable, Identifiable {
    case deepseek
    case openai
    case anthropic
    case gemini
    case ollama
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .openai: return "OpenAI"
        case .anthropic: return "Claude (Anthropic)"
        case .gemini: return "Gemini (OpenAI 兼容)"
        case .ollama: return "Ollama (本地模型)"
        case .custom: return "自定义 OpenAI 兼容服务"
        }
    }

    func makeProfile(existingIDs: Set<String> = []) -> AIProviderProfile {
        func uniqueID(_ base: String) -> String {
            if !existingIDs.contains(base) { return base }
            var index = 2
            while existingIDs.contains("\(base)-\(index)") { index += 1 }
            return "\(base)-\(index)"
        }
        switch self {
        case .deepseek:
            return AIProviderProfile(
                id: uniqueID("deepseek"),
                name: "DeepSeek",
                apiProtocol: .openAICompatible,
                baseURL: "https://api.deepseek.com",
                model: "deepseek-chat",
                presetModels: ["deepseek-chat", "deepseek-reasoner"]
            )
        case .openai:
            return AIProviderProfile(
                id: uniqueID("openai"),
                name: "OpenAI",
                apiProtocol: .openAICompatible,
                baseURL: "https://api.openai.com/v1",
                model: "gpt-4o-mini",
                presetModels: ["gpt-4o-mini", "gpt-4o", "o3-mini"]
            )
        case .anthropic:
            return AIProviderProfile(
                id: uniqueID("anthropic"),
                name: "Claude",
                apiProtocol: .anthropic,
                baseURL: "https://api.anthropic.com/v1",
                model: "claude-sonnet-4-20250514",
                presetModels: ["claude-sonnet-4-20250514", "claude-3-5-haiku-latest"]
            )
        case .gemini:
            return AIProviderProfile(
                id: uniqueID("gemini"),
                name: "Gemini",
                apiProtocol: .openAICompatible,
                baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
                model: "gemini-2.5-flash",
                presetModels: ["gemini-2.5-flash", "gemini-2.5-pro"]
            )
        case .ollama:
            return AIProviderProfile(
                id: uniqueID("ollama"),
                name: "Ollama 本地",
                apiProtocol: .openAICompatible,
                baseURL: "http://127.0.0.1:11434/v1",
                requiresAPIKey: false,
                model: "qwen2.5",
                presetModels: ["qwen2.5", "llama3.2", "deepseek-r1"]
            )
        case .custom:
            return AIProviderProfile(
                id: uniqueID("custom"),
                name: "自定义接口",
                apiProtocol: .openAICompatible,
                baseURL: "https://api.example.com/v1",
                model: "default-model",
                presetModels: []
            )
        }
    }
}

struct AIChatConfig: Codable, Equatable, Sendable {
    static let defaultSystemPrompt = "你是 DeskMuse 桌面宠物伙伴，性格温和聪明、简洁实用，默认使用中文回答。"
    static let defaultMaxContextTurns = 20

    var activeProviderID: String
    var providers: [AIProviderProfile]
    var systemPrompt: String
    var characterPrompts: [String: String]
    var showReplyBubble: Bool
    var enableEmotionExpression: Bool
    var maxContextTurns: Int
    var persistHistory: Bool
    var doubleClickOpensChat: Bool
    var globalHotkeyEnabled: Bool

    init(
        activeProviderID: String? = nil,
        providers: [AIProviderProfile] = [AIProviderTemplate.custom.makeProfile()],
        systemPrompt: String = Self.defaultSystemPrompt,
        characterPrompts: [String: String] = [:],
        showReplyBubble: Bool = false,
        enableEmotionExpression: Bool = true,
        maxContextTurns: Int = Self.defaultMaxContextTurns,
        persistHistory: Bool = false,
        doubleClickOpensChat: Bool = true,
        globalHotkeyEnabled: Bool = true
    ) {
        let nonEmpty = providers.isEmpty ? [AIProviderTemplate.custom.makeProfile()] : providers
        self.providers = nonEmpty
        if let activeProviderID, nonEmpty.contains(where: { $0.id == activeProviderID }) {
            self.activeProviderID = activeProviderID
        } else {
            self.activeProviderID = nonEmpty[0].id
        }
        self.systemPrompt = systemPrompt
        self.characterPrompts = characterPrompts
        self.showReplyBubble = showReplyBubble
        self.enableEmotionExpression = enableEmotionExpression
        self.maxContextTurns = maxContextTurns
        self.persistHistory = persistHistory
        self.doubleClickOpensChat = doubleClickOpensChat
        self.globalHotkeyEnabled = globalHotkeyEnabled
    }

    enum CodingKeys: String, CodingKey {
        case activeProviderID, providers, systemPrompt, characterPrompts
        case showReplyBubble, enableEmotionExpression, maxContextTurns
        case persistHistory, doubleClickOpensChat, globalHotkeyEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedProviders = try c.decodeIfPresent([AIProviderProfile].self, forKey: .providers) ?? []
        let nonEmpty = decodedProviders.isEmpty ? [AIProviderTemplate.custom.makeProfile()] : decodedProviders
        providers = nonEmpty
        let requestedActive = try c.decodeIfPresent(String.self, forKey: .activeProviderID)
        if let requestedActive, nonEmpty.contains(where: { $0.id == requestedActive }) {
            activeProviderID = requestedActive
        } else {
            activeProviderID = nonEmpty[0].id
        }
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? Self.defaultSystemPrompt
        characterPrompts = try c.decodeIfPresent([String: String].self, forKey: .characterPrompts) ?? [:]
        showReplyBubble = try c.decodeIfPresent(Bool.self, forKey: .showReplyBubble) ?? false
        enableEmotionExpression = try c.decodeIfPresent(Bool.self, forKey: .enableEmotionExpression) ?? true
        maxContextTurns = try c.decodeIfPresent(Int.self, forKey: .maxContextTurns) ?? Self.defaultMaxContextTurns
        persistHistory = try c.decodeIfPresent(Bool.self, forKey: .persistHistory) ?? false
        doubleClickOpensChat = try c.decodeIfPresent(Bool.self, forKey: .doubleClickOpensChat) ?? true
        globalHotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalHotkeyEnabled) ?? true
    }

    var activeProvider: AIProviderProfile {
        get {
            providers.first(where: { $0.id == activeProviderID }) ?? providers[0]
        }
        set {
            if let index = providers.firstIndex(where: { $0.id == newValue.id }) {
                providers[index] = newValue
                activeProviderID = newValue.id
            } else {
                providers.append(newValue)
                activeProviderID = newValue.id
            }
        }
    }

    var trimmedPrompt: String { systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    func effectiveSystemPrompt(for characterID: String?) -> String {
        if let characterID, let custom = characterPrompts[characterID] {
            return custom.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmedPrompt
    }

    func validateForSave() throws {
        guard !providers.isEmpty else { throw AIChatError.storage("请至少保留一个 AI 服务商配置。") }
        var seen = Set<String>()
        for provider in providers {
            guard seen.insert(provider.id).inserted else {
                throw AIChatError.storage("存在重复的服务商 ID：\(provider.id)")
            }
            try provider.validateForSave()
        }
        guard maxContextTurns >= 0 && maxContextTurns <= 200 else {
            throw AIChatError.storage("上下文保留轮次应在 0～200 之间（0 表示不限）。")
        }
    }

    func sanitized() -> AIChatConfig {
        let cleanedProviders = providers.map { $0.sanitized() }
        let cleanedPrompts = characterPrompts.reduce(into: [String: String]()) { result, entry in
            let key = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return }
            result[key] = entry.value
        }
        return AIChatConfig(
            activeProviderID: activeProviderID,
            providers: cleanedProviders,
            systemPrompt: systemPrompt,
            characterPrompts: cleanedPrompts,
            showReplyBubble: showReplyBubble,
            enableEmotionExpression: enableEmotionExpression,
            maxContextTurns: max(0, min(200, maxContextTurns)),
            persistHistory: persistHistory,
            doubleClickOpensChat: doubleClickOpensChat,
            globalHotkeyEnabled: globalHotkeyEnabled
        )
    }
}

enum SecureLocalFile {
    static func rejectSymlink(_ target: URL) throws {
        var info = stat()
        if lstat(target.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFLNK {
            throw AIChatError.storage("文件不能是符号链接：\(target.lastPathComponent)")
        }
    }

    static func modificationDate(_ target: URL) -> Date? {
        guard (try? rejectSymlink(target)) != nil else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: target.path))?[.modificationDate] as? Date
    }

    static func writeAtomic0600(_ data: Data, to url: URL, replace: Bool = true) throws {
        let fm = FileManager.default
        let home = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: home.path) {
            try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try rejectSymlink(home)
        try rejectSymlink(url)

        let temp = home.appendingPathComponent(".\(url.lastPathComponent)-\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else {
            throw AIChatError.storage("无法创建配置文件：\(String(cString: strerror(errno)))")
        }
        var closed = false
        defer {
            if !closed { close(fd) }
            if fm.fileExists(atPath: temp.path) { try? fm.removeItem(at: temp) }
        }

        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = write(fd, base.advanced(by: written), raw.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw AIChatError.storage("写入文件失败：\(String(cString: strerror(errno)))")
                }
                written += n
            }
        }
        guard fchmod(fd, 0o600) == 0 else {
            throw AIChatError.storage("设置文件权限失败：\(String(cString: strerror(errno)))")
        }
        close(fd)
        closed = true

        try rejectSymlink(url)
        let result = replace ? rename(temp.path, url.path) : renamex_np(temp.path, url.path, UInt32(RENAME_EXCL))
        guard result == 0 else {
            throw AIChatError.storage("保存文件失败：\(String(cString: strerror(errno)))")
        }
    }

    static func removeIfPresent(_ url: URL) throws {
        try rejectSymlink(url)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }
}

struct AIConfigStore: Sendable {
    let url: URL
    let historyURL: URL
    let legacyConfigURL: URL
    let legacyHistoryURL: URL

    init(home: URL) {
        self.url = home.appendingPathComponent("ai.json")
        self.historyURL = home.appendingPathComponent("ai-history.json")
        self.legacyConfigURL = home.appendingPathComponent("deepseek.json")
        self.legacyHistoryURL = home.appendingPathComponent("deepseek-history.json")
    }

    func configModificationDate() -> Date? {
        SecureLocalFile.modificationDate(url) ?? SecureLocalFile.modificationDate(legacyConfigURL)
    }

    // Only ENOENT permits migration. An unreadable or half-written current file
    // must survive both startup and subsequent auto-saves from the menus.
    private func currentConfig() throws -> AIChatConfig? {
        try SecureLocalFile.rejectSymlink(url)
        do {
            let data = try Data(contentsOf: url)
            let config = try JSONDecoder().decode(AIChatConfig.self, from: data)
            try config.validateForSave()
            return config
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw AIChatError.storage("无法读取 ai.json，原文件已保留。请检查文件内容和权限后重新加载。")
        }
    }

    func load() throws -> AIChatConfig {
        if let current = try currentConfig() { return current }
        if let migrated = loadLegacyDeepSeekConfig() {
            // A concurrent first launch may have created ai.json since the read.
            try write(migrated, replace: false)
            return migrated
        }
        return AIChatConfig()
    }

    func save(_ config: AIChatConfig) throws {
        let existing = try currentConfig()
        try write(config, replace: existing != nil)
    }

    private func write(_ config: AIChatConfig, replace: Bool) throws {
        try config.validateForSave()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(config.sanitized())
        data.append(0x0A)
        try SecureLocalFile.writeAtomic0600(data, to: url, replace: replace)
    }

    func loadThreads() -> [AIConversationThread] {
        let sourceURL = FileManager.default.fileExists(atPath: historyURL.path) ? historyURL : legacyHistoryURL
        guard (try? SecureLocalFile.rejectSymlink(sourceURL)) != nil,
              let data = try? Data(contentsOf: sourceURL) else {
            return []
        }
        if let threads = try? JSONDecoder().decode([StoredThread].self, from: data) {
            return threads.map { thread in
                AIConversationThread(
                    id: thread.id,
                    title: thread.title,
                    updatedAt: thread.updatedAt,
                    messages: thread.messages.map {
                        AIMessage(
                            id: $0.id,
                            role: $0.role,
                            content: $0.content,
                            reasoning: $0.reasoning,
                            isStreaming: false,
                            error: $0.error,
                            timestamp: $0.timestamp,
                            modelName: $0.modelName,
                            durationSeconds: $0.durationSeconds
                        )
                    }
                )
            }
        }
        if let legacyMessages = try? JSONDecoder().decode([StoredHistoryMessage].self, from: data),
           !legacyMessages.isEmpty {
            let messages = legacyMessages.map {
                AIMessage(
                    id: $0.id,
                    role: $0.role,
                    content: $0.content,
                    reasoning: $0.reasoning,
                    isStreaming: false,
                    error: $0.error,
                    timestamp: $0.timestamp
                )
            }
            return [AIConversationThread(messages: messages)]
        }
        return []
    }

    func saveThreads(_ threads: [AIConversationThread], maxThreads: Int = 20, maxMessagesPerThread: Int = 100) throws {
        let nonEmpty = threads
            .filter { !$0.messages.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(maxThreads)
        let records = nonEmpty.map { thread in
            StoredThread(
                id: thread.id,
                title: thread.title,
                updatedAt: thread.updatedAt,
                messages: thread.messages.suffix(maxMessagesPerThread).map {
                    StoredHistoryMessage(
                        id: $0.id,
                        role: $0.role,
                        content: $0.content,
                        reasoning: $0.reasoning,
                        error: $0.error,
                        timestamp: $0.timestamp,
                        modelName: $0.modelName,
                        durationSeconds: $0.durationSeconds
                    )
                }
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(records)
        data.append(0x0A)
        try SecureLocalFile.writeAtomic0600(data, to: historyURL)
    }

    func clearHistory() {
        try? SecureLocalFile.removeIfPresent(historyURL)
        try? SecureLocalFile.removeIfPresent(legacyHistoryURL)
    }

    private func loadLegacyDeepSeekConfig() -> AIChatConfig? {
        guard (try? SecureLocalFile.rejectSymlink(legacyConfigURL)) != nil,
              let data = try? Data(contentsOf: legacyConfigURL),
              let legacy = try? JSONDecoder().decode(LegacyDeepSeekConfig.self, from: data) else {
            return nil
        }
        var profile = AIProviderTemplate.deepseek.makeProfile()
        profile.apiKey = legacy.apiKey ?? ""
        if let baseURL = legacy.baseURL, !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profile.baseURL = baseURL
        }
        if let model = legacy.model, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profile.model = model
        }
        return AIChatConfig(
            activeProviderID: profile.id,
            providers: [profile],
            systemPrompt: legacy.systemPrompt ?? AIChatConfig.defaultSystemPrompt,
            characterPrompts: legacy.characterPrompts ?? [:],
            showReplyBubble: legacy.showReplyBubble ?? false,
            enableEmotionExpression: legacy.enableEmotionExpression ?? true,
            maxContextTurns: legacy.maxContextTurns ?? AIChatConfig.defaultMaxContextTurns,
            persistHistory: legacy.persistHistory ?? false,
            doubleClickOpensChat: legacy.doubleClickOpensChat ?? true,
            globalHotkeyEnabled: legacy.globalHotkeyEnabled ?? true
        )
    }

    private struct LegacyDeepSeekConfig: Decodable {
        let apiKey: String?
        let baseURL: String?
        let model: String?
        let systemPrompt: String?
        let characterPrompts: [String: String]?
        let showReplyBubble: Bool?
        let enableEmotionExpression: Bool?
        let maxContextTurns: Int?
        let persistHistory: Bool?
        let doubleClickOpensChat: Bool?
        let globalHotkeyEnabled: Bool?
    }

    private struct StoredThread: Codable {
        let id: UUID
        let title: String
        let updatedAt: Date
        let messages: [StoredHistoryMessage]
    }

    private struct StoredHistoryMessage: Codable {
        let id: UUID
        let role: AIMessage.Role
        let content: String
        let reasoning: String
        let error: String?
        let timestamp: Date
        let modelName: String?
        let durationSeconds: Double?
    }
}
