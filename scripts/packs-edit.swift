import Foundation

extension PackTool {
    static func inspect(_ role:String, _ pose:String, _ selected:String?) throws {
        let dir = root.appendingPathComponent(role)
        let folder = dir.appendingPathComponent("Poses/"+pose)
        let package = try PosePackage(folder)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        struct Track: Encodable {
            let directory:String
            let durationMs:Int
            let config:Clip
            init(_ package:ActionPackage) {
                directory = package.folder.path
                durationMs = package.clip.milliseconds.reduce(0,+)
                config = package.clip
            }
        }
        if let selected {
            guard let action = Action(rawValue:selected), let track = package.actions[action] else {
                throw PackError("找不到 \(pose) 的动作 \(selected)。")
            }
            print(String(decoding:try encoder.encode(Track(track)),as:UTF8.self))
            return
        }
        let pack = try Catalog(dir)
        var refs = [String]()
        let mapping = try TaskLibrary(folder:tasksRoot).mapping(for:pack)
        for (task,profile) in mapping.profiles {
            for stage in TaskProfile.Stage.allCases where pack.resolve(profile.pose(stage)).rawValue == pose {
                refs.append("tasks.\(task).\(stage.rawValue)")
            }
        }
        struct Report: Encodable {
            let character, pose, directory:String
            let isDefault:Bool
            let taskReferences:[String]
            let durationMs:[String:Int]
            let actionDirectories:[String:String]
            let config:PoseInfo
        }
        // Keep the aggregated 0.8 inspect response for existing automation.
        let actions = Dictionary(uniqueKeysWithValues:package.actions.map { ($0.key.rawValue,Track($0.value)) })
        var config = package.info
        config.clips = actions.mapValues(\.config)
        let report = Report(character:role,pose:pose,directory:folder.path,isDefault:pack.info.defaultPose == pose,
            taskReferences:refs.sorted(),durationMs:actions.mapValues(\.durationMs),
            actionDirectories:actions.mapValues(\.directory),config:config)
        print(String(decoding:try encoder.encode(report),as:UTF8.self))
    }

    static func editAction(_ args:[String], replace:Bool) throws {
        let role = try id(args[1]), pose = try id(args[2])
        guard let action = Action(rawValue:args[3]) else { throw PackError(usage) }
        let dir = root.appendingPathComponent(role)
        try PackFiles.check(dir)
        let poses = dir.appendingPathComponent("Poses")
        try PackFiles.check(poses)
        let folder = poses.appendingPathComponent(pose)
        let key = action.rawValue
        let relative = "Actions/"+key
        let destination = folder.appendingPathComponent(relative)
        let original = try PosePackage(folder,excluding:replace ? action : nil)
        let exists = original.actions[action] != nil || fm.fileExists(atPath:destination.path)
        guard exists == replace else {
            throw PackError(replace ? "\(key) 不存在，请使用 add-action。" : "\(key) 已存在，请使用 replace-action。")
        }
        var images = Array(args.dropFirst(4))
        var ms:Int?
        if let i = images.firstIndex(of:"--ms") {
            guard i+1 < images.count, let n = Int(images[i+1]), (1...60000).contains(n) else {
                throw PackError("--ms 需要 1～60000 的整数。")
            }
            ms = n
            images.removeSubrange(i...i+1)
        }
        let staging = root.appendingPathComponent("."+UUID().uuidString)
        defer { try? fm.removeItem(at:staging) }
        let candidate = staging.appendingPathComponent(key)
        let adopt = images.isEmpty
        if adopt {
            guard !replace else { throw PackError("替换动作需要动作目录或 PNG。") }
            // Compatibility with 0.8's add-action command for loose, numbered artwork.
            images = try fm.contentsOfDirectory(atPath:folder.path).compactMap { file -> String? in
                guard file.hasPrefix(key+"-"), file.hasSuffix(".png"),
                      let i = Int(file.dropFirst(key.count+1).dropLast(4)), i >= 0 else { return nil }
                return folder.appendingPathComponent(file).path
            }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        guard !images.isEmpty else { throw PackError("请提供动作目录或 PNG。\n"+usage) }
        let source = URL(fileURLWithPath:images[0])
        if images.count == 1 && source.hasDirectoryPath {
            guard ms == nil else { throw PackError("目录内的 action.json 已指定时长，请省略 --ms。") }
            let package = try ActionPackage(action,folder:source)
            try checkAction(source,clip:package.clip)
            try package.write(to:candidate)
        } else {
            try generateAction(action,images:images,ms:ms,to:candidate)
        }
        let track = try ActionPackage(action,folder:candidate)
        var clips = original.clips
        clips[action] = track.clip
        try PackValidation.composition(clips)
        // Only legacy conversions and loose frame adoption touch the pose root.
        let legacy = !(original.info.clips ?? [:]).isEmpty
        if legacy || adopt {
            let upgraded = staging.appendingPathComponent("pose")
            if legacy {
                try checkFiles(folder,clips:original.clips,extra:Set(adopt ? images.map{URL(fileURLWithPath:$0).lastPathComponent} : []))
                try original.write(to:upgraded)
            } else {
                try fm.copyItem(at:folder,to:upgraded)
                for path in images {
                    try fm.removeItem(at:upgraded.appendingPathComponent(URL(fileURLWithPath:path).lastPathComponent))
                }
            }
            let target = upgraded.appendingPathComponent(relative)
            if replace { try fm.removeItem(at:target) }
            try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
            try fm.moveItem(at:candidate,to:target)
            _ = try PosePackage(upgraded)
            try commit(upgraded,to:folder,role:role,pose:pose)
            return
        }
        if replace {
            try commit(candidate,to:destination,role:role,pose:pose+"/"+relative)
        } else {
            try fm.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true)
            try fm.moveItem(at:candidate,to:destination)
            print("OK",destination.path)
        }
    }

    private static func generateAction(_ action:Action, images:[String], ms:Int?, to folder:URL) throws {
        guard images.count <= 96 else { throw PackError("最多 96 张不同动作帧。") }
        let priority:Int, delay:[Double]
        switch action {
        case .body: priority = 0; delay = [1,1]
        case .blink: priority = 1; delay = [4.2,8.5]
        case .accent: priority = 2; delay = [9,16]
        case .gesture: priority = 3; delay = [12,22]
        }
        let frames = images.indices.map { "\(action.rawValue)-\($0)" }
        let clip = Clip(frames:frames,milliseconds:Array(repeating:ms ?? (action == .blink ? 60 : 100),count:frames.count),
                        priority:priority,loops:action == .body,delay:delay)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        for (path,frame) in zip(images,frames) {
            let source = URL(fileURLWithPath:path)
            _ = try PackFiles.png(source)
            try fm.copyItem(at:source,to:folder.appendingPathComponent(frame+".png"))
        }
        try PackFiles.write(clip,to:folder.appendingPathComponent("action.json"))
    }
}
