import Foundation
import HookBridge

// A hook is advisory only. Never interrupt the host agent on a missing pet,
// a large payload, an unknown event, or a failed delivery.
let args = Array(CommandLine.arguments.dropFirst())
let env = ProcessInfo.processInfo.environment
let portName = HookPort.name + (env["DESKMUSE_VERIFY_PORT"].map { ".verify." + $0 } ?? "")

func optionValue(_ flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

func parsePhase(_ raw: String) -> HookSignal.Phase? {
    switch raw.lowercased() {
    case "thinking": return .thinking
    case "working": return .working
    case "completed", "success", "done": return .completed
    case "failed", "failedattempt", "failed_attempt", "error": return .failedAttempt
    case "interrupted", "cancelled", "cancel": return .interrupted
    case "sessionend", "session_end", "end": return .sessionEnd
    default: return nil
    }
}

guard let command = args.first else {
    print("DeskMuseHook hook [--client <id>] | emit --client <id> --phase <phase> [--session <id>] [--turn <id>] | status")
    exit(2)
}

if command == "status" && args.count == 1 {
    guard let port = HookPort.remote(portName), let data = HookPort.query(port) else {
        print("未连接，请检查 DeskMuse 是否正在运行以及客户端钩子通道是否已开启。")
        exit(1)
    }
    print(String(decoding: data, as: UTF8.self))
} else if command == "hook" {
    let client = optionValue("--client", in: args) ?? env["DESKMUSE_CLIENT"]
    let input = FileHandle.standardInput
    let port = HookPort.remote(portName)
    var data = Data()
    let limit = 8 * 1024 * 1024
    while let chunk = try? input.read(upToCount: 65536), !chunk.isEmpty {
        if (port != nil || client == "antigravity") && data.count <= limit { data.append(chunk) }
    }
    guard data.count <= limit else { print("{}"); exit(0) }
    let hook = HookSignal.decodeHook(data, client: client)
    if let port, let event = hook.signal { HookPort.post(event, to: port) }
    print(hook.response)
} else if command == "emit" {
    let client = optionValue("--client", in: args) ?? env["DESKMUSE_CLIENT"] ?? "custom"
    guard let rawPhase = optionValue("--phase", in: args), let phase = parsePhase(rawPhase) else {
        fputs("缺少或无效的 --phase（支持 thinking/working/completed/failed/interrupted/session_end）\n", stderr)
        exit(2)
    }
    let session = optionValue("--session", in: args) ?? env["DESKMUSE_SESSION"] ?? "default"
    let turn = optionValue("--turn", in: args) ?? env["DESKMUSE_TURN"] ?? (client == "codex" ? "turn" : nil)
    if let port = HookPort.remote(portName),
       let event = HookSignal.make(client: client, phase: phase, session: session, turn: phase == .sessionEnd ? nil : turn) {
        HookPort.post(event, to: port)
    }
    print("{}")
} else {
    print("DeskMuseHook hook [--client <id>] | emit --client <id> --phase <phase> [--session <id>] [--turn <id>] | status")
    exit(2)
}
