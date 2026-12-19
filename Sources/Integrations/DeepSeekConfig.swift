import Darwin
import Foundation

struct DeepSeekConfig: Codable, Equatable, Sendable {
    static let defaultBaseURL = "https://api.deepseek.com"
    static let defaultModel = "deepseek-chat"
    static let presetModels = ["deepseek-chat", "deepseek-reasoner"]
    static let defaultSystemPrompt = "你是 DeskMuse 桌面宠物伙伴，性格温和聪明、简洁实用，默认使用中文回答。"
    static let defaultMaxContextTurns = 20

    var apiKey: String
    var baseURL: String
    var model: String
    var systemPrompt: String
    var characterPrompts: [String: String]
    var showReplyBubble: Bool
    var enableEmotionExpression: Bool
    var maxContextTurns: Int
    var persistHistory: Bool
    var doubleClickOpensChat: Bool
    var globalHotkeyEnabled: Bool

    init(
        apiKey: String = "",
        baseURL: String = Self.defaultBaseURL,
        model: String = Self.defaultModel,
        systemPrompt: String = Self.defaultSystemPrompt,
        characterPrompts: [String: String] = [:],
        showReplyBubble: Bool = true,
        enableEmotionExpression: Bool = true,
        maxContextTurns: Int = Self.defaultMaxContextTurns,
        persistHistory: Bool = false,
        doubleClickOpensChat: Bool = true,
        globalHotkeyEnabled: Bool = true
    ) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.model = model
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
        case apiKey, baseURL, model, systemPrompt, characterPrompts
        case showReplyBubble, enableEmotionExpression, maxContextTurns
        case persistHistory, doubleClickOpensChat, globalHotkeyEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? Self.defaultBaseURL
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? Self.defaultModel
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? Self.defaultSystemPrompt
        characterPrompts = try c.decodeIfPresent([String: String].self, forKey: .characterPrompts) ?? [:]
        showReplyBubble = try c.decodeIfPresent(Bool.self, forKey: .showReplyBubble) ?? true
        enableEmotionExpression = try c.decodeIfPresent(Bool.self, forKey: .enableEmotionExpression) ?? true
        maxContextTurns = try c.decodeIfPresent(Int.self, forKey: .maxContextTurns) ?? Self.defaultMaxContextTurns
        persistHistory = try c.decodeIfPresent(Bool.self, forKey: .persistHistory) ?? false
        doubleClickOpensChat = try c.decodeIfPresent(Bool.self, forKey: .doubleClickOpensChat) ?? true
        globalHotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalHotkeyEnabled) ?? true
    }

    var trimmedKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasAPIKey: Bool { !trimmedKey.isEmpty }
    var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedPrompt: String { systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    func effectiveSystemPrompt(for characterID: String?) -> String {
        if let characterID, let custom = characterPrompts[characterID] {
            return custom.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmedPrompt
    }

    var maskedKey: String {
        let key = trimmedKey
        guard !key.isEmpty else { return "未配置" }
        if key.count <= 10 { return String(repeating: "•", count: key.count) }
        return "\(key.prefix(6))...\(key.suffix(4))"
    }

    var normalizedBaseURL: String {
        let raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = raw.isEmpty ? Self.defaultBaseURL : raw
        return candidate.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func chatCompletionsURL() -> URL? {
        let base = normalizedBaseURL
        guard let parsed = URL(string: base),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = parsed.host, !host.isEmpty else {
            return nil
        }
        if parsed.path.lowercased().hasSuffix("/chat/completions") {
            return parsed
        }
        return parsed.appendingPathComponent("chat").appendingPathComponent("completions")
    }

    func validateForSave() throws {
        guard chatCompletionsURL() != nil else { throw DeepSeekError.invalidBaseURL }
        guard !trimmedModel.isEmpty else { throw DeepSeekError.emptyModel }
        guard maxContextTurns >= 0 && maxContextTurns <= 200 else {
            throw DeepSeekError.storage("上下文保留轮次应在 0～200 之间（0 表示不限）。")
        }
    }

    func validated() throws -> (url: URL, apiKey: String, model: String) {
        guard hasAPIKey else { throw DeepSeekError.missingAPIKey }
        guard let url = chatCompletionsURL() else { throw DeepSeekError.invalidBaseURL }
        let chosenModel = trimmedModel
        guard !chosenModel.isEmpty else { throw DeepSeekError.emptyModel }
        return (url, trimmedKey, chosenModel)
    }

    func sanitized() -> DeepSeekConfig {
        let cleanedPrompts = characterPrompts.reduce(into: [String: String]()) { result, entry in
            let key = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return }
            result[key] = entry.value
        }
        return DeepSeekConfig(
            apiKey: trimmedKey,
            baseURL: normalizedBaseURL,
            model: trimmedModel.isEmpty ? Self.defaultModel : trimmedModel,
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
            throw DeepSeekError.storage("文件不能是符号链接：\(target.lastPathComponent)")
        }
    }

    static func modificationDate(_ target: URL) -> Date? {
        guard (try? rejectSymlink(target)) != nil else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: target.path))?[.modificationDate] as? Date
    }

    static func writeAtomic0600(_ data: Data, to url: URL) throws {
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
            throw DeepSeekError.storage("无法创建配置文件：\(String(cString: strerror(errno)))")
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
                    throw DeepSeekError.storage("写入文件失败：\(String(cString: strerror(errno)))")
                }
                written += n
            }
        }
        guard fchmod(fd, 0o600) == 0 else {
            throw DeepSeekError.storage("设置文件权限失败：\(String(cString: strerror(errno)))")
        }
        close(fd)
        closed = true

        try rejectSymlink(url)
        guard rename(temp.path, url.path) == 0 else {
            throw DeepSeekError.storage("保存文件失败：\(String(cString: strerror(errno)))")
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

struct DeepSeekStore: Sendable {
    let url: URL
    let historyURL: URL

    init(home: URL) {
        self.url = home.appendingPathComponent("deepseek.json")
        self.historyURL = home.appendingPathComponent("deepseek-history.json")
    }

    func configModificationDate() -> Date? {
        SecureLocalFile.modificationDate(url)
    }

    func load() -> DeepSeekConfig {
        guard (try? SecureLocalFile.rejectSymlink(url)) != nil,
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(DeepSeekConfig.self, from: data) else {
            return DeepSeekConfig()
        }
        return config
    }

    func save(_ config: DeepSeekConfig) throws {
        try config.validateForSave()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(config.sanitized())
        data.append(0x0A)
        try SecureLocalFile.writeAtomic0600(data, to: url)
    }

    func loadHistory() -> [DeepSeekMessage] {
        guard (try? SecureLocalFile.rejectSymlink(historyURL)) != nil,
              let data = try? Data(contentsOf: historyURL),
              let records = try? JSONDecoder().decode([StoredHistoryMessage].self, from: data) else {
            return []
        }
        return records.map {
            DeepSeekMessage(
                id: $0.id,
                role: $0.role,
                content: $0.content,
                reasoning: $0.reasoning,
                isStreaming: false,
                error: $0.error,
                timestamp: $0.timestamp
            )
        }
    }

    func saveHistory(_ messages: [DeepSeekMessage], maxStored: Int = 100) throws {
        let records = messages.suffix(maxStored).map {
            StoredHistoryMessage(
                id: $0.id,
                role: $0.role,
                content: $0.content,
                reasoning: $0.reasoning,
                error: $0.error,
                timestamp: $0.timestamp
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
    }

    private struct StoredHistoryMessage: Codable {
        let id: UUID
        let role: DeepSeekMessage.Role
        let content: String
        let reasoning: String
        let error: String?
        let timestamp: Date
    }
}
