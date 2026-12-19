import Foundation

// Stable semantic names are conveniences. A pack may supply additional identifiers.
struct Pose: Hashable, RawRepresentable {
    let rawValue: String
    init?(rawValue:String) {
        guard !rawValue.isEmpty, rawValue.count <= 64,
              rawValue.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        self.rawValue = rawValue
    }
    static let greet = Pose(rawValue:"greet")!
    static let reading = Pose(rawValue:"reading")!
    static let tea = Pose(rawValue:"tea")!
    static let thinking = Pose(rawValue:"thinking")!
    static let shy = Pose(rawValue:"shy")!
    static let happy = Pose(rawValue:"happy")!
    static let idea = Pose(rawValue:"idea")!
    static let working = Pose(rawValue:"working")!
    static let rest = Pose(rawValue:"rest")!
    static let confidence = Pose(rawValue:"confidence")!
    static let confused = Pose(rawValue:"confused")!
    static let annoyed = Pose(rawValue:"annoyed")!
    static let sleeping = Pose(rawValue:"sleeping")!
    static let standard: [Pose] = [.greet,.reading,.tea,.thinking,.shy,.happy,.idea,.working,.rest,.confidence,.confused,.annoyed,.sleeping]
}

enum PetEvent {
    case sleep
    case userInteraction(Pose), idleTimeout
}
struct Behavior {
    var expressions = Expressions()
    private(set) var asleep = false
    var random = true
    var sleepMinutes = 10
    var idleDelay: () -> Double = { .random(in: 60...120) }
    var dwell: () -> Double = { .random(in: 20...60) }
    var feedback = 3.5
    private(set) var last = 0.0
    private var next = 0.0
    // The task module selects the foreground run. Only its visual state belongs here.
    private(set) var taskPose:Pose?
    private enum Source { case user, result, idle, sleep }
    private var temporary: (pose:Pose, end:Double, source:Source)?
    private var lastIdlePose: Pose?
    private var lastClickPose: Pose?
    private(set) var pose = Pose.rest
    var canStroll: Bool { !asleep && taskPose == nil && temporary == nil && pose != .sleeping && pose != .working }
    var speaking: Bool { temporary?.source == .user || temporary?.source == .result }
    init() { next = idleDelay() }

    mutating func reset(at time: Double, taskPose:Pose? = nil) {
        self.taskPose = taskPose
        last = time
        temporary = nil
        next = time + idleDelay()
        update(time)
    }
    mutating func presentTask(_ active:Pose?, result:Pose? = nil, at time:Double) {
        taskPose = active
        let userActive = temporary.map { $0.source == .user && time < $0.end } ?? false
        if !userActive {
            temporary = nil
            if active == nil {
                last = time
                next = time + idleDelay()
                if let result { temporary = (result,time + feedback,.result) }
            }
        }
        update(time)
    }
    mutating func pickClickPose() -> Pose {
        let candidates = expressions.click
        guard !candidates.isEmpty else { return .greet }
        let distinct = candidates.filter { $0 != lastClickPose && $0 != pose }
        let fallback = candidates.filter { $0 != lastClickPose }
        let chosen = (distinct.isEmpty ? (fallback.isEmpty ? candidates : fallback) : distinct).randomElement() ?? .greet
        lastClickPose = chosen
        return chosen
    }
    mutating func cancelUserFeedback(at time: Double) {
        if temporary?.source == .user {
            temporary = nil
            update(time)
        }
    }
    mutating func send(_ event: PetEvent, at time: Double) {
        switch event {
        case .sleep:
            temporary = (.sleeping, .infinity, .sleep)
        case .userInteraction(let p):
            last = time
            next = time + idleDelay()
            temporary = (p, time + feedback, .user)
        case .idleTimeout: break
        }
        update(time)
    }
    private var sleepAt: Double { sleepMinutes > 0 ? last + Double(sleepMinutes)*60 : .infinity }
    var deadline: Double {
        if asleep { return .infinity }
        if let t = temporary { return speaking ? t.end : min(t.end,sleepAt) }
        if taskPose != nil { return .infinity }
        return min(sleepAt,random ? next : .infinity)
    }
    mutating func update(_ time: Double) {
        asleep = temporary?.end == .infinity
        if let t = temporary, t.end <= time { temporary = nil }
        if let t = temporary, speaking || t.end == .infinity { pose = t.pose; return }
        if let taskPose { pose = taskPose; return }
        if time >= sleepAt { temporary = nil; asleep = true; pose = .sleeping; return }
        if random && time >= next {
            let end = time + dwell()
            let pool = expressions.idle.count > 1 ? expressions.idle.filter { $0 != lastIdlePose } : expressions.idle
            let chosen = pool.randomElement() ?? expressions.base
            lastIdlePose = chosen
            temporary = (chosen,end,.idle)
            next = end + idleDelay()
        }
        pose = temporary?.pose ?? expressions.base
    }
}

struct Geometry {
    static func fit(_ p: CGPoint?, _ size: CGFloat, _ screens: [CGRect]) -> CGPoint {
        guard let main = screens.first else { return p ?? .zero }
        let origin = p ?? CGPoint(x:main.maxX-size-22,y:main.minY+16)
        let rect = CGRect(x:origin.x,y:origin.y,width:size,height:size)
        func area(_ screen:CGRect) -> CGFloat {
            let overlap = screen.intersection(rect)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let s = screens.max(by:{area($0)<area($1)}), area(s)>0 else {
            return CGPoint(x:main.maxX-size-22,y:main.minY+16)
        }
        return CGPoint(x:max(s.minX,min(origin.x,s.maxX-size)),y:max(s.minY,min(origin.y,s.maxY-size)))
    }
}
