import HookBridge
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

    func configSnippet(helperPath: String) -> (pathHint: String, content: String) {
        let command = hookCommand(helperPath: helperPath)
        let hint: String
        switch id {
        case "codex": hint = "~/.codex/hooks.json（也可在项目目录运行 scripts/hooks install codex）"
        case "claude-code": hint = "~/.claude/settings.json 的 hooks 字段"
        case "antigravity": hint = "全局 ~/.gemini/config/hooks.json · 单个项目 .agents/hooks.json"
        default:
            let q = shellQuote(helperPath)
            return (
                "客户端 Hook JSON 或命令行脚本示例",
                """
                # Hook 接入（stdin 传入含 session_id / hook_event_name 或 phase 的 JSON）
                \(command)

                # 或直接触发阶段事件（thinking / working / completed / failed / interrupted / session_end）
                \(q) emit --client \(id) --phase working --session demo --turn 1
                \(q) emit --client \(id) --phase completed --session demo --turn 1
                """
            )
        }
        guard let target = ClientHookInstaller.target(for: id, helperPath: helperPath) else {
            return (hint, command)
        }
        let definition = Dictionary(uniqueKeysWithValues: target.events.map {
            ($0, [target.entry(for: $0, command: command)])
        })
        guard let data = try? JSONSerialization.data(withJSONObject: [target.groupKey: definition],
                                                      options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return (hint, command) }
        return (hint, String(decoding: data, as: UTF8.self))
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
        var result = existing.filter { HookSignal.validClientID($0.id) }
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
        guard HookSignal.validClientID(id) else {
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

/// Safe atomic installer for known client hook JSON files.
enum ClientHookInstaller {
    struct Target {
        let configURL: URL
        let groupKey: String
        let events: [String]
        let command: String
        let knownCommands: Set<String>
        let timeout: Int?

        // Antigravity uses direct invocation/stop handlers and matcher groups for tools.
        func entry(for event: String, command: String) -> [String: Any] {
            var hook: [String: Any] = ["type": "command", "command": command]
            if let timeout { hook["timeout"] = timeout }
            if groupKey == "deskmuse" {
                return event == "PreToolUse" ? ["matcher": "*", "hooks": [hook]] : hook
            }
            return ["hooks": [hook]]
        }

        func managedCommand(_ candidate: Any, event: String) -> String? {
            guard let dict = candidate as? [String: Any] else { return nil }
            let handler = (dict["hooks"] as? [[String: Any]])?.first ?? dict
            guard let cmd = handler["command"] as? String, knownCommands.contains(cmd),
                  NSDictionary(dictionary: dict).isEqual(to: entry(for: event, command: cmd))
            else { return nil }
            return cmd
        }
    }

    static func supportsAutoInstall(_ clientID: String) -> Bool {
        ["codex", "claude-code", "antigravity"].contains(clientID)
    }

    static func target(for clientID: String, helperPath: String, home: URL? = nil,
                       environment: [String: String] = ProcessInfo.processInfo.environment) -> Target? {
        guard let client = ClientHookProfile.builtIn.first(where: { $0.id == clientID }),
              supportsAutoInstall(clientID) else { return nil }
        let codex = clientID == "codex"
        let root = home ?? FileManager.default.homeDirectoryForCurrentUser
        let override = environment[codex ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR"]
        let directory: URL
        // An explicitly injected home owns the entire layout, including client settings.
        if clientID == "antigravity" {
            directory = root.appendingPathComponent(".gemini/config")
        } else if home == nil, let override, !override.isEmpty {
            directory = URL(fileURLWithPath: override)
        } else {
            directory = root.appendingPathComponent(codex ? ".codex" : ".claude")
        }

        let command = client.hookCommand(helperPath: helperPath)
        let known: Set<String> = [
            command,
            client.hookCommand(helperPath: "/Applications/DeskMuse.app/Contents/Helpers/DeskMuseHook"),
            client.hookCommand(helperPath: root.appendingPathComponent("Applications/DeskMuse.app/Contents/Helpers/DeskMuseHook").path)
        ]
        if clientID == "antigravity" {
            return Target(configURL: directory.appendingPathComponent("hooks.json"), groupKey: "deskmuse",
                          events: ["PreInvocation", "PreToolUse", "Stop"],
                          command: command, knownCommands: known, timeout: 2)
        }
        return Target(
            configURL: directory.appendingPathComponent(codex ? "hooks.json" : "settings.json"),
            groupKey: "hooks",
            events: codex ? ["PreModelRequest", "PreToolUse", "PostModelRequest", "Stop", "Interrupt", "SessionEnd"]
                          : ["UserPromptSubmit", "PreToolUse", "Stop", "SessionEnd"],
            command: command, knownCommands: known, timeout: codex ? 2 : nil
        )
    }

    private static func executable(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            && FileManager.default.isExecutableFile(atPath: path)
    }

    static func isInstalled(clientID: String, helperPath: String, home: URL? = nil) -> Bool {
        guard executable(helperPath),
              let target = target(for: clientID, helperPath: helperPath, home: home),
              (try? SecureLocalFile.rejectSymlink(target.configURL)) != nil,
              let data = try? Data(contentsOf: target.configURL),
              let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = doc[target.groupKey] as? [String: Any] else { return false }
        if clientID == "antigravity" && hooks["enabled"] as? Bool == false { return false }
        return target.events.allSatisfy { event in
            guard let groups = hooks[event] as? [Any] else { return false }
            return groups.compactMap { target.managedCommand($0, event: event) } == [target.command]
        }
    }

    static func install(clientID: String, helperPath: String, home: URL? = nil) throws -> URL {
        try modify(clientID: clientID, helperPath: helperPath, home: home, install: true)
    }

    static func remove(clientID: String, helperPath: String, home: URL? = nil) throws -> URL {
        try modify(clientID: clientID, helperPath: helperPath, home: home, install: false)
    }

    private static func modify(clientID: String, helperPath: String, home: URL?, install: Bool) throws -> URL {
        guard let target = target(for: clientID, helperPath: helperPath, home: home) else {
            throw AIChatError.storage("该客户端暂不支持一键写入，请点击「配置示例」复制接入。")
        }
        try SecureLocalFile.rejectSymlink(target.configURL)
        let fm = FileManager.default
        if install && !executable(helperPath) {
            throw AIChatError.storage("未找到可执行的 DeskMuseHook，请检查应用安装位置。")
        }
        let original = fm.fileExists(atPath: target.configURL.path) ? try Data(contentsOf: target.configURL) : nil
        var doc: [String: Any] = [:]
        if let data = original {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AIChatError.storage("请检查 \(target.configURL.lastPathComponent) 是否为有效 JSON 对象。")
            }
            doc = parsed
        }
        var hooks = (doc[target.groupKey] as? [String: Any]) ?? [:]
        if doc[target.groupKey] != nil && !(doc[target.groupKey] is [String: Any]) {
            throw AIChatError.storage("请检查 \(target.configURL.lastPathComponent) 中的 \(target.groupKey) 字段。")
        }

        if clientID == "antigravity", install, !hooks.isEmpty {
            guard hooks["enabled"] as? Bool != false else {
                throw AIChatError.storage("Antigravity 已禁用 deskmuse，请在 hooks.json 中启用后重试。")
            }
            guard hooks.keys.allSatisfy({ $0 == "enabled" }) || target.events.contains(where: { event in
                (hooks[event] as? [Any])?.contains { target.managedCommand($0, event: event) != nil } == true
            }) else {
                throw AIChatError.storage("hooks.json 中已存在自定义 deskmuse 配置，请先更名。")
            }
        }
        var changed = false
        for event in target.events {
            var groups = (hooks[event] as? [Any]) ?? []
            if hooks[event] != nil && !(hooks[event] is [Any]) {
                throw AIChatError.storage("请检查 \(target.groupKey).\(event) 字段格式。")
            }
            let commands = groups.compactMap { target.managedCommand($0, event: event) }
            if commands == (install ? [target.command] : []) { continue }
            let position = groups.firstIndex { target.managedCommand($0, event: event) != nil } ?? groups.count
            groups.removeAll { target.managedCommand($0, event: event) != nil }
            if install { groups.insert(target.entry(for: event, command: target.command), at: position) }
            if groups.isEmpty { hooks.removeValue(forKey: event) }
            else { hooks[event] = groups }
            changed = true
        }

        if changed {
            if hooks.isEmpty { doc.removeValue(forKey: target.groupKey) }
            else { doc[target.groupKey] = hooks }

            let folder = target.configURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: folder.path) {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            var data = try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
            data.append(0x0A)
            let temp = folder.appendingPathComponent(".\(target.configURL.lastPathComponent)-\(UUID().uuidString).tmp")
            try data.write(to: temp, options: .atomic)
            defer { if fm.fileExists(atPath: temp.path) { try? fm.removeItem(at: temp) } }
            try SecureLocalFile.rejectSymlink(target.configURL)
            let latest = fm.fileExists(atPath: target.configURL.path) ? try Data(contentsOf: target.configURL) : nil
            guard original == latest else { throw AIChatError.storage("配置刚刚发生了变化，请重试。") }
            if !install && doc.isEmpty && target.configURL.lastPathComponent == "hooks.json" {
                try fm.removeItem(at: target.configURL)
            } else {
                _ = try fm.replaceItemAt(target.configURL, withItemAt: temp)
            }
        }
        return target.configURL
    }
}
