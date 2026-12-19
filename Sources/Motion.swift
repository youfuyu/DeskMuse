import Foundation

struct Clip: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case frames,milliseconds,priority,loops,delay,overlays }
    let frames: [String]
    let milliseconds: [Int]
    let priority: Int
    let loops: Bool
    let delay: [Double]
    var overlays: [String:String]? = nil

    var files: Set<String> {
        var names = Set(frames)
        if let overlays { names.formUnion(overlays.values) }
        return names
    }

    var valid: Bool {
        !frames.isEmpty && frames.count == milliseconds.count &&
        milliseconds.allSatisfy { (1...60000).contains($0) } &&
        delay.count == 2 && delay[0] > 0 && delay[1] >= delay[0] && delay[1].isFinite
    }
    var duration: Double { Double(milliseconds.reduce(0,+))/1000 }
}

// A monotonic clock drives all frames. Waking late skips expired frames.
struct FramePlayer {
    private var clip: Clip?
    private var start: Double = 0
    private var pausedAt: Double?
    private(set) var frame: String?
    private(set) var deadline = Double.infinity
    var overlay: String? { frame.flatMap { clip?.overlays?[$0] } }
    var playing: Bool { clip != nil }

    @discardableResult
    mutating func play(_ value: Clip, at time: Double) -> Bool {
        guard value.valid, clip.map({ $0.priority <= value.priority }) ?? true else { return false }
        clip = value
        start = time
        pausedAt = nil
        advance(to:time)
        return true
    }

    mutating func pause(at time:Double) {
        guard playing, pausedAt == nil else { return }
        pausedAt = time
        deadline = .infinity
    }

    mutating func resume(at time:Double) {
        guard let pausedAt else { return }
        start += time-pausedAt
        self.pausedAt = nil
        advance(to:time)
    }

    enum Event { case completed }
    @discardableResult
    mutating func advance(to time:Double) -> Event? {
        guard let clip, pausedAt == nil else { return nil }
        let elapsed = max(0,time-start)
        if !clip.loops && time >= start + clip.duration {
            self = FramePlayer()
            return .completed
        }
        let cycle = clip.loops ? floor(elapsed/clip.duration) : 0
        let origin = start + cycle * clip.duration
        var end = 0
        for (index,ms) in clip.milliseconds.enumerated() {
            end += ms
            let boundary = origin+Double(end)/1000
            if boundary > time {
                frame = clip.frames[index]
                deadline = boundary
                return nil
            }
        }
        // Rounding at a loop seam.
        frame = clip.frames[0]
        deadline = time+Double(clip.milliseconds[0])/1000
        return nil
    }
}

enum Action: String, CaseIterable {
    case blink, accent, body, gesture
}

struct Motion {
    private(set) var player = FramePlayer()
    private(set) var pose: Pose?
    private var enabled = Set<Action>()
    private var due: [Action:Double] = [:]
    private(set) var current: Action?
    var gestureFrame: String? { current == .gesture ? player.frame : nil }
    var overlayFrame: String? {
        if current != .gesture { return player.frame }
        return enabled.contains(.accent) ? player.overlay : nil
    }
    var deadline: Double { min(player.deadline,due.values.min() ?? .infinity) }

    mutating func update(pose:Pose, clips:[Action:Clip], enabled:Set<Action>,
                         at time:Double, restart:Bool = false) {
        if pose != self.pose || self.enabled != enabled || restart {
            self = Motion()
            self.pose = pose
            self.enabled = enabled
            let paired = enabled.contains(.gesture) && clips[.gesture]?.overlays?.isEmpty == false
            for action in enabled where clips[action] != nil {
                switch action {
                case .blink: due[action] = time + Double.random(in:1.2...2.6)
                case .gesture: due[action] = time
                case .accent: if !paired { due[action] = time + 0.08 }
                case .body: break
                }
            }
        }
        func next(_ clip:Clip) -> Double {
            time + Double.random(in:clip.delay[0]...clip.delay[1])
        }
        if player.advance(to:time) == .completed, let old = current, let clip = clips[old] {
            current = nil
            due[old] = next(clip)
        }
        for action in Action.allCases {
            guard let when = due[action], when <= time, let clip = clips[action] else { continue }
            if player.play(clip,at:time) {
                if let old = current, let oldClip = clips[old] { due[old] = next(oldClip) }
                current = action
                due[action] = nil
            } else {
                due[action] = next(clip)
            }
        }
    }
}
