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
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        switch id {
        case "codex":
            return (
                "~/.codex/hooks.json（也可在项目目录运行 scripts/hooks install codex）",
                """
                {
                  "hooks": {
                    "PreModelRequest": [{ "hooks": [{ "type": "command", "command": "\(escaped)", "timeout": 2 }] }],
                    "PreToolUse": [{ "hooks": [{ "type": "command", "command": "\(escaped)", "timeout": 2 }] }],
                    "PostModelRequest": [{ "hooks": [{ "type": "command", "command": "\(escaped)", "timeout": 2 }] }],
                    "Stop": [{ "hooks": [{ "type": "command", "command": "\(escaped)", "timeout": 2 }] }],
                    "Interrupt": [{ "hooks": [{ "type": "command", "command": "\(escaped)", "timeout": 2 }] }],
                    "SessionEnd": [{ "hooks": [{ "type": "command", "command": "\(escaped)", "timeout": 2 }] }]
                  }
                }
                """
            )
        case "claude-code":
            return (
                "~/.claude/settings.json 的 hooks 字段",
                """
                {
                  "hooks": {
                    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "\(escaped)" }] }],
                    "PreToolUse": [{ "hooks": [{ "type": "command", "command": "\(escaped)" }] }],
                    "Stop": [{ "hooks": [{ "type": "command", "command": "\(escaped)" }] }],
                    "SessionEnd": [{ "hooks": [{ "type": "command", "command": "\(escaped)" }] }]
                  }
                }
                """
            )
        case "antigravity":
            let q = shellQuote(helperPath)
            return (
                "Antigravity Hook / 脚本接入（支持 hook JSON 或 emit 阶段上报）",
                """
                # 方式 1：Hook 标准输入 JSON
                \(command)

                # 方式 2：直接按阶段上报（思考 → 执行 → 完成）
                \(q) emit --client antigravity --phase thinking --session "$SESSION_ID" --turn "$TURN_ID"
                \(q) emit --client antigravity --phase working  --session "$SESSION_ID" --turn "$TURN_ID"
                \(q) emit --client antigravity --phase completed --session "$SESSION_ID" --turn "$TURN_ID"
                """
            )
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

/// Safe atomic installer for known client hook JSON files (Codex CLI & Claude Code).
enum ClientHookInstaller {
    struct Target {
        let configURL: URL
        let events: [String]
        let command: String
        let knownCommands: Set<String>
        let timeout: Int?
    }

    static func supportsAutoInstall(_ clientID: String) -> Bool {
        clientID == "codex" || clientID == "claude-code"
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
        if home == nil, let override, !override.isEmpty {
            directory = URL(fileURLWithPath: override)
        } else {
            directory = root.appendingPathComponent(codex ? ".codex" : ".claude")
        }

        let folders = [
            URL(fileURLWithPath: helperPath).deletingLastPathComponent(),
            URL(fileURLWithPath: "/Applications/DeskMuse.app/Contents/Helpers"),
            root.appendingPathComponent("Applications/DeskMuse.app/Contents/Helpers")
        ]
        let command = client.hookCommand(helperPath: helperPath)
        var known: Set<String> = [command]
        for folder in folders {
            for name in ["DeskMuseHook", "DeskMuseCodex"] {
                let path = folder.appendingPathComponent(name).path
                let quoted = client.hookCommand(helperPath: path)
                known.insert(quoted)
                // Old scripts/hooks used shlex.quote, which omits quotes for safe paths.
                if path.range(of: #"^[a-zA-Z0-9_@%+=:,./-]+$"#, options: .regularExpression) != nil {
                    known.insert(quoted.replacingOccurrences(of: "'\(path)'", with: path))
                }
            }
        }
        return Target(
            configURL: directory.appendingPathComponent(codex ? "hooks.json" : "settings.json"),
            events: codex ? ["PreModelRequest", "PreToolUse", "PostModelRequest", "Stop", "Interrupt", "SessionEnd"]
                          : ["UserPromptSubmit", "PreToolUse", "Stop", "SessionEnd"],
            command: command, knownCommands: known, timeout: codex ? 2 : nil
        )
    }

    private static func hookEntry(command: String, timeout: Int?) -> [String: Any] {
        var hook: [String: Any] = ["type": "command", "command": command]
        if let timeout { hook["timeout"] = timeout }
        return ["hooks": [hook]]
    }

    private static func managedCommand(_ candidate: Any, target: Target) -> String? {
        guard let dict = candidate as? [String: Any],
              let hooks = dict["hooks"] as? [[String: Any]],
              hooks.count == 1,
              let first = hooks.first,
              first["type"] as? String == "command",
              let cmd = first["command"] as? String, target.knownCommands.contains(cmd),
              NSDictionary(dictionary: dict).isEqual(to: hookEntry(command: cmd, timeout: target.timeout))
        else { return nil }
        return cmd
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
              let hooks = doc["hooks"] as? [String: Any] else { return false }
        return target.events.allSatisfy { event in
            guard let groups = hooks[event] as? [Any] else { return false }
            return groups.compactMap { managedCommand($0, target: target) } == [target.command]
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
        var hooks = (doc["hooks"] as? [String: Any]) ?? [:]
        if doc["hooks"] != nil && !(doc["hooks"] is [String: Any]) {
            throw AIChatError.storage("请检查 \(target.configURL.lastPathComponent) 中的 hooks 字段。")
        }

        let entry = hookEntry(command: target.command, timeout: target.timeout)
        var changed = false
        for event in target.events {
            var groups = (hooks[event] as? [Any]) ?? []
            if hooks[event] != nil && !(hooks[event] is [Any]) {
                throw AIChatError.storage("请检查 hooks.\(event) 字段格式。")
            }
            let commands = groups.compactMap { managedCommand($0, target: target) }
            if commands == (install ? [target.command] : []) { continue }
            let position = groups.firstIndex { managedCommand($0, target: target) != nil } ?? groups.count
            groups.removeAll { managedCommand($0, target: target) != nil }
            if install { groups.insert(entry, at: position) }
            if groups.isEmpty { hooks.removeValue(forKey: event) }
            else { hooks[event] = groups }
            changed = true
        }

        if changed {
            if hooks.isEmpty { doc.removeValue(forKey: "hooks") }
            else { doc["hooks"] = hooks }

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
