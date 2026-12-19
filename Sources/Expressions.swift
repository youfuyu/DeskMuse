import Foundation

struct Expressions {
    var base: Pose = .rest
    var idle: [Pose] = [.reading, .tea, .thinking, .idea]
    var click: [Pose] = [.greet, .happy, .idea, .shy, .confidence, .annoyed]

    init(_ prefs: UserDefaults? = nil, poses:[Pose] = Pose.standard,
         defaultPose:Pose = .rest, prefix:String = "") {
        func pool(_ key:String, fallback:[Pose]) -> [Pose] {
            let ids = prefs?.stringArray(forKey:prefix+key) ?? []
            let selected = poses.filter { ids.contains($0.rawValue) }
            let defaults = fallback.filter { poses.contains($0) }
            return selected.isEmpty ? (defaults.isEmpty ? [defaultPose] : defaults) : selected
        }
        let saved = prefs?.string(forKey:prefix+"basePose")
        base = poses.first { $0.rawValue == saved } ?? defaultPose
        idle = pool("idlePoses",fallback:idle)
        click = pool("clickPoses",fallback:click)
    }

    func save(_ prefs:UserDefaults, prefix:String = "") {
        prefs.set(base.rawValue,forKey:prefix+"basePose")
        prefs.set(idle.map(\.rawValue),forKey:prefix+"idlePoses")
        prefs.set(click.map(\.rawValue),forKey:prefix+"clickPoses")
    }
}
