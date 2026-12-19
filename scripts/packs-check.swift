import Foundation

extension PackTool {
    private static func only(_ dir:URL, _ allowed:Set<String>) throws {
        for file in try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil,options:.skipsHiddenFiles) {
            try PackFiles.check(file)
            if !allowed.contains(file.lastPathComponent) {
                throw PackError("\(file.path) 未被引用，请检查拼写、补充配置或移出角色包。")
            }
        }
    }

    static func checkAction(_ folder:URL, clip:Clip) throws {
        try only(folder,Set(clip.files.map{$0+".png"}).union(["action.json"]))
    }

    static func checkFiles(_ folder:URL, clips:[Action:Clip], extra:Set<String> = []) throws {
        let actions = folder.appendingPathComponent("Actions")
        var allowed:Set<String> = ["pose.json","base.png"]
        if fm.fileExists(atPath:actions.path) {
            allowed.insert("Actions")
            try only(actions,Set(clips.keys.map(\.rawValue)))
            for (action,clip) in clips {
                try checkAction(actions.appendingPathComponent(action.rawValue),clip:clip)
            }
        } else {
            for clip in clips.values { allowed.formUnion(clip.files.map{$0+".png"}) }
        }
        try only(folder,allowed.union(extra))
    }

    static func checkFiles(_ pack:Catalog) throws {
        try only(pack.root,["character.json","Poses","Assets"])
        let poses = pack.root.appendingPathComponent("Poses")
        try only(poses,Set(pack.poses.map(\.rawValue)))
        for pose in pack.poses {
            try checkFiles(poses.appendingPathComponent(pose.rawValue),clips:pack.animation.clips[pose] ?? [:])
        }
        let assets = pack.root.appendingPathComponent("Assets")
        if fm.fileExists(atPath:assets.path) {
            try only(assets,["Travel"])
            let travel = assets.appendingPathComponent("Travel")
            if fm.fileExists(atPath:travel.path) {
                if TravelAssets(pack.root).flat {
                    try only(travel,Set(TravelAssets.files.map{($0 as NSString).lastPathComponent}))
                } else {
                    try only(travel,Set(TravelAssets.groups.keys))
                    for (group,count) in TravelAssets.groups {
                        try only(travel.appendingPathComponent(group),Set((0..<count).map{"\(group)-\($0).png"}))
                    }
                }
            }
        }
    }

    // Normalize optional metadata the same way exportCharacter does, without writing or hashing artwork.
    static func diff(_ arguments:[String]) throws {
        var args = arguments
        let systemBaseline = URL(fileURLWithPath:"/Applications/DeskMuse.app/Contents/Resources/Characters")
        let userBaseline = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/DeskMuse.app/Contents/Resources/Characters")
        var baseline = fm.fileExists(atPath:systemBaseline.path) ? systemBaseline : userBaseline
        if let i = args.firstIndex(of:"--against") {
            guard i+1 < args.count else { throw PackError(usage) }
            baseline = URL(fileURLWithPath:args[i+1])
            args.removeSubrange(i...i+1)
        }
        guard args.count <= 1 else { throw PackError(usage) }
        let filter = try args.first.map(id)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func snapshot(_ directory:URL) throws -> [String:Data] {
            guard fm.fileExists(atPath:directory.path) else { throw PackError("找不到 \(directory.path)，请用 --against 指定 Characters 目录。") }
            var files = [String:Data]()
            for dir in try PackFiles.folders(directory) where filter == nil || filter == dir.lastPathComponent {
                let pack = try Catalog(dir)
                try checkFiles(pack)
                let prefix = dir.lastPathComponent+"/"
                var info = pack.info
                info.version = 2
                info.order = pack.poses.map(\.rawValue)
                files[prefix+"character.json"] = try encoder.encode(info)
                for pose in pack.poses {
                    let path = "Poses/"+pose.rawValue+"/"
                    let folder = dir.appendingPathComponent(path)
                    let package = try PosePackage(folder)
                    var config = package.info
                    config.clips = nil
                    config.line = config.line ?? ""
                    config.offset = config.offset ?? 0
                    files[prefix+path+"pose.json"] = try encoder.encode(config)
                    files[prefix+path+"base.png"] = try Data(contentsOf:folder.appendingPathComponent("base.png"),options:.alwaysMapped)
                    for (action,track) in package.actions {
                        let key = prefix+path+"Actions/"+action.rawValue+"/"
                        files[key+"action.json"] = try encoder.encode(track.clip)
                        for name in track.clip.files {
                            files[key+name+".png"] = try Data(contentsOf:track.folder.appendingPathComponent(name+".png"),options:.alwaysMapped)
                        }
                    }
                }
                if pack.travel {
                    let atlas = TravelAssets(dir)
                    for name in TravelAssets.files {
                        files[prefix+"Assets/Travel/"+name] = try Data(contentsOf:atlas.source(name),options:.alwaysMapped)
                    }
                }
            }
            let tasks = directory.deletingLastPathComponent().appendingPathComponent("Tasks")
            if filter == nil && fm.fileExists(atPath:tasks.path) {
                for (id,profile) in try TaskLibrary(folder:tasks,strict:true).definitions {
                    files["Tasks/"+id+"/task.json"] = try encoder.encode(profile)
                }
            }
            return files
        }
        let previous = try snapshot(baseline), current = try snapshot(root)
        let paths = Set(previous.keys).union(current.keys)
        guard !paths.isEmpty else { throw PackError("未找到可对比的角色。") }
        let changed = paths.filter{previous[$0] != current[$0]}
        for path in changed.sorted() {
            print(previous[path] == nil ? "+" : current[path] == nil ? "-" : "~",path)
        }
        print("changed=\(changed.count) baseline=\(baseline.path)")
    }
}
