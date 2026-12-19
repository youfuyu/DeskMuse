import CoreGraphics
import Foundation
import Testing
@testable import DeskMuse

private func sequence(_ rank: Int = 1, looping: Bool = false) -> Clip {
    Clip(frames:["a","b","c"],milliseconds:[50,100,50],priority:rank,loops:looping,delay:[4,4])
}

@Test func frameTimingAndCompletion() {
    var player = FramePlayer()
    #expect(player.play(sequence(),at:0) == true)
    #expect(player.frame == "a")
    player.advance(to:0.05)
    #expect(player.frame == "b")
    player.pause(at:0.08)
    #expect(player.deadline.isInfinite)
    player.advance(to:20)
    #expect(player.frame == "b")
    player.resume(at:20)
    #expect(abs(player.deadline-20.07) < 0.00001)
    player.advance(to:20.09)
    #expect(player.frame == "c")
    #expect(player.advance(to:20.13) == .completed)
    #expect(player.advance(to:21) == nil)
    #expect(player.frame == nil && player.deadline.isInfinite)
}

@Test func loopAndPriority() {
    var player = FramePlayer()
    #expect(player.play(sequence(2,looping:true),at:0) == true)
    player.advance(to:5000.11)
    #expect(player.frame == "b")
    #expect(!player.play(sequence(1),at:5000.12) == true)
    #expect(player.play(sequence(3),at:5000.14) == true)
    #expect(player.frame == "a")
    #expect(player.advance(to:5001) == .completed)
    let broken = Clip(frames:["missing"],milliseconds:[],priority:10,loops:false,delay:[1,4])
    #expect(!player.play(broken,at:5002) == true)
}

@Test func stateInterruptsMotion() {
    var motion = Motion()
    let clips: [Action:Clip] = [.accent:sequence(2),.blink:sequence()]
    let both = Set(Action.allCases)
    motion.update(pose:.idea,clips:clips,enabled:both,at:0)
    motion.update(pose:.idea,clips:clips,enabled:both,at:0.1)
    #expect(motion.player.frame == "a")
    motion.update(pose:.rest,clips:[.blink:sequence()],enabled:both,at:0.11)
    #expect(motion.player.frame == nil)
    let blink = motion.deadline
    #expect(blink > 1)
    motion.update(pose:.rest,clips:[.blink:sequence()],enabled:both,at:blink)
    #expect(motion.player.frame == "a")
    motion.update(pose:.rest,clips:[.blink:sequence()],enabled:[],at:blink+0.01)
    #expect(motion.deadline.isInfinite && motion.player.frame == nil)
    motion.update(pose:.sleeping,clips:[:],enabled:both,at:blink+10)
    #expect(motion.deadline.isInfinite)
}

// Frozen Q2 artwork tests deliberately use the original registration fixtures.
// New character packages are checked independently with the production reader.
private extension AnimationLibrary {
    convenience init(_ resources:URL) {
        self.init()
        let root = resources.appendingPathComponent("Assets/Animation")
        guard let data = try? Data(contentsOf:root.appendingPathComponent("clips.json")),
              let entries = try? JSONDecoder().decode([String:[String:Clip]].self,from:data) else { return }
        for (id,values) in entries {
            guard let pose = Pose(rawValue:id) else { continue }
            let folder = root.appendingPathComponent(id)
            var actions:[Action:Clip] = [:]
            for (name,clip) in values {
                guard let action = Action(rawValue:name), clip.valid,
                      clip.frames.allSatisfy({ FileManager.default.fileExists(atPath:folder.appendingPathComponent($0+".png").path) }) else { continue }
                actions[action] = clip
            }
            if !actions.isEmpty { replace(pose,folders:actions.mapValues { _ in folder },clips:actions) }
        }
    }
}

private let assetsRoot = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/Q2")

@Test func completeAnimationLibrary() throws {
    let library = AnimationLibrary(assetsRoot)
    for p in Pose.standard {
        let clips = library.clips[p] ?? [:]
        #expect((clips[.blink] != nil) == ![Pose.tea,.happy,.sleeping].contains(p))
        #expect((clips[.accent] != nil) == [Pose.idea,.happy,.tea,.working].contains(p))
        for (action,clip) in clips {
            for name in clip.frames {
                let layer = try #require(library.layer(for:p,action:action,frame:name))
                #expect(layer.width == 512 && layer.height == 512)
                let pixels = try #require(layer.dataProvider?.data)
                let buffer = try #require(CFDataGetBytePtr(pixels))
                let alpha = layer.alphaInfo == .premultipliedFirst || layer.alphaInfo == .first ? 0 : 3
                let offset = layer.bitmapInfo.contains(.byteOrder32Little) ? 3-alpha : alpha
                var count = 0
                var outOfBounds = false
                for y in 0..<512 {
                    for x in 0..<512 where buffer[y*layer.bytesPerRow+x*4+offset] > 0 {
                        count += 1
                        if action == .blink && !(190...375 ~= x && 95...235 ~= y) { outOfBounds = true }
                    }
                }
                #expect(!outOfBounds && count > 0)
            }
        }
    }
}

@Test func missingFramesFallBack() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sub = dir.appendingPathComponent("Assets/Animation")
    try FileManager.default.createDirectory(at:sub,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    try FileManager.default.copyItem(at:assetsRoot.appendingPathComponent("Assets/Animation/clips.json"),
                                      to:sub.appendingPathComponent("clips.json"))
    let library = AnimationLibrary(dir)
    #expect(library.clips.isEmpty)
    #expect(library.layer(for:.rest,action:.blink,frame:"blink-1") == nil)
}

private func raster(_ image: CGImage, _ area: CGRect) throws -> Data {
    let crop = try #require(image.cropping(to:area))
    let ctx = try #require(CGContext(data:nil,width:crop.width,height:crop.height,bitsPerComponent:8,bytesPerRow:0,
        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.draw(crop,in:CGRect(x:0,y:0,width:crop.width,height:crop.height))
    return Data(bytes:ctx.data!,count:ctx.height*ctx.bytesPerRow)
}

@Test func typingAndSleepingRegistration() throws {
    let lib = AnimationLibrary(assetsRoot)
    for pose in Pose.standard {
        let clip = lib.clips[pose]?[.body]
        if pose != .working && pose != .sleeping {
            #expect(clip == nil)
            continue
        }
        let body = try #require(clip)
        let frames = try #require(lib.bodyFrames(for:pose))
        #expect(body.loops && body.valid)
        #expect(Set(body.frames).count == 8)
        #expect(frames.count == body.milliseconds.count)
        let fixed: [CGRect] = pose == .working ? [
            CGRect(x:208,y:110,width:155,height:130), // eye registration for blinking
            CGRect(x:322,y:267,width:58,height:66), // laptop
            CGRect(x:172,y:355,width:205,height:145)
        ] : [
            CGRect(x:152,y:375,width:208,height:129), // feet
            CGRect(x:369,y:313,width:116,height:105) // moon and bow
        ]
        for rect in fixed {
            let pixels = try frames.map { try raster($0,rect) }
            #expect(Set(pixels).count == 1)
        }
        let near = pose == .working ? CGRect(x:254,y:293,width:43,height:38) : CGRect(x:206,y:131,width:150,height:116)
        let far = pose == .working ? CGRect(x:298,y:289,width:15,height:36) : CGRect(x:216,y:286,width:62,height:40)
        for area in [near,far] {
            let changes = try frames.map { try raster($0,area) }
            #expect(Set(changes).count >= 5)
        }
        var player = FramePlayer()
        player.play(body,at:0)
        player.advance(to:body.duration+0.01)
        #expect(player.frame == body.frames.first)
    }
}

@Test func bodyLoopLeavesBlinkAndSleepSchedulingIndependent() throws {
    let lib = AnimationLibrary(assetsRoot)
    var motion = Motion()
    let enabled = Set(Action.allCases)
    let work = try #require(lib.clips[.working])
    motion.update(pose:.working,clips:work,enabled:enabled,at:0)
    motion.update(pose:.working,clips:work,enabled:enabled,at:0.1)
    #expect(motion.player.frame?.hasPrefix("accent-") == true)
    motion.update(pose:.working,clips:work,enabled:enabled,at:1)
    motion.update(pose:.working,clips:work,enabled:enabled,at:motion.deadline)
    #expect(motion.player.frame?.hasPrefix("blink-") == true)
    motion.update(pose:.sleeping,clips:try #require(lib.clips[.sleeping]),enabled:enabled,at:4)
    #expect(motion.deadline.isInfinite && motion.player.frame == nil)
}

@Test func incompleteBodyFallsBackToStill() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sub = dir.appendingPathComponent("Assets/Animation")
    try FileManager.default.createDirectory(at:sub,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let original = assetsRoot.appendingPathComponent("Assets/Animation")
    for name in ["working","clips.json"] {
        try FileManager.default.copyItem(at:original.appendingPathComponent(name),to:sub.appendingPathComponent(name))
    }
    let frame = sub.appendingPathComponent("working/body-3.png")
    try Data().write(to:frame)
    #expect(AnimationLibrary(dir).bodyFrames(for:.working) == nil)
    try FileManager.default.removeItem(at:frame)
    let library = AnimationLibrary(dir)
    #expect(library.clips[.working]?[.body] == nil)
    #expect(library.clips[.working]?[.blink] != nil)
}

@Test func gestureTimingAndEffects() throws {
    let library = AnimationLibrary(assetsRoot)
    for pose in [Pose.happy,.idea] {
        let clips = library.playbackClips(for:pose,gestures:true)
        let clip = try #require(clips[.gesture])
        #expect(clip.duration < 1.2 && !clip.loops)
        #expect(Set(clip.frames).count == 12)
        var motion = Motion()
        let paired: Set<Action> = [.accent,.gesture]
        var elapsedMS = 0
        for (name,ms) in zip(clip.frames,clip.milliseconds) {
            motion.update(pose:pose,clips:clips,enabled:paired,at:Double(elapsedMS)/1000)
            #expect(motion.gestureFrame == name)
            #expect(motion.overlayFrame == clip.overlays?[name])
            if let frame = motion.overlayFrame {
                #expect(library.layer(for:pose,action:.gesture,frame:frame) != nil)
            }
            elapsedMS += ms
        }
        let time = Double(elapsedMS)/1000
        motion.update(pose:pose,clips:clips,enabled:paired,at:time+0.01)
        #expect(motion.gestureFrame == nil && motion.overlayFrame == nil)
        #expect((12...22).contains(motion.deadline-time-0.01))
        motion.update(pose:pose,clips:clips,enabled:paired,at:motion.deadline)
        #expect(motion.gestureFrame == clip.frames.first)
        motion.update(pose:pose,clips:clips,enabled:[.gesture],at:30)
        motion.update(pose:pose,clips:clips,enabled:[.gesture],at:30.45)
        #expect(motion.gestureFrame != nil && motion.overlayFrame == nil)
        motion.update(pose:pose,clips:clips,enabled:[.accent],at:31)
        motion.update(pose:pose,clips:clips,enabled:[.accent],at:31.1)
        #expect(motion.gestureFrame == nil && motion.overlayFrame == "accent-0")
        motion.update(pose:pose,clips:clips,enabled:[],at:32)
        #expect(motion.deadline.isInfinite && motion.overlayFrame == nil)
    }
}

@Test func gestureFootingAndArticulation() throws {
    let lib = AnimationLibrary(assetsRoot)
    for p in [Pose.happy,.idea] {
        let clip = try #require(lib.clips[p]?[.gesture])
        let cels = try clip.frames.map { name in try #require(lib.layer(for:p,action:.gesture,frame:name)) }
        let changes: [CGRect] = p == .happy ?
            [.init(x:220,y:209,width:115,height:75),.init(x:204,y:399,width:53,height:54)] :
            [.init(x:342,y:156,width:75,height:80),.init(x:378,y:50,width:75,height:102)]
        for area in changes + [CGRect(x:279,y:181,width:40,height:22)] {
            let samples = try cels.map { try raster($0,area) }
            #expect(Set(samples).count >= 5)
        }
        for area in [CGRect(x:251,y:455,width:63,height:48),CGRect(x:170,y:42,width:58,height:65)] {
            let samples = try cels.map { try raster($0,area) }
            #expect(Set(samples).count == 1)
        }
        for cel in cels {
            let data = try raster(cel,CGRect(x:0,y:0,width:512,height:512))
            for y in [0,511] {
                #expect((0..<512).allSatisfy { data[(512*y+$0)*4+3] == 0 && data[(512*$0+y)*4+3] == 0 })
            }
        }
    }
}

@Test func gestureDamagePreservesIndependentTracks() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sub = dir.appendingPathComponent("Assets/Animation")
    try FileManager.default.createDirectory(at:sub,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    for name in ["idea","clips.json"] {
        try FileManager.default.copyItem(at:assetsRoot.appendingPathComponent("Assets/Animation/"+name),
            to:sub.appendingPathComponent(name))
    }
    try Data().write(to:sub.appendingPathComponent("idea/gesture-7.png"))
    let lib = AnimationLibrary(dir)
    let clips = lib.playbackClips(for:.idea,gestures:true)
    #expect(clips[.gesture] == nil && clips[.blink] != nil && clips[.accent] != nil)
}
