// This tool shares the app's actual schema, loader, frame player and exporter.
import AppKit
import UniformTypeIdentifiers

@main struct PackTool {
    static let fm = FileManager.default
    static let root = URL(fileURLWithPath:"Characters")
    static let usage = """
    scripts/packs list
    scripts/packs list-tasks [character-id]
    scripts/packs add-task task-id "名称" [--working pose] [--thinking pose] [--success pose] [--failure pose]
    scripts/packs replay character-id events.jsonl
    scripts/packs check [--strict] [character-id [pose-id]]
    scripts/packs inspect character-id pose-id [action]
    scripts/packs check-action blink|accent|gesture|body action-folder
    scripts/packs diff [character-id] [--against Characters-directory]
    scripts/packs add-action character-id pose-id action action-folder | [--ms N] frame.png ...
    scripts/packs replace-action character-id pose-id action action-folder | [--ms N] frame.png ...
    scripts/packs preview-all character-id
    scripts/packs new-character character-id "名称" 512.png
    scripts/packs add-pose character-id pose-id "名称" 512.png
    scripts/packs replace-pose character-id pose-id 512.png|pose-folder
    scripts/packs preview character-id pose-id [gesture|blink|accent|body]
    """
    static func main() {
        do { try run(Array(CommandLine.arguments.dropFirst())) }
        catch { FileHandle.standardError.write(Data(("ERROR: "+error.localizedDescription+"\n").utf8)); exit(1) }
    }
    static func id(_ str:String) throws -> String {
        guard Pose(rawValue:str) != nil else { throw PackError("无效 ID：\(str)") }
        return str
    }
    static func run(_ input:[String]) throws {
        guard let cmd = input.first, cmd != "--help" else { print(usage); return }
        var args = input
        let strict = cmd == "stage" || (cmd == "check" && args.contains("--strict"))
        if strict && cmd == "check" { args.removeAll { $0 == "--strict" } }
        switch cmd {
        case "list-tasks" where args.count <= 2:
            return try listTasks(args.count == 2 ? id(args[1]) : CharacterStore.builtinID)
        case "add-task": return try addTask(args)
        case "replay" where args.count == 3: return try replay(id(args[1]),file:URL(fileURLWithPath:args[2]))
        case "inspect" where (3...4).contains(args.count):
            return try inspect(id(args[1]),id(args[2]),args.count == 4 ? args[3] : nil)
        case "check-action" where args.count == 3:
            guard let action = Action(rawValue:args[1]) else { throw PackError(usage) }
            let package = try ActionPackage(action,folder:URL(fileURLWithPath:args[2]))
            try checkAction(package.folder,clip:package.clip)
            print("OK",package.folder.path,action.rawValue,package.clip.frames.count)
            return
        case "add-action","replace-action":
            guard args.count >= 4 else { throw PackError(usage) }
            return try editAction(args,replace:cmd == "replace-action")
        case "preview-all" where args.count == 2: return try previewAll(id(args[1]))
        case "diff": return try diff(Array(args.dropFirst()))
        default: break
        }
        if cmd == "replace-pose" && args.count == 4 {
            let dir = try root.appendingPathComponent(id(args[1]))
            let target = try dir.appendingPathComponent("Poses/"+id(args[2]))
            let source = URL(fileURLWithPath:args[3])
            let previous = try PosePackage(target)
            let stage = root.appendingPathComponent("."+UUID().uuidString)
            defer { try? fm.removeItem(at:stage) }
            if source.hasDirectoryPath {
                let package = try PosePackage(source)
                try package.write(to:stage)
            } else {
                _ = try PackFiles.png(source)
                try fm.createDirectory(at:stage,withIntermediateDirectories:true)
                try fm.copyItem(at:source,to:stage.appendingPathComponent("base.png"))
                var info = previous.info
                info.clips = nil
                try PackFiles.write(info,to:stage.appendingPathComponent("pose.json"))
                _ = try PosePackage(stage)
            }
            try commit(stage,to:target,role:args[1],pose:args[2])
            return
        }
        if cmd == "new-character" || cmd == "add-pose" {
            let character = cmd == "new-character"
            guard args.count == (character ? 4 : 5) else { throw PackError(usage) }
            let role = try id(args[1])
            let pose = character ? "rest" : try id(args[2])
            let name = args[args.count-2]
            let art = URL(fileURLWithPath:args.last!)
            _ = try PackFiles.png(art)
            let dir = root.appendingPathComponent(role)
            if !character {
                let pack = try Catalog(dir)
                guard pack.poses.count < Catalog.maxPoseCount else {
                    throw PackError("每个角色最多 \(Catalog.maxPoseCount) 个表情。")
                }
            }
            let target = character ? dir : dir.appendingPathComponent("Poses/"+pose)
            guard !fm.fileExists(atPath:target.path) else { throw PackError("已存在：\(target.path)") }
            let temp = root.appendingPathComponent("."+UUID().uuidString)
            defer { try? fm.removeItem(at:temp) }
            let folder = character ? temp.appendingPathComponent("Poses/rest") : temp
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            try fm.copyItem(at:art,to:folder.appendingPathComponent("base.png"))
            try PackFiles.write(PoseInfo(name:character ? "休息":name,line:"",offset:0),to:folder.appendingPathComponent("pose.json"))
            if character {
                let info = CharacterInfo(version:2,id:role,name:name,defaultPose:"rest",order:["rest"],tasks:[:])
                try PackFiles.write(info,to:temp.appendingPathComponent("character.json"))
                _ = try Catalog(temp)
            } else { _ = try PosePackage(temp) }
            try fm.moveItem(at:temp,to:target)
            print(target.path)
            return
        }
        if cmd == "preview" && (3...4).contains(args.count) {
            let url = try root.appendingPathComponent(id(args[1])+"/Poses/"+id(args[2]))
            let pose = try PosePackage(url)
            let action = args.count == 4 ? Action(rawValue:args[3]) : [Action.gesture,.body,.accent,.blink].first { pose.clips[$0] != nil }
            guard let action, let clip = pose.clips[action] else { throw PackError("这个表情没有指定的动作。") }
            let out = output.appendingPathComponent("\(args[1])-\(args[2])-\(action.rawValue).gif")
            try preview(pose,action,clip,out)
            print(out.path)
            return
        }
        if cmd == "check" && args.count == 3 {
            let folder = try root.appendingPathComponent(id(args[1])+"/Poses/"+id(args[2]))
            let pose = try PosePackage(folder)
            if strict { try checkFiles(folder,clips:pose.clips) }
            print("OK",folder.path,pose.clips.keys.map(\.rawValue).sorted())
            return
        }
        let stage = cmd == "stage" && args.count == 2
        guard stage || (cmd == "list" && args.count == 1) || (cmd == "check" && args.count <= 2) else { throw PackError(usage) }
        let dirs = !stage && args.count == 2 ? [try root.appendingPathComponent(id(args[1]))] : try PackFiles.folders(root)
        guard !dirs.isEmpty else { throw PackError("找不到角色。") }
        let store = CharacterStore(builtin:root.appendingPathComponent(CharacterStore.builtinID),home:root)
        if stage && !dirs.contains(where:{$0.lastPathComponent == CharacterStore.builtinID}) { throw PackError("缺少默认角色。") }
        let tasks = try TaskLibrary(folder:tasksRoot,strict:strict)
        var poses = Set<String>()
        for dir in dirs {
            do {
                let pack = try Catalog(dir)
                guard pack.info.id == dir.lastPathComponent else { throw PackError("目录名与角色 ID 不一致。") }
                poses.formUnion(pack.styles.keys)
                if strict { try checkFiles(pack) }
                if pack.travel && !stage {
                    let atlas = TravelAssets(dir)
                    for name in TravelAssets.files {
                        _ = try PackFiles.png(atlas.source(name))
                    }
                }
                if stage {
                    try store.exportCharacter(pack,to:URL(fileURLWithPath:args[1]).appendingPathComponent(pack.info.id))
                }
                print("OK",pack.info.id,pack.info.name,"poses=\(pack.poses.count) travel=\(pack.travel) tasks=\(tasks.mapping(for:pack).profiles.keys.sorted())")
                if cmd == "list" {
                    for pose in pack.poses {
                        let clips = pack.animation.clips[pose] ?? [:]
                        print("  ",pose.rawValue,pack.styles[pose.rawValue]!.name,clips.map {"\($0.key.rawValue):\($0.value.frames.count)"}.sorted().joined(separator:" "))
                    }
                }
            } catch { throw PackError("\(dir.lastPathComponent) · \(error.localizedDescription)") }
        }
        if stage || args.count == 1 { try tasks.checkReferences(in:poses) }
        if stage {
            let dest = URL(fileURLWithPath:args[1]).deletingLastPathComponent().appendingPathComponent("Tasks")
            try fm.createDirectory(at:dest,withIntermediateDirectories:true)
            for (id,definition) in tasks.definitions {
                let folder = dest.appendingPathComponent(id)
                try fm.createDirectory(at:folder,withIntermediateDirectories:false)
                try PackFiles.write(definition,to:folder.appendingPathComponent("task.json"))
            }
        }
    }
    static func commit(_ stage:URL, to target:URL, role:String, pose:String) throws {
        let backup = URL(fileURLWithPath:".build/pack-backups").appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(role).appendingPathComponent(pose)
        try fm.createDirectory(at:backup.deletingLastPathComponent(),withIntermediateDirectories:true)
        try fm.moveItem(at:target,to:backup)
        do { try fm.moveItem(at:stage,to:target) }
        catch { try fm.moveItem(at:backup,to:target); throw error }
        print("OK",target.path,"backup",backup.path)
    }

    static func preview(_ pose:PosePackage,_ action:Action,_ clip:Clip,_ out:URL) throws {
        try fm.createDirectory(at:out.deletingLastPathComponent(),withIntermediateDirectories:true)
        guard let track = pose.actions[action] else { throw PackError("找不到动作目录。") }
        let count = clip.frames.count + (clip.loops ? 0 : 1)
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL,UTType.gif.identifier as CFString,count,nil) else {
            throw PackError("无法创建 \(out.path)。")
        }
        CGImageDestinationSetProperties(dest,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        for index in 0..<count {
            let ctx = CGContext(data:nil,width:320,height:320,bitsPerComponent:8,bytesPerRow:0,
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            let rect = CGRect(x:0,y:0,width:320,height:320)
            ctx.setFillColor(CGColor(srgbRed:0.935,green:0.953,blue:0.92,alpha:1));ctx.fill(rect)
            var layers = ["base"]
            var ms = 700 // Non-looping actions return to the still pose between replays.
            if index < clip.frames.count {
                let name = clip.frames[index]
                layers = action == .blink || action == .accent ? ["base",name] : [name]
                if let overlay = clip.overlays?[name] { layers.append(overlay) }
                ms = clip.milliseconds[index]
            }
            for layer in layers {
                let dir = layer == "base" ? pose.folder : track.folder
                ctx.draw(try PackFiles.png(dir.appendingPathComponent(layer+".png")),in:rect)
            }
            CGImageDestinationAddImage(dest,ctx.makeImage()!,[kCGImagePropertyGIFDictionary:
                [kCGImagePropertyGIFDelayTime:Double(ms)/1000]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw PackError("无法写入预览图。") }
    }
}
