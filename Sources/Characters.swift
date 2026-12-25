import AppKit

struct PackError: LocalizedError {
    let message:String
    init(_ message:String) { self.message = message }
    var errorDescription:String? { message }
}

struct CharacterInfo: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case version,id,name,defaultPose,order,idle,click,tasks }
    var version:Int
    let id, name, defaultPose:String
    var order:[String]?
    var idle:[String]?
    var click:[String]?
    var tasks:[String:TaskProfile]?
}

struct PoseInfo: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case name,line,offset,clips }
    let name:String
    var line:String?
    var offset:CGFloat?
    var clips:[String:Clip]?
}

// A pack is data only. File references are local identifiers, never arbitrary paths.
enum PackFiles {
    static func check(_ url:URL) throws {
        let props = try url.resourceValues(forKeys:[.isSymbolicLinkKey,.fileSizeKey,.isRegularFileKey,.isDirectoryKey])
        guard props.isSymbolicLink != true, props.isRegularFile == true || props.isDirectory == true,
              (props.fileSize ?? 0) <= 8*1024*1024 else {
            throw PackError("文件过大或不是普通文件：\(url.lastPathComponent)")
        }
    }
    static func read<T:Decodable>(_ url:URL) throws -> T {
        do {
            try check(url)
            return try PackValidation.decode(T.self,from:Data(contentsOf:url))
        } catch let error as PackError {
            throw PackError("\(url.path) · \(error.message)")
        } catch {
            let reason = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
            throw PackError("\(url.path) 请检查文件及 JSON 格式，\(reason)")
        }
    }
    static func write<T:Encodable>(_ value:T, to url:URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(value).write(to:url,options:.atomic)
    }
    static func png(_ url:URL) throws -> CGImage {
        try check(url)
        guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
              CGImageSourceGetType(src) as String? == "public.png",
              let properties = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              properties[kCGImagePropertyPixelWidth] as? Int == 512,
              properties[kCGImagePropertyPixelHeight] as? Int == 512,
              let image = CGImageSourceCreateImageAtIndex(src,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
              [.first,.last,.premultipliedFirst,.premultipliedLast].contains(image.alphaInfo)
        else { throw PackError("\(url.lastPathComponent) 需要是 512 × 512 且带透明通道的 PNG。") }
        return image
    }
    static func folders(_ url:URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath:url.path) else { return [] }
        try check(url)
        return try FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:[.isDirectoryKey],options:.skipsHiddenFiles)
            .filter { $0.hasDirectoryPath }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

struct PosePackage {
    let folder:URL
    let info:PoseInfo
    let image:NSImage
    let actions:[Action:ActionPackage]
    var clips:[Action:Clip] { actions.mapValues(\.clip) }

    init(_ folder:URL, excluding:Action? = nil) throws {
        self.folder = folder
        try PackFiles.check(folder)
        let file = folder.appendingPathComponent("pose.json")
        info = try PackFiles.read(file)
        do { try PackValidation.pose(info) }
        catch { throw PackError("\(file.path) · \(error.localizedDescription)") }
        actions = try ActionPackage.load(in:folder,legacy:info.clips ?? [:],excluding:excluding)
        image = NSImage(cgImage:try PackFiles.png(folder.appendingPathComponent("base.png")),size:NSSize(width:512,height:512))
    }

    // Export only declared resources. An old flat pose is upgraded on the copy.
    func write(to dir:URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        var metadata = info
        metadata.clips = nil
        try PackFiles.write(metadata,to:dir.appendingPathComponent("pose.json"))
        try fm.copyItem(at:folder.appendingPathComponent("base.png"),to:dir.appendingPathComponent("base.png"))
        for (action,package) in actions {
            try package.write(to:dir.appendingPathComponent("Actions/"+action.rawValue))
        }
        _ = try PosePackage(dir)
    }
}

struct Catalog {
    static let maxPoseCount = 128
    struct Style: Codable { let name, line:String; let offset: CGFloat }
    let root:URL
    let info:CharacterInfo
    let animation:AnimationLibrary
    let fallback:Pose
    let travel:Bool
    private(set) var styles:[String:Style] = [:]
    private(set) var pictures:[Pose:NSImage] = [:]
    private(set) var files:[Pose:URL] = [:]
    private(set) var poses:[Pose] = []
    private(set) var replaced = Set<Pose>()
    var prefix:String { info.id == CharacterStore.builtinID ? "" : "character.\(info.id)." }
    func resolve(_ pose:Pose) -> Pose { pictures[pose] == nil ? fallback : pose }
    func choices(_ prefs:UserDefaults? = nil) -> Expressions {
        Expressions(
            prefs,
            poses:poses,
            defaultPose:fallback,
            defaultIdle:info.idle?.compactMap(Pose.init(rawValue:)),
            defaultClick:info.click?.compactMap(Pose.init(rawValue:)),
            prefix:prefix
        )
    }

    init(_ root:URL, overrides:URL? = nil) throws {
        try PackFiles.check(root)
        self.root = root
        let metadata:CharacterInfo = try PackFiles.read(root.appendingPathComponent("character.json"))
        guard let base = Pose(rawValue:metadata.defaultPose) else { throw PackError("character.json · defaultPose 请使用有效表情 ID。") }
        info = metadata
        fallback = base
        animation = AnimationLibrary()
        travel = try Self.hasTravel(root)
        try loadFolders(root.appendingPathComponent("Poses"),override:false)
        do { try PackValidation.character(metadata,poses:Set(styles.keys)) }
        catch { throw PackError("\(root.path)/character.json · \(error.localizedDescription)") }
        if let overrides { try loadFolders(overrides,override:true) }
        var remaining = Set(pictures.keys)
        for id in metadata.order ?? [] {
            if let pose = Pose(rawValue:id), remaining.remove(pose) != nil { poses.append(pose) }
        }
        poses += remaining.sorted { $0.rawValue < $1.rawValue }
    }

    private mutating func loadFolders(_ directory:URL,override:Bool) throws {
        let folders = try PackFiles.folders(directory)
        guard folders.count <= Self.maxPoseCount else { throw PackError("表情目录超过 \(Self.maxPoseCount) 个。") }
        for folder in folders {
            let id = folder.lastPathComponent
            guard let pose = Pose(rawValue:id) else { throw PackError("表情目录名无效：\(id)") }
            let package:PosePackage
            do { package = try PosePackage(folder) }
            catch { throw PackError("\(id) · \(error.localizedDescription)") }
            let style = package.info
            styles[id] = Style(name:style.name,line:style.line ?? "",offset:style.offset ?? 0)
            pictures[pose] = package.image
            files[pose] = folder.appendingPathComponent("base.png")
            animation.replace(pose,folders:package.actions.mapValues(\.folder),clips:package.clips)
            if override { replaced.insert(pose) }
        }
    }

    private static func hasTravel(_ root:URL) throws -> Bool {
        let assets = root.appendingPathComponent("Assets")
        let dir = assets.appendingPathComponent("Travel")
        guard FileManager.default.fileExists(atPath:dir.path) else { return false }
        try PackFiles.check(assets)
        try PackFiles.check(dir)
        let atlas = TravelAssets(root)
        if !atlas.flat {
            for group in TravelAssets.groups.keys { try PackFiles.check(dir.appendingPathComponent(group)) }
        }
        for name in TravelAssets.files {
            let file = atlas.source(name)
            guard FileManager.default.fileExists(atPath:file.path) else { throw PackError("Assets/Travel 请补充 \(name)。") }
            try PackFiles.check(file)
        }
        return true
    }
}
