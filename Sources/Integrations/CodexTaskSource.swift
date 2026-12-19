import Foundation
import CodexBridge
import DeskMuseTasks

@MainActor final class CodexTaskSource:TaskSource {
    let sourceID = "codex"
    private var emit:TaskEmitter?
    private var port:CFMessagePort?
    private var timer:Timer?
    private var counters:[String:Int] = [:]
    private var closed:[String] = []
    private struct Run {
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
    var isListening:Bool { port != nil }
    var activeCount:Int { sessions.count }
    var received:Int { counters.values.reduce(0,+) }
    var summary:String {
        if emit == nil { return "已关闭" }
        if port == nil { return "本机通道不可用" }
        if sessions.isEmpty { return received == 0 ? "等待 Codex 事件" : "空闲 · 已收到事件" }
        let state = sessions.values.contains { $0.phase == .working } ? "工作中" : "思考中"
        return "\(state) · \(sessions.count) 个任务"
    }
    init(portName:String? = CodexPort.name) { self.portName = portName }

    func start(emit:@escaping TaskEmitter) {
        self.emit = emit
        guard let portName else { return }
        var context = CFMessagePortContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),
                                           retain:nil,release:nil,copyDescription:nil)
        var unused = DarwinBoolean(false)
        guard let server = CFMessagePortCreateLocal(nil,portName as CFString,{ _,id,bytes,info in
            guard let info else { return nil }
            let receiver = Unmanaged<CodexTaskSource>.fromOpaque(info).takeUnretainedValue()
            return MainActor.assumeIsolated {
                if id == CodexPort.status {
                    return Unmanaged.passRetained(receiver.statusData() as CFData)
                }
                if id == CodexPort.signal, let bytes, CFDataGetLength(bytes) < 512,
                   let event = try? JSONDecoder().decode(CodexSignal.self,from:bytes as Data), event.valid {
                    receiver.receive(event,at:ProcessInfo.processInfo.systemUptime)
                }
                return nil
            }
        },&context,&unused), !unused.boolValue,
        let source = CFMessagePortCreateRunLoopSource(nil,server,0) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        port = server
    }

    func stop() {
        if let port { CFMessagePortInvalidate(port) }
        port = nil
        timer?.invalidate()
        timer = nil
        sessions.removeAll()
        counters.removeAll()
        closed.removeAll()
        emit = nil
    }

    private func statusData() -> Data {
        // No session, run, prompt, file or tool identifiers in diagnostics.
        let value:[String:Any] = ["events":counters,"active":activeCount,"display":displayStatus?() ?? [:]]
        return (try? JSONSerialization.data(withJSONObject:value,options:.sortedKeys)) ?? Data()
    }

    private func send(_ action:TaskEvent.Action, _ run:Run) {
        emit?(TaskEvent(task:"work",run:run.id,action:action,initialPhase:run.phase))
    }

    private func finish(_ key:String, _ action:TaskEvent.Action) {
        guard let run = sessions.removeValue(forKey:key) else { return }
        closed.append(run.id)
        if closed.count > 256 { closed.removeFirst() }
        send(action,run)
    }

    func receive(_ event:CodexSignal, at time:Double) {
        guard emit != nil, event.valid else { return }
        counters[event.phase.rawValue,default:0] += 1
        let key = event.session
        defer { schedule() }
        if event.phase == .sessionEnd {
            finish(key,sessions[key]?.failedAt == nil ? .cancel : .failure)
            return
        }
        guard let id = event.turn, !closed.contains(id) else { return }
        switch event.phase {
        case .thinking, .working:
            let phase:TaskRun.Phase = event.phase == .working ? .working : .thinking
            let isNew = sessions[key]?.id != id
            if isNew {
                // A later turn on the same thread supersedes a missing terminal event.
                finish(key,.cancel)
                sessions[key] = Run(id:id,phase:phase,expires:time+900)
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
        case .completed, .interrupted, .failedAttempt:
            guard sessions[key]?.id == id else { return }
            if event.phase == .failedAttempt {
                // A failed model request can be retried inside the same Codex turn.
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
