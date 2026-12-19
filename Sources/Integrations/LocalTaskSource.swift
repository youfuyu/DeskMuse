import DeskMuseTasks

/// The menu is just one provider. Real adapters use the same TaskSource interface.
@MainActor final class LocalTaskSource: TaskSource {
    let sourceID:String
    private var emit:TaskEmitter?

    init(id:String = "local") { sourceID = id }
    func start(emit:@escaping TaskEmitter) { self.emit = emit }
    func stop() { emit = nil }
    func send(_ event:TaskEvent) { emit?(event) }
}
