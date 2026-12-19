import Foundation
#if SWIFT_PACKAGE
import DeskMuseTasks
#endif

struct TaskProfile: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case name,working,thinking,success,failure }
    let name: String
    var working, thinking, success, failure: String?
    enum Stage: String, CaseIterable { case working, thinking, success, failure }

    func mapping(_ stage:Stage) -> (explicit:String?, fallback:Pose) {
        switch stage {
        case .working: return (working,.working)
        case .thinking: return (thinking,.thinking)
        case .success: return (success,.happy)
        case .failure: return (failure,.confused)
        }
    }
    func pose(_ stage:Stage) -> Pose {
        let value = mapping(stage)
        return value.explicit.flatMap(Pose.init(rawValue:)) ?? value.fallback
    }
}

// Shared definitions are data. Character-local mappings override individual stages.
struct TaskLibrary {
    let definitions:[String:TaskProfile]
    init(definitions:[String:TaskProfile] = [:]) { self.definitions = definitions }

    init(folder:URL, strict:Bool = false) throws {
        try PackFiles.check(folder)
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
        var result = [String:TaskProfile]()
        for entry in entries.sorted(by:{$0.path < $1.path}) {
            try PackFiles.check(entry)
            let key = entry.lastPathComponent
            guard entry.hasDirectoryPath, TaskEvent.validID(key) else {
                throw PackError("\(entry.path) 应为有效的任务 ID 目录。")
            }
            let url = entry.appendingPathComponent("task.json")
            if strict {
                let children = try fm.contentsOfDirectory(at:entry,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
                if let extra = children.first(where:{$0.lastPathComponent != "task.json"}) {
                    throw PackError("\(extra.path) 未被任务引用。")
                }
            }
            let profile:TaskProfile = try PackFiles.read(url)
            try Self.validate(profile,at:url)
            result[key] = profile
        }
        definitions = result
    }

    static func validate(_ profile:TaskProfile, at url:URL) throws {
        guard !profile.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              profile.name.unicodeScalars.count <= 32 else { throw PackError("\(url.path) · name 请填写 1～32 个字符。") }
        for stage in TaskProfile.Stage.allCases {
            if let key = profile.mapping(stage).explicit, Pose(rawValue:key) == nil {
                throw PackError("\(url.path) · \(stage.rawValue) 无效表情 ID \(key)。")
            }
        }
    }

    func checkReferences(in poses:Set<String>) throws {
        for (id,profile) in definitions {
            for stage in TaskProfile.Stage.allCases {
                if let key = profile.mapping(stage).explicit, !poses.contains(key) {
                    throw PackError("Tasks/\(id)/task.json · \(stage.rawValue) 没有角色提供表情 \(key)。")
                }
            }
        }
    }

    // Load and validate the entire local set before replacing a live mapping.
    func includingUserTasks(from folder:URL, store:CharacterStore) throws -> TaskLibrary {
        guard FileManager.default.fileExists(atPath:folder.path) else { return self }
        let local = try TaskLibrary(folder:folder,strict:true)
        try local.checkReferences(in:store.availablePoseIDs())
        return TaskLibrary(definitions:definitions.merging(local.definitions) { _,custom in custom })
    }

    func mapping(for catalog:Catalog) -> TaskMapping {
        let overrides = catalog.info.tasks ?? [:]
        var profiles = [String:TaskProfile]()
        for key in Set(definitions.keys).union(overrides.keys) {
            let custom = overrides[key], shared = definitions[key]
            func value(_ stage:TaskProfile.Stage) -> String? {
                if let local = custom?.mapping(stage).explicit { return local }
                guard let id = shared?.mapping(stage).explicit, catalog.styles[id] != nil else { return nil }
                return id
            }
            profiles[key] = TaskProfile(name:custom?.name ?? shared?.name ?? key,
                working:value(.working),thinking:value(.thinking),success:value(.success),failure:value(.failure))
        }
        return TaskMapping(profiles:profiles)
    }
}

struct TaskMapping {
    let profiles:[String:TaskProfile]
    private func pose(_ task:String, _ stage:TaskProfile.Stage) -> Pose {
        (profiles[task] ?? TaskProfile(name:task)).pose(stage)
    }
    func active(_ run:TaskRun?) -> Pose? {
        run.map { pose($0.task,$0.phase == .working ? .working : .thinking) }
    }
    func feedback(_ result:TaskUpdate.Result?) -> Pose? {
        switch result {
        case .success(let task): return pose(task,.success)
        case .failure(let task): return pose(task,.failure)
        case nil: return nil
        }
    }
    func present(_ update:TaskUpdate, on model:inout Behavior, at time:Double) {
        model.presentTask(active(update.foreground),result:feedback(update.result),at:time)
    }
}
