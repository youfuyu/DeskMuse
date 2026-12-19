import CodexBridge
import Foundation

struct ClientHookProfile: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var summary: String
    var isBuiltIn: Bool

    static let builtIn: [ClientHookProfile] = [
        ClientHookProfile(
            id: "codex",
            name: "Codex CLI",
            summary: "监听 Codex CLI 的 hooks.json 事件（思考 / 工具调用 / 完成 / 中断）",
            isBuiltIn: true
        ),
        ClientHookProfile(
            id: "antigravity",
            name: "Antigravity",
            summary: "默认映射「调研（阅读 + 灵感来了）」，联动 Antigravity 智能体的思考与执行状态",
            isBuiltIn: true
        ),
        ClientHookProfile(
            id: "claude-code",
            name: "Claude Code",
            summary: "默认映射「AI 对话（打字 + 灵感来了）」，兼容 PreToolUse / Stop 等钩子",
            isBuiltIn: true
        ),
        ClientHookProfile(
            id: "cursor",
            name: "Cursor",
            summary: "接入 Cursor Agent 钩子或工作流脚本状态通知",
            isBuiltIn: true
        )
    ]

    func hookCommand(helperPath: String) -> String {
        let quoted = shellQuote(helperPath)
        if id == "codex" {
            return "if [ -x \(quoted) ]; then \(quoted) hook; fi"
        }
        return "if [ -x \(quoted) ]; then \(quoted) hook --client \(id); fi"
    }

    func emitCommand(helperPath: String, phase: String = "working") -> String {
        let quoted = shellQuote(helperPath)
        return "\(quoted) emit --client \(id) --phase \(phase) --session demo --turn 1"
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

struct CharacterHookBinding: Codable, Equatable, Sendable {
    var enabled: Bool
    var taskID: String

    init(enabled: Bool = true, taskID: String = "work") {
        self.enabled = enabled
        self.taskID = taskID
    }
}

struct ClientHookConfig: Codable, Equatable, Sendable {
    var clients: [ClientHookProfile]
    /// Keyed by characterID -> clientID -> binding
    var bindings: [String: [String: CharacterHookBinding]]

    init(
        clients: [ClientHookProfile] = ClientHookProfile.builtIn,
        bindings: [String: [String: CharacterHookBinding]] = [:]
    ) {
        self.clients = Self.mergingBuiltIns(clients)
        self.bindings = bindings
    }

    enum CodingKeys: String, CodingKey {
        case clients, bindings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedClients = try c.decodeIfPresent([ClientHookProfile].self, forKey: .clients) ?? []
        clients = Self.mergingBuiltIns(decodedClients)
        bindings = try c.decodeIfPresent([String: [String: CharacterHookBinding]].self, forKey: .bindings) ?? [:]
    }

    private static func mergingBuiltIns(_ existing: [ClientHookProfile]) -> [ClientHookProfile] {
        var result = existing.filter { CodexSignal.validClientID($0.id) }
        var seen = Set(result.map(\.id))
        for builtIn in ClientHookProfile.builtIn where !seen.contains(builtIn.id) {
            result.append(builtIn)
            seen.insert(builtIn.id)
        }
        return result
    }

    static func defaultTaskID(for clientID: String) -> String {
        switch clientID {
        case "antigravity": return "research"
        case "claude-code": return "chat"
        default: return "work"
        }
    }

    func binding(characterID: String, clientID: String) -> CharacterHookBinding {
        bindings[characterID]?[clientID] ?? CharacterHookBinding(enabled: true, taskID: Self.defaultTaskID(for: clientID))
    }

    mutating func setBinding(_ binding: CharacterHookBinding, characterID: String, clientID: String) {
        var map = bindings[characterID] ?? [:]
        map[clientID] = binding
        bindings[characterID] = map
    }

    mutating func addCustomClient(id rawID: String, name rawName: String, summary rawSummary: String = "") throws {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = rawSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CodexSignal.validClientID(id) else {
            throw AIChatError.storage("客户端 ID 须为 1～32 个小写字母、数字、连字符或下划线。")
        }
        guard !name.isEmpty else {
            throw AIChatError.storage("请填写客户端显示名称。")
        }
        guard !clients.contains(where: { $0.id == id }) else {
            throw AIChatError.storage("客户端 ID「\(id)」已存在。")
        }
        clients.append(ClientHookProfile(
            id: id,
            name: name,
            summary: summary.isEmpty ? "自定义本机客户端钩子（--client \(id)）" : summary,
            isBuiltIn: false
        ))
    }

    mutating func removeCustomClient(id: String) {
        guard let target = clients.first(where: { $0.id == id }), !target.isBuiltIn else { return }
        clients.removeAll { $0.id == id }
        for characterID in Array(bindings.keys) {
            bindings[characterID]?.removeValue(forKey: id)
        }
    }
}

struct ClientHookStore: Sendable {
    let url: URL

    init(home: URL) {
        self.url = home.appendingPathComponent("hooks.json")
    }

    func load() -> ClientHookConfig {
        guard (try? SecureLocalFile.rejectSymlink(url)) != nil,
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(ClientHookConfig.self, from: data) else {
            return ClientHookConfig()
        }
        return config
    }

    func save(_ config: ClientHookConfig) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(config)
        data.append(0x0A)
        try SecureLocalFile.writeAtomic0600(data, to: url)
    }
}
