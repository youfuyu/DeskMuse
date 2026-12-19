import DeskMuseTasks
import Foundation
import Testing
@testable import DeskMuse

struct TaskScenario {
    var engine = TaskEngine()
    var mapping = TaskMapping(profiles:[:])

    mutating func send(_ action:TaskEvent.Action, _ task:String, run:String? = nil, on model:inout Behavior, at time:Double) {
        let event = TaskEvent(task:task,run:run ?? task,action:action)
        if let update = engine.apply(event,from:"test") {
            mapping.present(update,on:&model,at:time)
        }
    }
}

@Test func independentProvidersAndParallelInstances() {
    var engine = TaskEngine()
    let first = TaskEvent(task:"work",run:"1",action:.start)
    engine.apply(first,from:"b")
    engine.apply(first,from:"a")
    engine.apply(.init(task:"work",run:"2",action:.start),from:"a")
    #expect(engine.runs.count == 3)
    #expect(engine.foreground?.key == TaskRun.Key(source:"a",run:"1"))
    engine.apply(.init(task:"work",run:"1",action:.thinking),from:"a")
    #expect(engine.foreground?.key.run == "2")
    #expect(engine.apply(first,from:"a") == nil)
    #expect(engine.apply(.init(task:"other",run:"2",action:.failure),from:"a") == nil)
    #expect(engine.apply(.init(task:"work",run:"2",action:.success),from:"a")?.result == nil)
    #expect(engine.foreground?.key.source == "b")
    let handoff = engine.disconnect("b")
    #expect(handoff?.foreground?.phase == .thinking && handoff?.result == nil)
    let last = engine.apply(.init(task:"work",run:"1",action:.failure),from:"a")
    #expect(last?.result == .failure("work") && engine.runs.isEmpty)
    #expect(engine.apply(.init(task:"work",run:"1",action:.success),from:"a") == nil)
}

@Test func invalidAndLateEventsAreIsolated() {
    var engine = TaskEngine()
    for event in [TaskEvent(task:"",run:"r",action:.start),
                  TaskEvent(task:"work",run:"",action:.start),
                  TaskEvent(task:"../x",run:"r",action:.start),
                  TaskEvent(task:"work",run:"old",action:.progress)] {
        #expect(engine.apply(event,from:"demo") == nil)
    }
    engine.apply(.init(task:"work",run:"new",action:.start),from:"demo")
    #expect(engine.apply(.init(task:"work",run:"old",action:.failure),from:"demo") == nil)
    #expect(engine.apply(.init(task:"work",run:"new",action:.progress),from:"demo") == nil)
    #expect(engine.foreground?.key.run == "new")
    engine.apply(.init(task:"work",run:"new",action:.cancel),from:"demo")
    #expect(engine.apply(.init(task:"work",run:"new",action:.start),from:"demo") == nil)
    #expect(engine.runs.isEmpty)
}

@MainActor private final class TestSource:TaskSource {
    let sourceID:String
    var emit:TaskEmitter?
    var stopped = false
    init(_ id:String) { sourceID = id }
    func start(emit:@escaping TaskEmitter) { self.emit = emit }
    func stop() { stopped = true }
}

@MainActor @Test func disconnectedProviderCannotAffectNewSession() async throws {
    let center = TaskCenter()
    let old = TestSource("demo"), new = TestSource("demo")
    var updates = [TaskUpdate]()
    center.onChange = { updates.append($0) }
    #expect(center.connect(old))
    #expect(!center.connect(new))
    let callback = try #require(old.emit)
    let start = TaskEvent(task:"work",run:"1",action:.start)
    await Task.detached { await callback(start) }.value
    #expect(center.engine.runs.count == 1)
    center.disconnect("demo")
    #expect(old.stopped && center.engine.runs.isEmpty)
    #expect(center.connect(new))
    new.emit?(start)
    callback(.init(task:"work",run:"1",action:.success))
    #expect(center.engine.runs.count == 1 && updates.count == 3)
    center.stop()
    #expect(new.stopped && center.engine.runs.isEmpty)
}

@Test func sharedTasksAndCharacterOverrides() throws {
    let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
    let library = TaskLibrary(definitions:[
        "work":TaskProfile(name:"工作"),
        "research":TaskProfile(name:"调研",working:"reading",success:"idea")
    ])
    let original = try Catalog(root.appendingPathComponent("Characters/chatgpt"))
    let mapping = library.mapping(for:original)
    #expect(mapping.profiles["work"]?.pose(.working) == .working)
    #expect(mapping.feedback(.success("research")) == .idea)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let store = CharacterStore(builtin:original.root,home:folder)
    for pose in [Pose.tea,.idea] {
        try store.exportPose(pose,from:original,to:folder.appendingPathComponent("Poses/"+pose.rawValue))
    }
    let custom = CharacterInfo(version:2,id:"other",name:"Test",defaultPose:"tea",
        tasks:["research":TaskProfile(name:"查阅",working:"tea"),"read":TaskProfile(name:"阅读")])
    try PackFiles.write(custom,to:folder.appendingPathComponent("character.json"))
    let other = try Catalog(folder)
    let changed = library.mapping(for:other)
    #expect(changed.profiles["research"]?.name == "查阅")
    #expect(changed.profiles["research"]?.pose(.working) == .tea)
    #expect(changed.feedback(.success("research")) == .idea)
    #expect(changed.profiles["read"] != nil)
    #expect(other.resolve(changed.feedback(.failure("work"))!) == .tea)
    #expect(changed.feedback(.success("unknown")) == .happy)
}

@Test func sharedTaskValidationRejectsTyposAndUnknownPoses() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at:root) }
    let folder = root.appendingPathComponent("draft")
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    let file = folder.appendingPathComponent("task.json")
    for json in [#"{"name":"任务","succes":"idea"}"#,#"{"name":" "}"#,#"{"name":"任务","working":"../x"}"#] {
        try Data(json.utf8).write(to:file)
        #expect(throws:PackError.self) { _ = try TaskLibrary(folder:root) }
    }
    try PackFiles.write(TaskProfile(name:"测试",success:"unknown"),to:file)
    let library = try TaskLibrary(folder:root)
    #expect(throws:PackError.self) { try library.checkReferences(in:["idea"]) }
    try library.checkReferences(in:["unknown"])
}

@Test func localDefinitionsOverrideWithoutChangingBundle() throws {
    let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let store = CharacterStore(builtin:root.appendingPathComponent("Characters/chatgpt"),home:folder)
    let bundled = TaskLibrary(definitions:[
        "work":TaskProfile(name:"工作",working:"working"),
        "research":TaskProfile(name:"调研")
    ])
    let tasks = folder.appendingPathComponent("Tasks")
    let local = tasks.appendingPathComponent("work")
    try FileManager.default.createDirectory(at:local,withIntermediateDirectories:true)
    let file = local.appendingPathComponent("task.json")
    try PackFiles.write(TaskProfile(name:"校对",working:"reading"),to:file)
    let updated = try bundled.includingUserTasks(from:tasks,store:store)
    #expect(updated.definitions["work"]?.working == "reading")
    #expect(updated.definitions["research"] != nil)
    #expect(bundled.definitions["work"]?.working == "working")
    try PackFiles.write(TaskProfile(name:"坏配置",working:"missing"),to:file)
    #expect(throws:PackError.self) { _ = try bundled.includingUserTasks(from:tasks,store:store) }
    #expect(updated.definitions["work"]?.name == "校对")
}
