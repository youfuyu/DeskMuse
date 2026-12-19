import Foundation
import CoreFoundation

/// Per-login Mach IPC. No network endpoint, polling, history file or background daemon.
public enum HookPort {
    public static let name = "io.github.youfuyu.DeskMuse.hook.v1.\(getuid())"
    public static let signal: Int32 = 1
    public static let status: Int32 = 2

    public static func remote(_ name: String) -> CFMessagePort? {
        CFMessagePortCreateRemote(nil, name as CFString)
    }

    public static func post(_ event: HookSignal, to port: CFMessagePort) {
        guard let data = try? JSONEncoder().encode(event) else { return }
        _ = CFMessagePortSendRequest(port, signal, data as CFData, 0.1, 0, nil, nil)
    }

    public static func query(_ port: CFMessagePort) -> Data? {
        var reply: Unmanaged<CFData>?
        let code = CFMessagePortSendRequest(port, status, nil, 0.2, 0.8, CFRunLoopMode.defaultMode.rawValue, &reply)
        guard code == kCFMessagePortSuccess, let data = reply?.takeRetainedValue() else { return nil }
        return data as Data
    }
}
