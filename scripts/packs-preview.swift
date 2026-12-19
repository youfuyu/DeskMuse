import Foundation

extension PackTool {
    static var output:URL {
        URL(fileURLWithPath:ProcessInfo.processInfo.environment["DESKMUSE_WORK"] ?? ".build")
    }

    static func previewAll(_ role:String) throws {
        let pack = try Catalog(root.appendingPathComponent(role))
        let out = output.appendingPathComponent("previews/"+role)
        try fm.createDirectory(at:out,withIntermediateDirectories:true)
        func escape(_ text:String) -> String {
            text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
        }
        var html = """
        <!doctype html><html lang="zh-CN"><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>DeskMuse · \(escape(pack.info.name))</title>
        <style>
        body{background:#f8faf6;color:#254635;max-width:1100px;margin:3rem auto;padding:0 1.5rem;font:16px system-ui}
        section{display:flex;gap:1rem;flex-wrap:wrap;border-bottom:1px solid #dce7dc;padding-bottom:1.4rem}
        figure{margin:0;text-align:center}img{background:#eef3eb;width:min(210px,39vw);border-radius:16px}
        figcaption,small{color:#546e5e;font-weight:400;font-size:14px}
        </style><h1>\(escape(pack.info.name)) · \(pack.poses.count) 个表情</h1>
        """
        var count = 0
        for pose in pack.poses {
            let key = pose.rawValue
            let folder = pack.root.appendingPathComponent("Poses/"+key)
            let package = try PosePackage(folder)
            let dir = out.appendingPathComponent(key)
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            try Data(contentsOf:folder.appendingPathComponent("base.png")).write(to:dir.appendingPathComponent("base.png"),options:.atomic)
            html += """
            <h2>\(escape(package.info.name)) <small>\(key)</small></h2><section>
            <figure><img src="\(key)/base.png" alt="底图"><figcaption>底图</figcaption></figure>
            """
            for action in Action.allCases {
                guard let clip = package.clips[action] else { continue }
                let name = action.rawValue
                try autoreleasepool { try preview(package,action,clip,dir.appendingPathComponent(name+".gif")) }
                count += 1
                html += """
                <figure><img src="\(key)/\(name).gif" alt="\(name)"><figcaption>\(name) · \(clip.milliseconds.reduce(0,+)) ms</figcaption></figure>
                """
            }
            html += "</section>"
        }
        let index = out.appendingPathComponent("index.html")
        try Data((html+"</html>").utf8).write(to:index,options:.atomic)
        print("poses=\(pack.poses.count) actions=\(count)")
        print(index.path)
    }
}
