import Foundation
import HookBridge
import DeskMuseTasks

@MainActor final class ClientHookSource:TaskSource {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
    let sourceID = "hooks"
    private var emit:TaskEmitter?
    private var port:CFMessagePort?
    private var timer:Timer?
    private var counters:[String:Int] = [:]
    private var clientCounters:[String:Int] = [:]
    private var lastEventAt:[String:Date] = [:]
    private var closed:[String] = []
    private struct Run {
        let client:String
        let task:String
        let id:String
        var phase:TaskRun.Phase
        var expires:Double
        var workingUntil:Double = 0
        var pendingThinking = false
        var failedAt:Double?
    }
    private var sessions:[String:Run] = [:]
    private let portName:String?
    var displayStatus:(() -> [String:String])?
    /// Maps incoming clientID to (enabled for current character, taskID).
    var routeEvent:((String) -> (enabled:Bool, taskID:String))?
    var onStateChanged:(() -> Void)?
    var isListening:Bool { port != nil }
    var activeCount:Int { sessions.count }
    var received:Int { counters.values.reduce(0,+) }
    func receivedCount(for clientID:String) -> Int { clientCounters[clientID,default:0] }
    func lastEventDate(for clientID:String) -> Date? { lastEventAt[clientID] }
    func activeCount(for clientID:String) -> Int { sessions.values.filter { $0.client == clientID }.count }
    func statusText(for clientID:String) -> String {
        if emit == nil { return "通道已关闭" }
        let matching = sessions.values.filter { $0.client == clientID }
        if !matching.isEmpty {
            let state = matching.contains { $0.phase == .working } ? "工作中" : "思考中"
            return "\(state) · \(matching.count) 个任务"
        }
        let count = receivedCount(for:clientID)
        guard count > 0 else { return "等待事件" }
        if let date = lastEventAt[clientID] {
            return "空闲 · 已收 \(count) 次 · \(Self.timeFormatter.string(from:date))"
        }
        return "空闲 · 已收 \(count) 次"
    }
    var summary:String {
        if emit == nil { return "已关闭" }
        if port == nil { return "本机通道不可用" }
        if sessions.isEmpty { return received == 0 ? "等待客户端事件" : "空闲 · 已收 \(received) 次事件" }
        let state = sessions.values.contains { $0.phase == .working } ? "工作中" : "思考中"
        return "\(state) · \(sessions.count) 个任务"
    }
    init(portName:String? = HookPort.name) { self.portName = portName }

    func start(emit:@escaping TaskEmitter) {
        self.emit = emit
        guard let portName else { return }
        var context = CFMessagePortContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),
                                           retain:nil,release:nil,copyDescription:nil)
        var unused = DarwinBoolean(false)
        guard let server = CFMessagePortCreateLocal(nil,portName as CFString,{ _,id,bytes,info in
            guard let info else { return nil }
            let receiver = Unmanaged<ClientHookSource>.fromOpaque(info).takeUnretainedValue()
            return MainActor.assumeIsolated {
                if id == HookPort.status {
                    return Unmanaged.passRetained(receiver.statusData() as CFData)
                }
                if id == HookPort.signal, let bytes, CFDataGetLength(bytes) < 1024,
                   let event = try? JSONDecoder().decode(HookSignal.self,from:bytes as Data), event.valid {
                    receiver.receive(event,at:ProcessInfo.processInfo.systemUptime)
                }
                return nil
            }
        },&context,&unused), !unused.boolValue,
        let source = CFMessagePortCreateRunLoopSource(nil,server,0) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        port = server
        onStateChanged?()
    }

    func stop() {
        if let port { CFMessagePortInvalidate(port) }
        port = nil
        timer?.invalidate()
        timer = nil
        sessions.removeAll()
        counters.removeAll()
        clientCounters.removeAll()
        lastEventAt.removeAll()
        closed.removeAll()
        emit = nil
        onStateChanged?()
    }

    func syncBindings() {
        guard let routeEvent else { return }
        var changed = false
        for (key,run) in sessions {
            if !routeEvent(run.client).enabled {
                finish(key,.cancel)
                changed = true
            }
        }
        if changed {
            schedule()
            onStateChanged?()
        }
    }

    private func statusData() -> Data {
        // No session, run, prompt, file or tool identifiers in diagnostics.
        let value:[String:Any] = [
            "events":counters,
            "clients":clientCounters,
            "active":activeCount,
            "display":displayStatus?() ?? [:]
        ]
        return (try? JSONSerialization.data(withJSONObject:value,options:.sortedKeys)) ?? Data()
    }

    private func send(_ action:TaskEvent.Action, _ run:Run) {
        let scopedRun = "\(run.client):\(run.id)"
        emit?(TaskEvent(task:run.task,run:scopedRun,action:action,initialPhase:run.phase))
    }

    private func finish(_ key:String, _ action:TaskEvent.Action) {
        guard let run = sessions.removeValue(forKey:key) else { return }
        let closedKey = "\(run.client):\(run.id)"
        closed.append(closedKey)
        if closed.count > 256 { closed.removeFirst() }
        send(action,run)
    }

    func receive(_ event:HookSignal, at time:Double) {
        guard emit != nil, event.valid else { return }
        let client = event.client
        counters[event.phase.rawValue,default:0] += 1
        clientCounters[client,default:0] += 1
        lastEventAt[client] = Date()
        defer {
            schedule()
            onStateChanged?()
        }

        let route = routeEvent?(client) ?? (enabled:true,taskID:"work")
        let key = "\(client):\(event.session)"
        if !route.enabled {
            if sessions[key] != nil { finish(key,.cancel) }
            return
        }
        let taskID = TaskEvent.validID(route.taskID) ? route.taskID : "work"

        if event.phase == .sessionEnd {
            finish(key,sessions[key]?.failedAt == nil ? .cancel : .failure)
            return
        }
        let id: String
        if let explicit = event.turn {
            guard !closed.contains("\(client):\(explicit)") else { return }
            id = explicit
        } else if let active = sessions[key] {
            // Explicit turn tokens are 32 hex digits. Never let an unkeyed
            // terminal event close a run that has its own token.
            guard active.id.hasPrefix("local-") else { return }
            id = active.id
        } else {
            guard event.phase == .thinking || event.phase == .working else { return }
            id = "local-" + UUID().uuidString
        }
        switch event.phase {
        case .thinking, .working:
            let phase:TaskRun.Phase = event.phase == .working ? .working : .thinking
            let isNew = sessions[key]?.id != id
            if isNew {
                // A later turn on the same thread supersedes a missing terminal event.
                finish(key,.cancel)
                sessions[key] = Run(client:client,task:taskID,id:id,phase:phase,expires:time+900)
            }
            guard var run = sessions[key] else { return }
            run.failedAt = nil
            run.expires = time + 900
            run.pendingThinking = phase == .thinking && time < run.workingUntil
            if phase == .working { run.workingUntil = time + 1.2 }
            let changed = phase != run.phase && !run.pendingThinking
            if changed { run.phase = phase }
            sessions[key] = run
            if isNew { send(.start,run) }
            else if changed { send(phase == .working ? .progress : .thinking,run) }
        case .failed:
            if sessions[key]?.id == id { finish(key, .failure) }
        case .completed, .interrupted, .failedAttempt:
            guard sessions[key]?.id == id else { return }
            if event.phase == .failedAttempt {
                // A failed model request can be retried inside the same turn.
                sessions[key]?.failedAt = time + 8
            } else {
                finish(key,event.phase == .completed ? .success : .cancel)
            }
        case .sessionEnd: break
        }
    }

    func advance(at time:Double) {
        for (key,run) in sessions {
            if let due = run.failedAt, time >= due { finish(key,.failure) }
            else if time >= run.expires { finish(key,.cancel) }
            else if run.pendingThinking && time >= run.workingUntil {
                sessions[key]?.pendingThinking = false
                sessions[key]?.phase = .thinking
                send(.thinking,run)
            }
        }
        schedule()
        onStateChanged?()
    }

    private func schedule() {
        guard port != nil else { return }
        timer?.invalidate()
        timer = nil
        guard let due = sessions.values.map({
            min($0.expires,$0.pendingThinking ? $0.workingUntil : .infinity,$0.failedAt ?? .infinity)
        }).min() else { return }
        let timer = Timer(timeInterval:max(0.001,due-ProcessInfo.processInfo.systemUptime),repeats:false) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance(at:ProcessInfo.processInfo.systemUptime) }
        }
        self.timer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
}
