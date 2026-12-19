import CodexBridge
import DeskMuseTasks
import Foundation
import Testing
@testable import DeskMuse

private func signal(_ name:String, _ turn:String = "one", _ session:String = "thread", status:String = "") throws -> CodexSignal {
    let input = ["hook_event_name":name,"session_id":session,"turn_id":turn,"status":status,
                 "prompt":"private text","last_assistant_message":"private text","cwd":"/private/path"]
    let data = try JSONEncoder().encode(input)
    return try #require(CodexSignal.parse(data))
}

@Test func codexProtocolOnlyForwardsOpaqueMetadata() throws {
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
        #expect(CodexSignal.parse(Data(json.utf8)) == nil)
    }
}

@MainActor @Test func codexHandoffRetryAndExpiry() throws {
    let center = TaskCenter()
    let source = CodexTaskSource(portName:nil)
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

@MainActor @Test func codexStaleTurnAndDisconnectDoNotCancelOtherSources() throws {
    let center = TaskCenter()
    let source = CodexTaskSource(portName:nil)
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
    center.disconnect("codex")
    #expect(center.engine.foreground?.key.source == "local" && source.activeCount == 0)
}
