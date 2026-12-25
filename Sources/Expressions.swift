import Foundation

struct Expressions {
    static let defaultIdle: [Pose] = [.reading, .tea, .thinking, .idea]
    static let defaultClick: [Pose] = [.greet, .happy, .idea, .shy, .confidence, .annoyed]
    var base: Pose = .rest
    var idle: [Pose] = Self.defaultIdle
    var click: [Pose] = Self.defaultClick

    init(_ prefs: UserDefaults? = nil, poses:[Pose] = Pose.standard,
         defaultPose:Pose = .rest, defaultIdle:[Pose]? = nil, defaultClick:[Pose]? = nil, prefix:String = "") {
        func pool(_ key:String, fallback:[Pose]) -> [Pose] {
            let ids = prefs?.stringArray(forKey:prefix+key) ?? []
            let selected = poses.filter { ids.contains($0.rawValue) }
            let defaults = fallback.filter { poses.contains($0) }
            return selected.isEmpty ? (defaults.isEmpty ? [defaultPose] : defaults) : selected
        }
        let saved = prefs?.string(forKey:prefix+"basePose")
        base = poses.first { $0.rawValue == saved } ?? defaultPose
        idle = pool("idlePoses",fallback:defaultIdle ?? Self.defaultIdle)
        click = pool("clickPoses",fallback:defaultClick ?? Self.defaultClick)
    }

    func save(_ prefs:UserDefaults, prefix:String = "") {
        prefs.set(base.rawValue,forKey:prefix+"basePose")
        prefs.set(idle.map(\.rawValue),forKey:prefix+"idlePoses")
        prefs.set(click.map(\.rawValue),forKey:prefix+"clickPoses")
    }
}
