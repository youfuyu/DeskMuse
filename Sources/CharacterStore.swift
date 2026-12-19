import Foundation

struct CharacterStore {
    static let builtinID = "chatgpt"
    let builtin:URL
    let home:URL
    private let fm = FileManager.default
    var characters:URL { home.appendingPathComponent("Characters") }
    private func overrides(_ id:String) -> URL { home.appendingPathComponent("Overrides/"+id) }

    // Carry local artwork and the selected character across the ID rename.
    // The built-in role already uses unprefixed expression preference keys.
    func migrateBuiltinID(_ prefs:UserDefaults) throws {
        let previous = "gpt-girl"
        for area in ["Overrides","Backups"] {
            let parent = home.appendingPathComponent(area)
            let old = parent.appendingPathComponent(previous)
            let new = parent.appendingPathComponent(Self.builtinID)
            guard fm.fileExists(atPath:old.path) else { continue }
            try PackFiles.check(parent)
            try PackFiles.check(old)
            if !fm.fileExists(atPath:new.path) {
                try fm.moveItem(at:old,to:new)
            } else {
                try PackFiles.check(new)
                for folder in try PackFiles.folders(old) {
                    let target = new.appendingPathComponent(folder.lastPathComponent)
                    if !fm.fileExists(atPath:target.path) { try fm.moveItem(at:folder,to:target) }
                }
            }
        }
        if prefs.string(forKey:"activeCharacter") == previous {
            prefs.set(Self.builtinID,forKey:"activeCharacter")
        }
    }

    func list() -> [CharacterInfo] {
        var result:[CharacterInfo] = []
        for collection in [builtin.deletingLastPathComponent(),characters] {
            for url in (try? PackFiles.folders(collection)) ?? [] {
                guard (try? PackFiles.check(url)) != nil,
                      let info:CharacterInfo = try? PackFiles.read(url.appendingPathComponent("character.json")),
                      info.id == url.lastPathComponent, Pose(rawValue:info.id) != nil,
                      !result.contains(where:{$0.id == info.id}) else { continue }
                result.append(info)
            }
        }
        return result
    }

    private func roleFolder(_ id:String) -> URL {
        let bundled = builtin.deletingLastPathComponent().appendingPathComponent(id)
        return fm.fileExists(atPath:bundled.path) ? bundled : characters.appendingPathComponent(id)
    }

    func availablePoseIDs() throws -> Set<String> {
        var poses = Set<String>()
        for role in list() {
            for folder in [roleFolder(role.id).appendingPathComponent("Poses"),overrides(role.id)] {
                poses.formUnion(try PackFiles.folders(folder).map(\.lastPathComponent))
            }
        }
        return poses
    }

    func load(_ id:String) throws -> Catalog {
        guard Pose(rawValue:id) != nil else { throw PackError("角色 ID 无效。") }
        let result = try Catalog(roleFolder(id),overrides:overrides(id))
        guard result.info.id == id else { throw PackError("角色目录名应与角色 ID 一致。") }
        return result
    }

    private func create(_ dir:URL) throws {
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    }

    // Only copy files referenced by the pack. Never merge folders or overwrite exports.
    private func exportFolder(_ destination:URL, write:(URL)throws->Void) throws {
        guard !fm.fileExists(atPath:destination.path) else { throw PackError("同名目录已存在，请选择空目录或更改名称。") }
        let stage = destination.deletingLastPathComponent().appendingPathComponent("."+UUID().uuidString)
        try create(stage)
        defer { try? fm.removeItem(at:stage) }
        try write(stage)
        try fm.moveItem(at:stage,to:destination)
    }

    func exportPose(_ pose:Pose, from catalog:Catalog, to destination:URL) throws {
        guard let base = catalog.files[pose] else { throw PackError("表情不存在。") }
        let package = try PosePackage(base.deletingLastPathComponent())
        try exportFolder(destination) { try package.write(to:$0) }
    }

    func exportCharacter(_ catalog:Catalog, to destination:URL) throws {
        try exportFolder(destination) { dir in
            var info = catalog.info
            info.version = 2
            info.order = catalog.poses.map(\.rawValue)
            try PackFiles.write(info,to:dir.appendingPathComponent("character.json"))
            for pose in catalog.poses {
                try exportPose(pose,from:catalog,to:dir.appendingPathComponent("Poses/"+pose.rawValue))
            }
            if catalog.travel {
                let path = "Assets/Travel"
                let atlas = TravelAssets(catalog.root)
                for group in TravelAssets.groups.keys { try create(dir.appendingPathComponent(path+"/"+group)) }
                for name in TravelAssets.files {
                    let file = path+"/"+name
                    let src = atlas.source(name)
                    _ = try PackFiles.png(src)
                    try fm.copyItem(at:src,to:dir.appendingPathComponent(file))
                }
            }
        }
    }

    func install(_ source:URL) throws -> Catalog {
        let pack = try Catalog(source)
        guard !list().contains(where:{$0.id == pack.info.id}) else { throw PackError("已有相同 ID 的角色，请使用独立 ID。") }
        try exportCharacter(pack,to:characters.appendingPathComponent(pack.info.id))
        return try load(pack.info.id)
    }

    // Construct a complete replacement next to its destination. Keep the previous
    // version out of the live tree and roll back if the resulting catalog is invalid.
    func change(_ pose:Pose, in catalog:Catalog, source:URL?) throws -> Catalog {
        let id = catalog.info.id
        let dir = overrides(id)
        let target = dir.appendingPathComponent(pose.rawValue)
        let stage = dir.appendingPathComponent("."+UUID().uuidString)
        try create(dir)
        try PackFiles.check(dir)
        defer { try? fm.removeItem(at:stage) }
        if let source {
            if source.hasDirectoryPath {
                let package = try PosePackage(source)
                try package.write(to:stage)
            } else {
                _ = try PackFiles.png(source)
                let style = catalog.styles[pose.rawValue]
                try create(stage)
                try PackFiles.write(PoseInfo(name:style?.name ?? pose.rawValue,line:style?.line,offset:0),
                                    to:stage.appendingPathComponent("pose.json"))
                try fm.copyItem(at:source,to:stage.appendingPathComponent("base.png"))
                _ = try PosePackage(stage)
            }
        }
        let backup = home.appendingPathComponent("Backups/\(id)/\(UUID().uuidString)/\(pose.rawValue)")
        let hadPrevious = fm.fileExists(atPath:target.path)
        if hadPrevious {
            try create(backup.deletingLastPathComponent())
            try fm.moveItem(at:target,to:backup)
        }
        var installed = false
        do {
            if source != nil { try fm.moveItem(at:stage,to:target); installed = true }
            return try load(id)
        } catch {
            if installed { try fm.moveItem(at:target,to:stage) }
            if hadPrevious { try fm.moveItem(at:backup,to:target) }
            throw error
        }
    }
}
