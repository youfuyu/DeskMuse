import Foundation

// The directory name selects the playback channel. Every image, including
// synchronized effects, belongs to that directory and travels with action.json.
struct ActionPackage {
    let folder:URL
    let clip:Clip

    init(_ action:Action, folder:URL, legacy:Clip? = nil) throws {
        try PackFiles.check(folder)
        self.folder = folder
        let file = folder.appendingPathComponent("action.json")
        if let legacy { clip = legacy }
        else { clip = try PackFiles.read(file) }
        let path = legacy == nil ? file.path : folder.appendingPathComponent("pose.json").path+".clips."+action.rawValue
        try PackValidation.action(action,clip:clip,folder:folder,path:path)
    }

    static func load(in pose:URL, legacy:[String:Clip], excluding:Action? = nil) throws -> [Action:ActionPackage] {
        let dir = pose.appendingPathComponent("Actions")
        var result = [Action:ActionPackage]()
        if FileManager.default.fileExists(atPath:dir.path) {
            try PackFiles.check(dir)
            guard legacy.isEmpty else { throw PackError("\(pose.path) 不可同时使用 pose.json 的 clips 和 Actions 目录。") }
            let entries = try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
            for entry in entries.sorted(by:{$0.lastPathComponent < $1.lastPathComponent}) {
                try PackFiles.check(entry)
                guard entry.hasDirectoryPath, let action = Action(rawValue:entry.lastPathComponent) else {
                    throw PackError("\(entry.path) 请使用动作目录 \(Action.allCases.map(\.rawValue).joined(separator:"、"))。")
                }
                // A replacement may be repairing a broken track. Still validate every sibling.
                if action != excluding { result[action] = try ActionPackage(action,folder:entry) }
            }
        } else {
            for (key,clip) in legacy {
                guard let action = Action(rawValue:key) else { throw PackError("pose.json · clips.\(key) 未知动作。") }
                result[action] = try ActionPackage(action,folder:pose,legacy:clip)
            }
        }
        do { try PackValidation.composition(result.mapValues(\.clip),legacy:!legacy.isEmpty) }
        catch { throw PackError("\(pose.path) · \(error.localizedDescription)") }
        return result
    }

    func write(to destination:URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:destination,withIntermediateDirectories:true)
        try PackFiles.write(clip,to:destination.appendingPathComponent("action.json"))
        for frame in clip.files {
            let name = frame+".png"
            try fm.copyItem(at:folder.appendingPathComponent(name),to:destination.appendingPathComponent(name))
        }
    }
}
