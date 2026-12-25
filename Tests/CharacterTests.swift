import Foundation
import Testing
import DeskMuseTasks
@testable import DeskMuse

private let builtin = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Characters/chatgpt")
private func temporaryStore() -> CharacterStore {
    CharacterStore(builtin:builtin,home:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
}

@Test func portableCharacterExportAndRoleIsolation() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at:store.home) }
    let original = try store.load("chatgpt")
    let copy = store.home.appendingPathComponent("export")
    try store.exportCharacter(original,to:copy)
    let role = CharacterInfo(version:1,id:"second",name:"测试角色",defaultPose:"idea")
    try PackFiles.write(role,to:copy.appendingPathComponent("character.json"))
    let other = try store.install(copy)
    #expect(Set(store.list().map(\.id)).isSuperset(of:["chatgpt","second"]))
    #expect(other.poses.count == original.poses.count && other.travel)
    for pose in original.poses {
        for (action,clip) in original.animation.clips[pose] ?? [:] {
            #expect(other.animation.clips[pose]?[action]?.frames == clip.frames)
            #expect(other.animation.layer(for:pose,action:action,frame:clip.frames.first) != nil)
        }
    }
    #expect(throws:PackError.self) { _ = try store.install(copy) }
    let suite = UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    var saved = original.choices()
    saved.base = .sleeping
    saved.save(prefs,prefix:original.prefix)
    #expect(other.choices(prefs).base == .idea)
    saved.base = .tea
    saved.save(prefs,prefix:other.prefix)
    #expect(original.choices(prefs).base == .sleeping)
    #expect(other.choices(prefs).base == .tea)
}

@Test func imageOverrideDisablesMismatchedMotion() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at:store.home) }
    let original = try store.load("chatgpt")
    let changed = try store.change(.idea,in:original,source:original.files[.tea])
    #expect(changed.replaced == [.idea])
    #expect(changed.animation.clips[.idea]?.isEmpty == true)
    #expect(changed.animation.clips[.happy]?[.gesture]?.frames == original.animation.clips[.happy]?[.gesture]?.frames)
    #expect(changed.styles["idea"]?.name == original.styles["idea"]?.name)
    let restored = try store.change(.idea,in:changed,source:nil)
    #expect(restored.replaced.isEmpty)
    #expect(restored.animation.clips[.idea]?[.gesture]?.frames == original.animation.clips[.idea]?[.gesture]?.frames)
    #expect(restored.files[.idea] == original.files[.idea])
}

@Test func singlePoseAndFailureRollback() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at:store.home) }
    let original = try store.load("chatgpt")
    let folder = store.home.appendingPathComponent("demo",isDirectory:true)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let clip = Clip(frames:["demo"],milliseconds:[100],priority:3,loops:false,delay:[5,6])
    try PackFiles.write(PoseInfo(name:"测试",clips:["gesture":clip]),to:folder.appendingPathComponent("pose.json"))
    for name in ["base","demo"] {
        try FileManager.default.copyItem(at:original.files[.idea]!,to:folder.appendingPathComponent(name+".png"))
    }
    let changed = try store.change(.reading,in:original,source:folder)
    #expect(changed.animation.clips[.reading]?[.gesture]?.frames == ["demo"])
    #expect(changed.animation.layer(for:.reading,action:.gesture,frame:"demo") != nil)
    try FileManager.default.removeItem(at:folder.appendingPathComponent("demo.png"))
    #expect(throws:(any Error).self) { _ = try store.change(.reading,in:changed,source:folder) }
    let reloaded = try store.load("chatgpt")
    #expect(reloaded.animation.layer(for:.reading,action:.gesture,frame:"demo") != nil)
    #expect(original.files[.reading] != reloaded.files[.reading])
}

@Test func minimalCharacterWithCustomTaskAndPose() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at:store.home) }
    let root = store.home.appendingPathComponent("fixture")
    let original = try store.load("chatgpt")
    let custom = try #require(Pose(rawValue:"draft"))
    try store.exportPose(.reading,from:original,to:root.appendingPathComponent("Poses/draft"))
    let profile = TaskProfile(name:"写作",working:"draft",success:"draft")
    let role = CharacterInfo(version:1,id:"writer",name:"测试",defaultPose:"draft",tasks:["write":profile])
    try PackFiles.write(role,to:root.appendingPathComponent("character.json"))
    let pack = try store.install(root)
    #expect(pack.poses == [custom] && !pack.travel)
    #expect(pack.resolve(.sleeping) == custom && pack.choices().click == [custom])
    #expect(pack.animation.clips[.sleeping] == nil)
    var model = Behavior()
    var tasks = TaskScenario(mapping:TaskLibrary().mapping(for:pack))
    tasks.send(.start,"write",on:&model,at:1)
    #expect(model.pose == custom && !model.canStroll)
    tasks.send(.thinking,"write",on:&model,at:2)
    #expect(model.pose == .thinking)
    tasks.send(.progress,"write",on:&model,at:3)
    #expect(model.pose == custom)
    tasks.send(.success,"write",on:&model,at:4)
    #expect(model.pose == custom && model.speaking && tasks.engine.runs.isEmpty)
}

@Test func rejectedPathsAndUnsupportedPackages() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at:store.home) }
    #expect(Pose(rawValue:"../escape") == nil)
    #expect(throws:PackError.self) { _ = try store.load("../other") }
    let source = try store.load("chatgpt")
    let folder = store.home.appendingPathComponent("link",isDirectory:true)
    try store.exportPose(.happy,from:source,to:folder)
    let file = folder.appendingPathComponent("base.png")
    try FileManager.default.removeItem(at:file)
    try FileManager.default.createSymbolicLink(at:file,withDestinationURL:source.files[.happy]!)
    #expect(throws:PackError.self) { _ = try PosePackage(folder) }
}

@Test func chatGPTIdentityMigration() throws {
    let store = temporaryStore()
    let suite = UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer {
        prefs.removePersistentDomain(forName:suite)
        try? FileManager.default.removeItem(at:store.home)
    }
    let original = try store.load("chatgpt")
    #expect(original.info.id == "chatgpt" && original.info.name == "ChatGPT")
    let legacy = "gpt-girl"
    try store.exportPose(.tea,from:original,to:store.home.appendingPathComponent("Overrides/"+legacy+"/idea"))
    try store.exportPose(.reading,from:original,to:store.home.appendingPathComponent("Backups/"+legacy+"/saved/idea"))
    prefs.set(legacy,forKey:"activeCharacter")
    prefs.set("idea",forKey:"basePose")
    try store.migrateBuiltinID(prefs)
    let current = try store.load(try #require(prefs.string(forKey:"activeCharacter")))
    #expect(current.replaced == [.idea] && current.choices(prefs).base == .idea)
    #expect(current.styles["idea"]?.name == original.styles["tea"]?.name)
    #expect(FileManager.default.fileExists(atPath:store.home.appendingPathComponent("Backups/chatgpt/saved/idea/base.png").path))
    prefs.set("other",forKey:"activeCharacter")
    try store.migrateBuiltinID(prefs)
    #expect(prefs.string(forKey:"activeCharacter") == "other")
}

@Test func invalidPackReportsSourceAndField() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at:store.home) }
    let folder = store.home.appendingPathComponent("Poses/rest")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    try FileManager.default.copyItem(at:builtin.appendingPathComponent("Poses/rest/base.png"),to:folder.appendingPathComponent("base.png"))
    let role = store.home.appendingPathComponent("character.json")
    let pose = folder.appendingPathComponent("pose.json")
    func check(_ file:URL, _ fields:String...) {
        do {
            _ = try Catalog(store.home)
            Issue.record("错误配置通过校验 \(fields)")
        } catch {
            for field in [file.lastPathComponent] + fields {
                #expect(error.localizedDescription.contains(field), "\(error.localizedDescription)")
            }
        }
    }
    try PackFiles.write(PoseInfo(name:"休息"),to:pose)
    let header = #""version":1,"id":"test","name":"Test","defaultPose":"rest""#
    for (extra,field) in [(#""order":["rest","rest"]"#,"order[1]"),(#""order":["other"]"#,"order[0]"),
                          (#""idle":[]"#,"idle"),(#""idle":["other"]"#,"idle[0]"),
                          (#""click":["rest","rest"]"#,"click[1]"),(#""click":null"#,"click"),
                          (#""tasks":{"work":{"name":"工作","success":"other"}}"#,"tasks.work.success"),
                          (#""tasks":{"work":{"name":"工作","success":null}}"#,"tasks.work.success"),
                          (#""ordder":[]"#,"ordder")] {
        try Data("{\(header),\(extra)}".utf8).write(to:role)
        check(role,field)
    }
    try Data(#"{\#(header),"tasks":{"work":{"name":"工作","succes":"rest"}}}"#.utf8).write(to:role)
    check(role,"tasks.work.succes","success")
    try Data("{\(header)}".utf8).write(to:role)
    let clip = #""frames":["one"],"loops":false,"delay":[1,2],"priority":1"#
    for (extra,field) in [(#""milliseconds":[]"#,"milliseconds"),(#""milliseconds":[true]"#,"milliseconds"),
                          (#""milliseconds":[50],"overlays":{"bad":"one"}"#,"overlays.bad"),
                          (#""milliseconds":[50]"#,"frames[0]"),(#""milliseconds":[50],"overlayz":{}"#,"overlayz")] {
        try Data(#"{"name":"Test","clips":{"gesture":{\#(clip),\#(extra)}}}"#.utf8).write(to:pose)
        check(pose,"clips.gesture."+field)
    }
}

@Test func editorSchemasMatchDecoderKeys() throws {
    typealias Object = [String:Any]
    let dir = builtin.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Schemas")
    func schema(_ name:String) throws -> Object {
        let data = try Data(contentsOf:dir.appendingPathComponent(name+".schema.json"))
        let object = try JSONSerialization.jsonObject(with:data)
        guard let schema = object as? Object else { throw PackError(name + " schema 需要是 JSON 对象。") }
        return schema
    }
    func get(_ object:Object, _ path:String...) throws -> Object {
        try path.reduce(object) { obj,key in try #require(obj[key] as? Object) }
    }
    func check<Key:CodingKey & CaseIterable>(_ type:Key.Type, _ schema:Object) throws {
        let properties = try get(schema,"properties")
        #expect(Set(properties.keys) == Set(type.allCases.map(\.stringValue)))
        #expect(schema["additionalProperties"] as? Bool == false)
    }
    let role = try schema("character")
    let pose = try schema("pose")
    try check(CharacterInfo.CodingKeys.self,role)
    try check(TaskProfile.CodingKeys.self,schema("task"))
    try check(TaskProfile.CodingKeys.self,get(role,"properties","tasks","additionalProperties"))
    try check(PoseInfo.CodingKeys.self,pose)
    try check(Clip.CodingKeys.self,schema("action"))
    let actions = try get(pose,"properties","clips","properties")
    #expect(Set(actions.keys) == Set(Action.allCases.map(\.rawValue)))
}

@Test func bundledClaudeCharacterLoadsAndResolvesSharedTasks() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at:store.home) }
    let roles = store.list()
    #expect(Set(roles.map(\.id)).isSuperset(of:["chatgpt","claude"]))
    let claude = try store.load("claude")
    #expect(claude.info.id == "claude" && claude.info.name == "Claude")
    #expect(claude.fallback == .rest && claude.prefix == "character.claude." && claude.travel)
    #expect(Set(claude.poses).isSuperset(of:Pose.standard))
    let defaults = claude.choices()
    #expect(defaults.base == .rest)
    #expect(defaults.idle == [.reading,.tea,.thinking,.idea])
    #expect(defaults.click == [.greet,.happy,.idea,.shy,.confidence,.tea])
    let gpt = try store.load("chatgpt")
    #expect(gpt.choices().click == Expressions.defaultClick)
    let tasksRoot = builtin.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tasks")
    let mapping = try TaskLibrary(folder:tasksRoot,strict:true).mapping(for:claude)
    #expect(mapping.profiles["research"]?.pose(.working) == .reading)
    #expect(mapping.profiles["research"]?.pose(.success) == .idea)
    #expect(mapping.profiles["chat"]?.pose(.success) == .idea)
    #expect(mapping.profiles["work"]?.pose(.success) == .happy)
    for id in ["work","research","chat"] {
        let profile = try #require(mapping.profiles[id])
        #expect(profile.pose(.failure) == .confused)
        #expect(claude.pictures[claude.resolve(profile.pose(.working))] != nil)
        #expect(claude.pictures[claude.resolve(profile.pose(.thinking))] != nil)
        #expect(claude.pictures[claude.resolve(profile.pose(.success))] != nil)
        #expect(claude.pictures[claude.resolve(profile.pose(.failure))] != nil)
    }
    for pose in [Pose.rest,.greet,.reading,.idea,.shy,.confidence,.thinking,.working,.confused,.annoyed] {
        #expect(claude.animation.clips[pose]?[.blink] != nil)
    }
    #expect(claude.animation.clips[.working]?[.body]?.loops == true)
    #expect(claude.animation.clips[.sleeping]?[.body]?.loops == true)
    #expect(claude.animation.clips[.tea]?[.accent] != nil)
    #expect(claude.animation.clips[.idea]?[.gesture]?.overlays?.isEmpty == false)
    #expect(claude.animation.clips[.happy]?[.gesture]?.overlays?.isEmpty == false)
}
