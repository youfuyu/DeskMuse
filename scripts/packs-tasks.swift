import Foundation

extension PackTool {
    static var tasksRoot:URL { URL(fileURLWithPath:"Tasks") }

    static func addTask(_ args:[String]) throws {
        guard args.count >= 3, args.count % 2 == 1 else { throw PackError(usage) }
        let task = try id(args[1])
        let target = tasksRoot.appendingPathComponent(task)
        guard !fm.fileExists(atPath:target.path) else { throw PackError("任务 \(task) 已存在。") }
        var fields = ["name":args[2]]
        for i in stride(from:3,to:args.count,by:2) {
            let flag = args[i]
            guard flag.hasPrefix("--"), let stage = TaskProfile.Stage(rawValue:String(flag.dropFirst(2))),
                  fields[stage.rawValue] == nil else { throw PackError("无效或重复参数 \(flag)。") }
            fields[stage.rawValue] = try id(args[i+1])
        }
        let data = try JSONSerialization.data(withJSONObject:fields)
        let profile = try PackValidation.decode(TaskProfile.self,from:data)
        try TaskLibrary.validate(profile,at:target.appendingPathComponent("task.json"))
        let poses = try PackFiles.folders(root).flatMap { try Catalog($0).styles.keys }
        try TaskLibrary(definitions:[task:profile]).checkReferences(in:Set(poses))
        try fm.createDirectory(at:tasksRoot,withIntermediateDirectories:true)
        try PackFiles.check(tasksRoot)
        let temp = tasksRoot.appendingPathComponent("."+UUID().uuidString)
        defer { try? fm.removeItem(at:temp) }
        try fm.createDirectory(at:temp,withIntermediateDirectories:false)
        try PackFiles.write(profile,to:temp.appendingPathComponent("task.json"))
        try fm.moveItem(at:temp,to:target)
        print(target.appendingPathComponent("task.json").path)
    }

    static func listTasks(_ role:String) throws {
        let catalog = try Catalog(root.appendingPathComponent(role))
        let library = try TaskLibrary(folder:tasksRoot,strict:true)
        let mapping = library.mapping(for:catalog)
        for id in mapping.profiles.keys.sorted() {
            guard let profile = mapping.profiles[id] else { continue }
            let stages = TaskProfile.Stage.allCases.map { "\($0.rawValue)=\(catalog.resolve(profile.pose($0)).rawValue)" }
            let origin = library.definitions[id] == nil ? "character" : (catalog.info.tasks?[id] == nil ? "shared" : "override")
            print(id,profile.name,origin,stages.joined(separator:" "))
        }
    }

    // Replay is fully offline. Use the exact same reducer and mapping as the menu.
    static func replay(_ role:String, file:URL) throws {
        let catalog = try Catalog(root.appendingPathComponent(role))
        let mapping = try TaskLibrary(folder:tasksRoot,strict:true).mapping(for:catalog)
        try PackFiles.check(file)
        let data = try String(contentsOf:file,encoding:.utf8)
        var engine = TaskEngine()
        var count = 0
        for (index,line) in data.components(separatedBy:"\n").enumerated() {
            if line.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { continue }
            let position = "\(file.lastPathComponent)[\(index+1)]"
            guard let record = try? JSONDecoder().decode([String:String].self,from:Data(line.utf8)),
                  record.count == 4, let source = record["source"], TaskEvent.validID(source),
                  let task = record["task"], let run = record["run"],
                  let action = TaskEvent.Action(rawValue:record["action"] ?? "") else {
                throw PackError("\(position) 请检查 source、task、run、action。")
            }
            let event = TaskEvent(task:task,run:run,action:action)
            guard event.isValid else { throw PackError("\(position) 无效的 task 或 run。") }
            let update = engine.apply(event,from:source)
            let front = engine.foreground
            let pose = mapping.active(front) ?? mapping.feedback(update?.result) ?? catalog.fallback
            let winner = front.map { "\($0.key.source)/\($0.key.run)" } ?? "-"
            print("line=\(index+1)",update == nil ? "ignored" : "accepted",
                  "active=\(engine.runs.count) foreground=\(winner) pose=\(catalog.resolve(pose).rawValue)")
            count += 1
        }
        guard count > 0 else { throw PackError("没有可回放的事件。") }
    }
}
