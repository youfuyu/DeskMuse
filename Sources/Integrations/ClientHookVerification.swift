import AppKit

extension App {
    /// The release self-test uses its own Mach port and never touches the real CLI or hooks.
    func verifyClientHooks() throws {
        precondition(hooks.isListening)
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        let contents = try FileManager.default.contentsOfDirectory(atPath: helpers.path)
        precondition(contents == ["DeskMuseHook"])
        func runHelper(_ arguments: [String], stdin: Data? = nil, response: String = "{}") throws {
            let helper = Process()
            helper.executableURL = helpers.appendingPathComponent("DeskMuseHook")
            helper.arguments = arguments
            helper.environment = ["DESKMUSE_VERIFY_PORT": String(ProcessInfo.processInfo.processIdentifier)]
            let input = Pipe(), output = Pipe()
            if stdin != nil { helper.standardInput = input }
            helper.standardOutput = output
            let previous = hooks.received
            try helper.run()
            if let stdin {
                input.fileHandleForWriting.write(stdin)
                try input.fileHandleForWriting.close()
            }
            let end = Date().addingTimeInterval(4)
            while (hooks.received == previous || helper.isRunning) && Date() < end {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            precondition(!helper.isRunning && helper.terminationStatus == 0 && hooks.received > previous)
            precondition(output.fileHandleForReading.readDataToEndOfFile() == Data((response + "\n").utf8))
        }
        func send(_ name: String, turn: String = "test") throws {
            let payload = try JSONEncoder().encode(["hook_event_name": name, "turn_id": turn, "session_id": "verification"])
            try runHelper(["hook"], stdin: payload)
        }
        try send("PreModelRequest")
        precondition(model.pose == taskMapping.profiles["work"]?.pose(.thinking))
        try send("PreToolUse")
        precondition(model.pose == taskMapping.profiles["work"]?.pose(.working))
        if !reduceMotion && model.pose == .working && animation.clips[.working]?[.body] != nil {
            precondition(view.loopPose == .working)
        }
        try send("Stop")
        precondition(hooks.activeCount == 0 && model.speaking && model.pose == taskMapping.feedback(.success("work")))
        try send("PreToolUse", turn: "next")
        try send("Interrupt", turn: "next")
        precondition(model.taskPose == nil && !model.speaking && taskCenter.engine.runs.isEmpty)

        // Each hook starts a separate process. Session-only clients must work
        // across multiple turns even when their payloads are byte-for-byte identical.
        for _ in 1...2 {
            for name in ["UserPromptSubmit", "PreToolUse", "Stop"] {
                let payload = try JSONEncoder().encode(["hook_event_name": name, "session_id": "same"])
                try runHelper(["hook", "--client", "claude-code"], stdin: payload)
                precondition(hooks.activeCount == (name == "Stop" ? 0 : 1))
                precondition(taskCenter.engine.runs.count == hooks.activeCount)
            }
        }
        print("PASS: consecutive Claude Code turns without turn_id over helper IPC")

        // Verify multi-client routing via DeskMuseHook (Antigravity mapped to "research", then disabled).
        var customHooks = hookConfig
        customHooks.setBinding(CharacterHookBinding(enabled: true, taskID: "research"), characterID: catalog.info.id, clientID: "antigravity")
        try saveClientHookConfig(customHooks)
        for event in ["PreInvocation", "PreToolUse", "Stop"] {
            let payload = try JSONEncoder().encode(["hookEventName": event, "conversationId": "ag-native"])
            try runHelper(["hook", "--client", "antigravity"], stdin: payload,
                          response: event == "Stop" ? #"{"decision":"stop"}"# : "{}")
            precondition(hooks.activeCount(for: "antigravity") == (event == "Stop" ? 0 : 1))
        }
        precondition(model.pose == taskMapping.feedback(.success("research")))
        try runHelper(["emit", "--client", "antigravity", "--phase", "working", "--session", "ag-1", "--turn", "t1"])
        precondition(model.pose == taskMapping.profiles["research"]?.pose(.working) && hooks.receivedCount(for: "antigravity") >= 1)
        customHooks.setBinding(CharacterHookBinding(enabled: false, taskID: "research"), characterID: catalog.info.id, clientID: "antigravity")
        try saveClientHookConfig(customHooks)
        precondition(hooks.activeCount == 0 && model.taskPose == nil)
        try saveClientHookConfig(ClientHookConfig())

        setHooksEnabled(false)
        precondition(!hooks.isListening)
        setHooksEnabled(true)
        precondition(hooks.isListening)
        print("PASS: multi-client helper IPC, per-character bindings, thinking, typing, completion, interrupt and reconnect")
    }
}
