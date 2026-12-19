// No UI, artwork, provider SDK or timers. Each source owns its own run ID namespace.
public struct TaskEvent: Sendable, Equatable {
    public enum Action: String, Sendable, CaseIterable {
        case start, thinking, progress, success, failure, cancel
    }
    public let task:String
    public let run:String
    public let action:Action
    public let initialPhase:TaskRun.Phase

    public init(task:String, run:String, action:Action, initialPhase:TaskRun.Phase = .working) {
        self.task = task
        self.run = run
        self.action = action
        self.initialPhase = initialPhase
    }

    public static func validID(_ id:String) -> Bool {
        !id.isEmpty && id.utf8.count <= 64 &&
        id.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }
    public var isValid:Bool {
        Self.validID(task) && !run.isEmpty && run.utf8.count <= 256 &&
        run.unicodeScalars.allSatisfy { $0.value > 32 && $0.value != 127 }
    }
}

public struct TaskRun: Sendable, Equatable {
    public struct Key: Sendable, Hashable {
        public let source:String
        public let run:String
        public init(source:String, run:String) { self.source = source; self.run = run }
    }
    public enum Phase:Sendable { case working, thinking }
    public let key:Key
    public let task:String
    public fileprivate(set) var phase:Phase

    fileprivate func precedes(_ other:Self) -> Bool {
        if phase != other.phase { return phase == .working }
        return (task,key.source,key.run) < (other.task,other.key.source,other.key.run)
    }
}

public struct TaskUpdate: Sendable, Equatable {
    public enum Result: Sendable, Equatable { case success(String), failure(String) }
    public let foreground:TaskRun?
    public let result:Result?
}

public struct TaskEngine: Sendable {
    public private(set) var runs:[TaskRun.Key:TaskRun] = [:]
    // Keep a bounded retry window in memory, without retaining task content.
    private var recentlyEnded:[TaskRun.Key] = []
    public var foreground:TaskRun? { runs.values.min { $0.precedes($1) } }
    public init() {}

    // A source must use a fresh run ID for each execution. Repeated status updates,
    // unknown completions and mismatched kinds cannot change another run.
    @discardableResult
    public mutating func apply(_ event:TaskEvent, from source:String) -> TaskUpdate? {
        guard TaskEvent.validID(source), event.isValid else { return nil }
        let key = TaskRun.Key(source:source,run:event.run)
        var result:TaskUpdate.Result?
        switch event.action {
        case .start:
            guard runs[key] == nil, !recentlyEnded.contains(key) else { return nil }
            runs[key] = TaskRun(key:key,task:event.task,phase:event.initialPhase)
        case .thinking, .progress:
            let phase:TaskRun.Phase = event.action == .thinking ? .thinking : .working
            guard let run = runs[key], run.task == event.task, run.phase != phase else { return nil }
            runs[key]?.phase = phase
        case .success, .failure, .cancel:
            guard runs[key]?.task == event.task else { return nil }
            runs[key] = nil
            recentlyEnded.append(key)
            if recentlyEnded.count > 256 { recentlyEnded.removeFirst() }
            if runs.isEmpty {
                if event.action == .success { result = .success(event.task) }
                if event.action == .failure { result = .failure(event.task) }
            }
        }
        return TaskUpdate(foreground:foreground,result:result)
    }

    @discardableResult
    public mutating func disconnect(_ source:String) -> TaskUpdate? {
        recentlyEnded.removeAll { $0.source == source }
        let previous = runs.count
        runs = runs.filter { $0.key.source != source }
        guard previous != runs.count else { return nil }
        return TaskUpdate(foreground:foreground,result:nil)
    }
}
