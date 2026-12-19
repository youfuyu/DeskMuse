import Foundation
import Testing
@testable import DeskMuse

private let fm = FileManager.default
private let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Characters/chatgpt")
private let fixture = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/Q2/Assets/Animation/idea")

private func samplePose(_ dir:URL) throws {
    try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    try PackFiles.write(PoseInfo(name:"灯泡"),to:dir.appendingPathComponent("pose.json"))
    try fm.copyItem(at:fixture.appendingPathComponent("gesture-0.png"),to:dir.appendingPathComponent("base.png"))
}

private func sampleAction(_ action:Action, in pose:URL, image:String) throws -> URL {
    let folder = pose.appendingPathComponent("Actions/"+action.rawValue)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    let clip = Clip(frames:["0"],milliseconds:[100],priority:2,loops:false,delay:[2,2])
    try PackFiles.write(clip,to:folder.appendingPathComponent("action.json"))
    try fm.copyItem(at:fixture.appendingPathComponent(image+".png"),to:folder.appendingPathComponent("0.png"))
    return folder
}

@Test func sameFrameNameIsLocalToActionAndSurvivesExport() throws {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at:temp) }
    let pose = temp.appendingPathComponent("role/Poses/idea")
    try samplePose(pose)
    let blink = try sampleAction(.blink,in:pose,image:"blink-0")
    let gesture = try sampleAction(.gesture,in:pose,image:"gesture-0")
    let role = CharacterInfo(version:2,id:"demo",name:"Demo",defaultPose:"idea")
    try PackFiles.write(role,to:temp.appendingPathComponent("role/character.json"))
    let store = CharacterStore(builtin:root,home:temp)
    let pack = try store.install(temp.appendingPathComponent("role"))
    let eyes = try #require(pack.animation.layer(for:.idea,action:.blink,frame:"0"))
    let body = try #require(pack.animation.layer(for:.idea,action:.gesture,frame:"0"))
    #expect(eyes !== body)
    #expect(eyes === pack.animation.layer(for:.idea,action:.blink,frame:"0"))
    #expect(pack.animation.layer(for:.idea,action:.accent,frame:"0") == nil)
    let output = temp.appendingPathComponent("copy")
    try store.exportPose(.idea,from:pack,to:output)
    let copy = try PosePackage(output)
    #expect(copy.info.clips == nil && copy.actions.count == 2)
    for dir in [blink,gesture] {
        let path = output.appendingPathComponent("Actions/"+dir.lastPathComponent+"/0.png")
        #expect(fm.contentsEqual(atPath:dir.appendingPathComponent("0.png").path,andPath:path.path))
    }
}

@Test func standaloneActionRejectsMissingBorrowedOrInvalidFrames() throws {
    let pose = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at:pose) }
    try samplePose(pose)
    let blink = try sampleAction(.blink,in:pose,image:"blink-0")
    let gesture = try sampleAction(.gesture,in:pose,image:"gesture-0")
    let file = gesture.appendingPathComponent("action.json")
    let frame = gesture.appendingPathComponent("0.png")
    let valid = try Data(contentsOf:file)
    func rejects(_ expected:String) {
        do {
            _ = try PosePackage(pose)
            Issue.record("不应通过校验 \(expected)")
        } catch { #expect(error.localizedDescription.contains(expected),"\(error.localizedDescription)") }
    }
    try fm.removeItem(at:frame)
    rejects("Actions/gesture/action.json.frames[0]")
    try fm.createSymbolicLink(at:frame,withDestinationURL:blink.appendingPathComponent("0.png"))
    rejects("0.png")
    try fm.removeItem(at:frame)
    try fm.copyItem(at:fixture.appendingPathComponent("gesture-0.png"),to:frame)
    try Data(#"{"overlayz":{}}"#.utf8).write(to:file)
    rejects("overlayz")
    let escaped = Clip(frames:["../blink/0"],milliseconds:[20],priority:1,loops:false,delay:[1,1])
    try PackFiles.write(escaped,to:file)
    rejects("frames[0]")
    try valid.write(to:file)
    let unknown = pose.appendingPathComponent("Actions/gestrue")
    try fm.moveItem(at:gesture,to:unknown)
    rejects("gestrue")
    try fm.moveItem(at:unknown,to:gesture)
    let legacy = try JSONDecoder().decode(Clip.self,from:valid)
    try PackFiles.write(PoseInfo(name:"混用",clips:["blink":legacy]),to:pose.appendingPathComponent("pose.json"))
    rejects("不可同时")
}

@Test func legacyRoleUpgradesOnCopyIncludingNestedEffectsAndTravel() throws {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at:temp) }
    let legacy = temp.appendingPathComponent("source")
    let pose = legacy.appendingPathComponent("Poses/idea")
    try samplePose(pose)
    let gesture = Clip(frames:["hand"],milliseconds:[75],priority:3,loops:false,delay:[2,3],overlays:["hand":"star"])
    let accent = Clip(frames:["star"],milliseconds:[100],priority:2,loops:false,delay:[2,3])
    try PackFiles.write(PoseInfo(name:"旧版",clips:["gesture":gesture,"accent":accent]),to:pose.appendingPathComponent("pose.json"))
    for (src,dst) in [("gesture-0","hand"),("accent-0","star")] {
        try fm.copyItem(at:fixture.appendingPathComponent(src+".png"),to:pose.appendingPathComponent(dst+".png"))
    }
    try PackFiles.write(CharacterInfo(version:1,id:"old",name:"旧版",defaultPose:"idea"),to:legacy.appendingPathComponent("character.json"))
    let travel = legacy.appendingPathComponent("Assets/Travel")
    try fm.createDirectory(at:travel,withIntermediateDirectories:true)
    for path in TravelAssets.files {
        let file = root.appendingPathComponent("Assets/Travel/"+path)
        try fm.copyItem(at:file,to:travel.appendingPathComponent(file.lastPathComponent))
    }
    let store = CharacterStore(builtin:root,home:temp)
    let copied = try store.install(legacy)
    #expect(copied.info.version == 2 && copied.travel)
    #expect(try Catalog(legacy).info.version == 1)
    #expect(!fm.fileExists(atPath:pose.appendingPathComponent("Actions").path))
    let actions = copied.root.appendingPathComponent("Poses/idea/Actions")
    try fm.removeItem(at:actions.appendingPathComponent("accent"))
    let reloaded = try store.load("old")
    #expect(reloaded.animation.layer(for:.idea,action:.gesture,frame:"star") != nil)
    #expect(reloaded.animation.clips[.idea]?[.accent] == nil)
    let route = try #require(Route(.turn,origin:.zero,size:160,screen:CGRect(x:0,y:0,width:300,height:300)))
    #expect(Journey(route,root:legacy,now:{0}) != nil)
    #expect(Journey(route,root:copied.root,now:{0}) != nil)
}

@Test func gestureWithoutOverlaysKeepsIndependentAccent() {
    let gesture = Clip(frames:["0"],milliseconds:[50],priority:3,loops:false,delay:[3,3])
    let accent = Clip(frames:["0"],milliseconds:[90],priority:2,loops:false,delay:[1,1])
    var motion = Motion()
    for time in [0.0,0.09] {
        motion.update(pose:.idea,clips:[.gesture:gesture,.accent:accent],enabled:[.gesture,.accent],at:time)
    }
    #expect(motion.current == .accent && motion.overlayFrame == "0")
}
