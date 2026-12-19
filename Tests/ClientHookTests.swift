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
    #expect(Set(payload.keys) == ["session","turn","phase"])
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
    #expect(ag.valid && ag.effectiveClient == "antigravity" && ag.phase == .working)
    let encoded = try JSONEncoder().encode(ag)
    #expect(!String(decoding: encoded, as: UTF8.self).contains("secret"))

    let claudeJSON = Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"cc-1"}"#.utf8)
    let cc = try #require(HookSignal.parse(claudeJSON, client: "claude-code"))
    #expect(cc.valid && cc.effectiveClient == "claude-code" && cc.phase == .thinking)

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
    let helper = "/Applications/DeskMuse.app/Contents/Helpers/DeskMuseHook"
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
