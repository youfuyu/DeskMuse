import Foundation

public typealias TaskEmitter = @MainActor @Sendable (TaskEvent) -> Void

/// A provider adapter translates its own callbacks into lifecycle events.
/// Keep network and parsing work off the main actor, then call await emit(event).
@MainActor public protocol TaskSource: AnyObject {
    var sourceID:String { get }
    func start(emit:@escaping TaskEmitter)
    func stop()
}

@MainActor public final class TaskCenter {
    public private(set) var engine = TaskEngine()
    public var onChange:((TaskUpdate) -> Void)?
    private var sources:[String:(source:any TaskSource, session:UUID)] = [:]

    public init() {}

    @discardableResult
    public func connect(_ source:any TaskSource) -> Bool {
        let id = source.sourceID
        guard TaskEvent.validID(id), sources[id] == nil else { return false }
        let session = UUID()
        sources[id] = (source,session)
        source.start { [weak self] event in
            guard let self, self.sources[id]?.session == session,
                  let update = self.engine.apply(event,from:id) else { return }
            self.onChange?(update)
        }
        return true
    }

    public func disconnect(_ id:String) {
        guard let entry = sources.removeValue(forKey:id) else { return }
        let update = engine.disconnect(id)
        entry.source.stop()
        if let update { onChange?(update) }
    }

    public func stop() {
        for id in Array(sources.keys) { disconnect(id) }
    }
}
