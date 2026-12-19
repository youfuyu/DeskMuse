import Foundation
import CodexBridge

// A hook is advisory only. Never interrupt Codex on a missing pet, a large
// payload, an unknown event, or a failed delivery.
let args = Array(CommandLine.arguments.dropFirst())
let portName = CodexPort.name + (ProcessInfo.processInfo.environment["DESKMUSE_VERIFY_PORT"].map { ".verify."+$0 } ?? "")
if args == ["status"] {
    guard let port = CodexPort.remote(portName), let data = CodexPort.query(port) else {
        print("未连接，请检查 DeskMuse 是否正在运行以及 Codex 联动是否已开启。")
        exit(1)
    }
    print(String(decoding:data,as:UTF8.self))
} else if args == ["hook"] {
    let input = FileHandle.standardInput
    let port = CodexPort.remote(portName)
    var data = Data()
    let limit = 8 * 1024 * 1024
    while let chunk = try? input.read(upToCount:65536), !chunk.isEmpty {
        if port != nil && data.count <= limit { data.append(chunk) }
    }
    if let port, data.count <= limit, let event = CodexSignal.parse(data) {
        CodexPort.post(event,to:port)
    }
    print("{}")
} else {
    print("DeskMuseCodex hook | status")
    exit(2)
}
