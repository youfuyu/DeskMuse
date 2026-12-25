import Foundation

// Codable normally ignores misspelled keys. Check the same CodingKeys used by
// the decoder before it discards anything, including explicit nulls.
enum PackValidation {
    private typealias Object = [String:Any]

    private static func fields<Key: CodingKey & CaseIterable>(_ keys:Key.Type, in value:Any, at prefix:String) throws {
        guard let object = value as? Object else { return } // Type errors come from JSONDecoder.
        let allowed = keys.allCases.map(\.stringValue)
        for key in object.keys.sorted() {
            guard allowed.contains(key) else {
                throw PackError("\(prefix)\(key) 未知字段，请改用 \(allowed.joined(separator:"、"))。")
            }
            if object[key] is NSNull { throw PackError("\(prefix)\(key) 不能为 null，可选字段请直接省略。") }
        }
    }

    static func decode<T:Decodable>(_ type:T.Type, from data:Data) throws -> T {
        let raw = try JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed)
        if type == CharacterInfo.self {
            try fields(CharacterInfo.CodingKeys.self,in:raw,at:"")
            if let tasks = (raw as? Object)?["tasks"] as? Object {
                for (id,task) in tasks.sorted(by:{$0.key < $1.key}) {
                    try fields(TaskProfile.CodingKeys.self,in:task,at:"tasks.\(id).")
                }
            }
        } else if type == TaskProfile.self {
            try fields(TaskProfile.CodingKeys.self,in:raw,at:"")
        } else if type == Clip.self {
            try fields(Clip.CodingKeys.self,in:raw,at:"")
        } else if type == PoseInfo.self {
            try fields(PoseInfo.CodingKeys.self,in:raw,at:"")
            if let clips = (raw as? Object)?["clips"] as? Object {
                for (id,clip) in clips.sorted(by:{$0.key < $1.key}) {
                    guard Action(rawValue:id) != nil else {
                        throw PackError("clips.\(id) 未知动作，请改用 \(Action.allCases.map(\.rawValue).joined(separator:"、"))。")
                    }
                    try fields(Clip.CodingKeys.self,in:clip,at:"clips.\(id).")
                }
            }
        }
        func path(_ context:DecodingError.Context, _ extra:[CodingKey] = []) -> String {
            (context.codingPath + extra).reduce("") { result,key in
                if let i = key.intValue { return result + "[\(i)]" }
                return result + (result.isEmpty ? "" : ".") + key.stringValue
            }
        }
        do { return try JSONDecoder().decode(type,from:data) }
        catch DecodingError.keyNotFound(let key,let ctx) { throw PackError("\(path(ctx,[key])) 请补充必填字段。") }
        catch DecodingError.typeMismatch(let expected,let ctx) { throw PackError("\(path(ctx)) 请使用 \(expected) 类型。") }
        catch DecodingError.valueNotFound(let expected,let ctx) { throw PackError("\(path(ctx)) 请填写 \(expected) 值。") }
        catch DecodingError.dataCorrupted(let ctx) { throw PackError("\(path(ctx)) 数据无效，\(ctx.debugDescription)") }
    }

    static func character(_ info:CharacterInfo, poses:Set<String>) throws {
        guard (1...2).contains(info.version) else { throw PackError("version 仅支持 1 或 2。") }
        guard Pose(rawValue:info.id) != nil else { throw PackError("id 请使用 1～64 位小写字母、数字、- 或 _。") }
        try name(info.name)
        func reference(_ id:String, _ field:String) throws {
            guard poses.contains(id) else { throw PackError("\(field) 引用了不存在的表情 \(id)，请检查 Poses 目录。") }
        }
        try reference(info.defaultPose,"defaultPose")
        func list(_ values:[String]?, field:String, nonEmpty:Bool = false) throws {
            guard let values else { return }
            if nonEmpty && values.isEmpty { throw PackError("\(field) 至少需要一个表情。") }
            var seen = Set<String>()
            for (index,id) in values.enumerated() {
                try reference(id,"\(field)[\(index)]")
                guard seen.insert(id).inserted else { throw PackError("\(field)[\(index)] 请删除重复的 \(id)。") }
            }
        }
        try list(info.order,field:"order")
        try list(info.idle,field:"idle",nonEmpty:true)
        try list(info.click,field:"click",nonEmpty:true)
        for (id,task) in (info.tasks ?? [:]).sorted(by:{$0.key < $1.key}) {
            guard Pose(rawValue:id) != nil else { throw PackError("tasks.\(id) 请使用有效任务 ID。") }
            guard !task.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                throw PackError("tasks.\(id).name 请填写任务名。")
            }
            for phase in TaskProfile.Stage.allCases {
                if let value = task.mapping(phase).explicit { try reference(value,"tasks.\(id).\(phase.rawValue)") }
            }
        }
    }

    private static func name(_ value:String) throws {
        guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, value.unicodeScalars.count <= 32 else {
            throw PackError("name 请填写 1～32 个字符的名称。")
        }
    }

    static func pose(_ info:PoseInfo) throws {
        try name(info.name)
        guard abs(info.offset ?? 0) <= 128 else { throw PackError("offset 需在 -128～128 之间。") }
    }

    static func composition(_ actions:[Action:Clip], legacy:Bool = false) throws {
        guard actions[.body] == nil || actions[.gesture] == nil else {
            throw PackError("clips.body 与 clips.gesture 只能保留一个。")
        }
        // A shared v1 PNG is a single file. In v2, equal names belong to different directories.
        let files = actions.values.map(\.files)
        let count = legacy ? Set(files.flatMap { $0 }).count : files.reduce(0) { $0 + $1.count }
        guard count <= 96 else { throw PackError("每个表情最多 96 张动作帧。") }
    }

    static func action(_ action:Action, clip:Clip, folder:URL, path:String) throws {
        var files = [String:String]()
        func add(_ frame:String, at path:String) throws {
            guard Pose(rawValue:frame) != nil, frame != "base" else {
                throw PackError("\(path) 无效帧名 \(frame)，请使用非 base 的 ID，省略 .png。")
            }
            if files[frame] == nil { files[frame] = path }
        }
        guard (1...256).contains(clip.frames.count) else { throw PackError("\(path).frames 需要 1～256 拍。") }
        guard clip.frames.count == clip.milliseconds.count else {
            throw PackError("\(path).milliseconds 需要与 frames 一一对应，共 \(clip.frames.count) 个时长。")
        }
        if let i = clip.milliseconds.firstIndex(where:{ !(1...60000).contains($0) }) {
            throw PackError("\(path).milliseconds[\(i)] 请输入 1～60000 毫秒。")
        }
        guard clip.loops == (action == .body) else { throw PackError("\(path).loops 请设为 \(action == .body)。") }
        guard clip.delay.count == 2, clip.delay[0] >= 0.1, clip.delay[1] >= clip.delay[0], clip.delay[1].isFinite else {
            throw PackError("\(path).delay 请填写 [最小秒数, 最大秒数]，下限为 0.1。")
        }
        for (i,frame) in clip.frames.enumerated() { try add(frame,at:"\(path).frames[\(i)]") }
        if let overlays = clip.overlays {
            guard action == .gesture else { throw PackError("\(path).overlays 只能配置在 gesture 中。") }
            for (key,value) in overlays.sorted(by:{$0.key < $1.key}) {
                let field = "\(path).overlays.\(key)"
                guard clip.frames.contains(key) else { throw PackError("\(field) 请使用 frames 中的帧名。") }
                try add(value,at:field)
            }
        }
        guard files.count <= 96 else { throw PackError("\(path) 最多 96 张动作帧。") }
        for (frame,path) in files.sorted(by:{$0.key < $1.key}) {
            do { _ = try PackFiles.png(folder.appendingPathComponent(frame+".png")) }
            catch { throw PackError("\(path) 请检查 \(frame).png，\(error.localizedDescription)") }
        }
    }
}
