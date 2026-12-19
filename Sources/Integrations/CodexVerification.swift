import AppKit

extension App {
    /// The release self-test uses its own Mach port and never touches the real CLI or hooks.
    func verifyCodex() throws {
        precondition(codex.isListening)
        func send(_ name:String, turn:String = "test") throws {
            let helper = Process()
            helper.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/DeskMuseCodex")
            helper.arguments = ["hook"]
            helper.environment = ["DESKMUSE_VERIFY_PORT":String(ProcessInfo.processInfo.processIdentifier)]
            let input = Pipe(), output = Pipe()
            helper.standardInput = input
            helper.standardOutput = output
            let previous = codex.received
            try helper.run()
            input.fileHandleForWriting.write(try JSONEncoder().encode(["hook_event_name":name,"turn_id":turn,"session_id":"verification"]))
            try input.fileHandleForWriting.close()
            let end = Date().addingTimeInterval(4)
            while (codex.received == previous || helper.isRunning) && Date() < end {
                RunLoop.current.run(until:Date().addingTimeInterval(0.01))
            }
            precondition(!helper.isRunning && helper.terminationStatus == 0 && codex.received > previous)
            precondition(output.fileHandleForReading.readDataToEndOfFile() == Data("{}\n".utf8))
        }
        try send("PreModelRequest")
        precondition(model.pose == taskMapping.profiles["work"]?.pose(.thinking))
        try send("PreToolUse")
        precondition(model.pose == taskMapping.profiles["work"]?.pose(.working))
        if !reduceMotion && model.pose == .working && animation.clips[.working]?[.body] != nil {
            precondition(view.loopPose == .working)
        }
        try send("Stop")
        precondition(codex.activeCount == 0 && model.speaking && model.pose == taskMapping.feedback(.success("work")))
        try send("PreToolUse",turn:"next")
        try send("Interrupt",turn:"next")
        precondition(model.taskPose == nil && !model.speaking && taskCenter.engine.runs.isEmpty)
        setCodexEnabled(false)
        precondition(!codex.isListening)
        setCodexEnabled(true)
        precondition(codex.isListening)
        print("PASS: Codex helper IPC, thinking, typing, completion, interrupt and reconnect")
    }
}
