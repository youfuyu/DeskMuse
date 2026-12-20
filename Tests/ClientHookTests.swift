import HookBridge
import DeskMuseTasks
import Foundation
import Testing
@testable import DeskMuse

private func signal(_ name:String, _ turn:String = "one", _ session:String = "thread", status:String = "") throws -> HookSignal {
    let input = ["hook_event_name":name,"session_id":session,"turn_id":turn,"status":status,
                 "prompt":"private text","last_assistant_message":"private text","cwd":"/private/path"]
    let data = try JSONEncoder().encode(input)
    return try #require(HookSignal.parse(data))
}

@Test func hookProtocolOnlyForwardsOpaqueMetadata() throws {
    let event = try signal("PreToolUse")
    let data = try JSONEncoder().encode(event)
    let payload = try #require(JSONSerialization.jsonObject(with:data) as? [String:String])
    #expect(Set(payload.keys) == ["client","session","turn","phase"])
    #expect(payload["client"] == "codex")
    #expect(event.valid && event.phase == .working && event.session != "thread" && event.turn != "one")
    #expect(try signal("Stop").turn == event.turn)
    #expect(try signal("Stop","one","other").turn != event.turn)
    for json in [#"{"hook_event_name":"Stop","session_id":"s"}"#,
                 #"{"hook_event_name":"PreModelRequest","session_id":"s","turn_id":"t","agent_id":"sub"}"#,
                 #"{"hook_event_name":"PostModelRequest","session_id":"s","turn_id":"t","status":"completed"}"#,
                 #"{"hook_event_name":"Other","session_id":"s","turn_id":"t"}"#,"garbage"] {
        #expect(HookSignal.parse(Data(json.utf8)) == nil)
    }
}

@MainActor @Test func clientHookHandoffRetryAndExpiry() throws {
    let center = TaskCenter()
    let source = ClientHookSource(portName:nil)
    center.connect(source)
    var results = [TaskUpdate.Result]()
    center.onChange = { if let result = $0.result { results.append(result) } }
    source.receive(try signal("PreModelRequest"),at:0)
    #expect(center.engine.foreground?.phase == .thinking)
    source.receive(try signal("PreToolUse"),at:1)
    source.receive(try signal("PreModelRequest"),at:1.1)
    #expect(center.engine.foreground?.phase == .working)
    source.advance(at:2.3)
    #expect(center.engine.foreground?.phase == .thinking)
    source.receive(try signal("PostModelRequest",status:"failed"),at:3)
    source.receive(try signal("PreModelRequest"),at:4)
    source.advance(at:12)
    #expect(center.engine.runs.count == 1 && results.isEmpty)
    source.receive(try signal("PreToolUse","two","other"),at:13)
    #expect(center.engine.runs.count == 2)
    source.receive(try signal("Stop","two","other"),at:14)
    #expect(center.engine.foreground?.phase == .thinking && results.isEmpty)
    source.receive(try signal("Stop"),at:15)
    source.receive(try signal("PreToolUse"),at:16)
    #expect(results == [.success("work")] && center.engine.runs.isEmpty)
    source.receive(try signal("PreModelRequest","three"),at:17)
    source.receive(try signal("PostModelRequest","three",status:"failed"),at:18)
    source.advance(at:27)
    #expect(results.last == .failure("work") && center.engine.runs.isEmpty)
    source.receive(try signal("PreModelRequest","four"),at:28)
    source.advance(at:930)
    #expect(results.count == 2 && center.engine.runs.isEmpty)
}

@MainActor @Test func clientHookStaleTurnAndDisconnectDoNotCancelOtherSources() throws {
    let center = TaskCenter()
    let source = ClientHookSource(portName:nil)
    let local = LocalTaskSource()
    center.connect(source)
    center.connect(local)
    local.send(TaskEvent(task:"work",run:"1",action:.start))
    source.receive(try signal("PreToolUse"),at:1)
    source.receive(try signal("PreModelRequest","two"),at:2)
    source.receive(try signal("Stop"),at:3)
    #expect(center.engine.runs.count == 2 && source.activeCount == 1)
    source.receive(try signal("Interrupt","two"),at:4)
    #expect(center.engine.runs.count == 1)
    source.receive(try signal("PreToolUse","three"),at:5)
    source.receive(try signal("SessionEnd"),at:6)
    #expect(center.engine.runs.count == 1)
    source.receive(try signal("PreToolUse","four"),at:7)
    center.disconnect("hooks")
    #expect(center.engine.foreground?.key.source == "local" && source.activeCount == 0)
}

@Test func multiClientHookParsingAndPerCharacterStore() throws {
    let agJSON = Data(#"{"client":"antigravity","phase":"working","session_id":"ag-session","turn_id":"t1","prompt":"secret"}"#.utf8)
    let ag = try #require(HookSignal.parse(agJSON))
    #expect(ag.valid && ag.client == "antigravity" && ag.phase == .working)
    let encoded = try JSONEncoder().encode(ag)
    #expect(!String(decoding: encoded, as: UTF8.self).contains("secret"))

    let claudeJSON = Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"cc-1"}"#.utf8)
    let cc = try #require(HookSignal.parse(claudeJSON, client: "claude-code"))
    #expect(cc.valid && cc.client == "claude-code" && cc.phase == .thinking)

    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("deskmuse-hooks-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let store = ClientHookStore(home: home)
    var config = store.load()
    #expect(config.clients.map(\.id).contains("codex"))
    #expect(config.clients.map(\.id).contains("antigravity"))
    #expect(config.clients.map(\.id).contains("claude-code"))
    #expect(config.clients.map(\.id).contains("cursor"))
    #expect(config.binding(characterID: "chatgpt", clientID: "antigravity").taskID == "research")
    #expect(config.binding(characterID: "chatgpt", clientID: "claude-code").taskID == "chat")
    #expect(config.binding(characterID: "chatgpt", clientID: "codex").taskID == "work")

    try config.addCustomClient(id: "windsurf", name: "Windsurf")
    config.setBinding(CharacterHookBinding(enabled: true, taskID: "research"), characterID: "chatgpt", clientID: "antigravity")
    config.setBinding(CharacterHookBinding(enabled: false, taskID: "work"), characterID: "other-role", clientID: "antigravity")
    try store.save(config)

    let perms = ((try fm.attributesOfItem(atPath: store.url.path))[.posixPermissions] as? NSNumber)?.intValue ?? 0
    #expect((perms & 0o777) == 0o600)

    let reloaded = store.load()
    #expect(reloaded.clients.contains { $0.id == "windsurf" && !$0.isBuiltIn })
    #expect(reloaded.binding(characterID: "chatgpt", clientID: "antigravity") == CharacterHookBinding(enabled: true, taskID: "research"))
    #expect(reloaded.binding(characterID: "other-role", clientID: "antigravity").enabled == false)

    var trimmed = reloaded
    trimmed.removeCustomClient(id: "windsurf")
    #expect(!trimmed.clients.contains { $0.id == "windsurf" })

    for client in ClientHookProfile.builtIn {
        let snippet = client.configSnippet(helperPath: "/Applications/DeskMuse.app/Contents/Helpers/DeskMuseHook")
        #expect(!snippet.pathHint.isEmpty && !snippet.content.isEmpty)
    }

    // Verify safe atomic install/remove for Claude Code preserving existing unrelated settings.
    let claudeDir = home.appendingPathComponent(".claude")
    try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
    let claudeSettings = claudeDir.appendingPathComponent("settings.json")
    try Data(#"{"theme":"dark","permissions":{"allow":["Read"]}}"#.utf8).write(to: claudeSettings)
    let helper = home.appendingPathComponent("DeskMuseHook").path
    try #require(fm.createFile(atPath: helper, contents: Data(), attributes: [.posixPermissions: 0o700]))
    #expect(!ClientHookInstaller.isInstalled(clientID: "claude-code", helperPath: helper, home: home))
    _ = try ClientHookInstaller.install(clientID: "claude-code", helperPath: helper, home: home)
    #expect(ClientHookInstaller.isInstalled(clientID: "claude-code", helperPath: helper, home: home))
    let installedJSON = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: claudeSettings)) as? [String: Any])
    #expect(installedJSON["theme"] as? String == "dark")
    _ = try ClientHookInstaller.remove(clientID: "claude-code", helperPath: helper, home: home)
    #expect(!ClientHookInstaller.isInstalled(clientID: "claude-code", helperPath: helper, home: home))
    let cleanedJSON = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: claudeSettings)) as? [String: Any])
    #expect(cleanedJSON["theme"] as? String == "dark" && cleanedJSON["hooks"] == nil)
}

@MainActor @Test func multiClientRoutingRespectsPerCharacterBindings() throws {
    let center = TaskCenter()
    let source = ClientHookSource(portName: nil)
    center.connect(source)

    var antigravityEnabled = true
    source.routeEvent = { client in
        if client == "antigravity" { return (antigravityEnabled, "research") }
        return (true, "work")
    }

    let codexStart = try #require(HookSignal.make(client: "codex", phase: .thinking, session: "same-session", turn: "t1"))
    let agStart = try #require(HookSignal.make(client: "antigravity", phase: .working, session: "same-session", turn: "t1"))
    source.receive(codexStart, at: 1)
    source.receive(agStart, at: 2)
    #expect(source.activeCount == 2)
    #expect(source.activeCount(for: "codex") == 1 && source.activeCount(for: "antigravity") == 1)
    #expect(center.engine.foreground?.task == "research")

    // Disabling Antigravity for current character cancels only Antigravity's run, keeping Codex active.
    antigravityEnabled = false
    source.syncBindings()
    #expect(source.activeCount == 1 && source.activeCount(for: "antigravity") == 0)
    #expect(center.engine.foreground?.task == "work")
}

@MainActor @Test func repeatedSessionOnlyHooksAllocateOneRunPerTurn() throws {
    let center = TaskCenter()
    let source = ClientHookSource(portName: nil)
    center.connect(source)
    var completed = 0
    center.onChange = { if $0.result == .success("work") { completed += 1 } }
    func receive(_ name: String) throws {
        let data = try JSONEncoder().encode(["hook_event_name": name, "session_id": "same"])
        let event = try #require(HookSignal.parse(data, client: "claude-code"))
        let wire = try JSONEncoder().encode(event)
        source.receive(try JSONDecoder().decode(HookSignal.self, from: wire), at: 1)
    }
    var keys = Set<TaskRun.Key>()
    for _ in 1...3 {
        try receive("UserPromptSubmit")
        let key = try #require(center.engine.foreground?.key)
        #expect(keys.insert(key).inserted)
        try receive("PreToolUse")
        #expect(center.engine.foreground?.key == key)
        #expect(center.engine.foreground?.phase == .working)
        try receive("Stop")
        try receive("Stop")
        #expect(center.engine.runs.isEmpty)
    }
    #expect(completed == 3)
    #expect(HookSignal.make(client: "codex", phase: .working, session: "s") == nil)
}

@Test func hookInstallerUsesInjectedHomeAndMigratesGeneratedCommands() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let helper = home.appendingPathComponent("system/DeskMuseHook")
    try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
    try #require(fm.createFile(atPath: helper.path, contents: Data(), attributes: [.posixPermissions: 0o700]))
    let outside = home.appendingPathComponent("external")
    let env = ["CLAUDE_CONFIG_DIR": outside.path, "CODEX_HOME": outside.path]
    for client in ["codex", "claude-code", "antigravity"] {
        let target = try #require(ClientHookInstaller.target(for: client, helperPath: helper.path, home: home, environment: env))
        #expect(target.configURL.deletingLastPathComponent().path != outside.path)
        let normal = try #require(ClientHookInstaller.target(for: client, helperPath: helper.path, environment: env))
        if client == "antigravity" {
            #expect(target.configURL == home.appendingPathComponent(".gemini/config/hooks.json"))
            #expect(normal.configURL.path.hasSuffix("/.gemini/config/hooks.json"))
        } else {
            #expect(normal.configURL.deletingLastPathComponent().path == outside.path)
        }
        let file = try ClientHookInstaller.install(clientID: client, helperPath: helper.path, home: home)
        #expect(file == target.configURL)
        let original = try Data(contentsOf: file)
        let userHelper = home.appendingPathComponent("Applications/DeskMuse.app/Contents/Helpers/DeskMuseHook").path
        let userCommand = target.command.replacingOccurrences(of: helper.path, with: userHelper)
        var doc = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var hooks = try #require(doc[target.groupKey] as? [String: [[String: Any]]])
        if client == "antigravity" {
            let profile = try #require(ClientHookProfile.builtIn.first { $0.id == client })
            let snippet = profile.configSnippet(helperPath: helper.path)
            let sample = try #require(JSONSerialization.jsonObject(with: Data(snippet.content.utf8)) as? NSDictionary)
            #expect(sample.isEqual(to: doc))
            #expect(Set(hooks.keys) == ["PreInvocation", "PreToolUse", "Stop"])
            #expect(hooks["PreToolUse"]?.first?["matcher"] as? String == "*")
            #expect(hooks["PreInvocation"]?.first?["command"] as? String == target.command)
            #expect(hooks["Stop"]?.first?["command"] as? String == target.command)
        }
        for event in target.events {
            var entry = try #require(hooks[event]?.first)
            if var handlers = entry["hooks"] as? [[String: Any]] {
                handlers[0]["command"] = userCommand
                entry["hooks"] = handlers
            } else {
                entry["command"] = userCommand
            }
            hooks[event] = [entry, entry]
        }
        doc[target.groupKey] = hooks
        try JSONSerialization.data(withJSONObject: doc).write(to: file)
        #expect(!ClientHookInstaller.isInstalled(clientID: client, helperPath: helper.path, home: home))
        _ = try ClientHookInstaller.install(clientID: client, helperPath: helper.path, home: home)
        #expect(try Data(contentsOf: file) == original)
        #expect(ClientHookInstaller.isInstalled(clientID: client, helperPath: helper.path, home: home))
        // Exercise the actual Python installer against the GUI-generated file.
        let cli = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/hooks")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": home.path, "CODEX_HOME": home.appendingPathComponent(".codex").path,
                               "CLAUDE_CONFIG_DIR": home.appendingPathComponent(".claude").path]
        process.arguments = ["python3", "-c", """
        import contextlib, io, runpy, sys
        from pathlib import Path
        run = runpy.run_path(sys.argv[1])["run"]
        folders = (Path(sys.argv[2]).parent, Path.home()/"Applications/DeskMuse.app/Contents/Helpers")
        config = Path(sys.argv[3])
        def cli(mode):
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                run(mode, sys.argv[4], folders)
            return output.getvalue()
        before = config.read_bytes()
        cli("install")
        assert config.read_bytes() == before
        cli("remove")
        assert not config.exists() or config.read_text().strip() == "{}"
        config.write_bytes(Path(sys.argv[5]).read_bytes())
        assert "需重新安装" in cli("check")
        cli("install")
        assert "已配置" in cli("check")
        """, cli.path, helper.path, file.path, client, home.appendingPathComponent("old.json").path]
        try JSONSerialization.data(withJSONObject: doc).write(to: home.appendingPathComponent("old.json"))
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(ClientHookInstaller.isInstalled(clientID: client, helperPath: helper.path, home: home))
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: helper.path)
        #expect(!ClientHookInstaller.isInstalled(clientID: client, helperPath: helper.path, home: home))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        _ = try ClientHookInstaller.remove(clientID: client, helperPath: helper.path, home: home)
        #expect(!ClientHookInstaller.isInstalled(clientID: client, helperPath: helper.path, home: home))
    }
}

@MainActor @Test func antigravityNativeTurnsAndStopReasons() throws {
    let center = TaskCenter()
    let source = ClientHookSource(portName: nil)
    center.connect(source)
    var results = [TaskUpdate.Result]()
    center.onChange = { if let result = $0.result { results.append(result) } }
    func receive(_ name: String, reason: String = "NO_TOOL_CALL", idle: Bool = true,
                 root: String = "private-id") throws {
        let payload: [String: Any] = ["conversationId": "private-id", "rootConversationId": root,
            "hookEventName": name, "fullyIdle": idle, "terminationReason": reason,
            "invocationNum": 2, "lastUserInput": "private prompt", "cwd": "/private/path"]
        let data = try JSONSerialization.data(withJSONObject: payload)
        #expect(HookSignal.parse(data, client: "claude-code") == nil)
        let decoded = HookSignal.decodeHook(data, client: "antigravity")
        #expect(decoded.response == (name == "Stop" ? #"{"decision":"stop"}"# : "{}"))
        if let event = decoded.signal {
            let wire = try JSONEncoder().encode(event)
            #expect(!String(decoding: wire, as: UTF8.self).contains("private"))
            #expect(event.turn == nil)
            source.receive(event, at: 1)
        }
    }
    try receive("PreInvocation")
    #expect(center.engine.foreground?.phase == .thinking)
    try receive("PreToolUse")
    #expect(center.engine.foreground?.phase == .working)
    try receive("Stop", root: "different-parent")
    try receive("Stop", idle: false)
    #expect(source.activeCount == 1 && results.isEmpty)
    try receive("Stop")
    try receive("Stop")
    #expect(source.activeCount == 0 && results == [.success("work")])
    try receive("PreInvocation")
    try receive("Stop", reason: "USER_CANCELED")
    #expect(source.activeCount == 0 && results.count == 1)
    try receive("PreInvocation")
    try receive("Stop", reason: "ERROR")
    #expect(source.activeCount == 0 && results.last == .failure("work"))
}

@Test func antigravityPreservesUnrelatedHooksAndDisabledDefinitions() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let file = home.appendingPathComponent(".gemini/config/hooks.json")
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let helper = home.appendingPathComponent("user's folder DeskMuseHook").path
    try #require(fm.createFile(atPath: helper, contents: Data(), attributes: [.posixPermissions: 0o700]))
    let other = ["format": ["Stop": [["command": "format"]]]]
    try JSONSerialization.data(withJSONObject: other).write(to: file)
    _ = try ClientHookInstaller.install(clientID: "antigravity", helperPath: helper, home: home)
    #expect(ClientHookInstaller.isInstalled(clientID: "antigravity", helperPath: helper, home: home))
    _ = try ClientHookInstaller.remove(clientID: "antigravity", helperPath: helper, home: home)
    let restored = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary)
    #expect(restored.isEqual(to: other))
    for raw in [#"{"deskmuse":{"enabled":false}}"#, #"{"deskmuse":{"Stop":[{"command":"user"}]}}"#] {
        let original = Data(raw.utf8)
        try original.write(to: file)
        #expect(throws: Error.self) {
            try ClientHookInstaller.install(clientID: "antigravity", helperPath: helper, home: home)
        }
        #expect(try Data(contentsOf: file) == original)
    }
}
