import Testing
import DeskMuseTasks
import Foundation
@testable import DeskMuse

@Test func replacement() {
    var b = Behavior()
    b.send(.userInteraction(.shy),at:0)
    b.send(.userInteraction(.idea),at:2)
    b.update(3.6)
    #expect(b.pose == .idea)
    b.update(5.5)
    #expect(b.pose == .rest)
}
@Test func idleSleep() {
    var b = Behavior()
    b.idleDelay = {60}
    b.dwell = {25}
    b.reset(at:0)
    #expect(b.deadline == 60)
    b.send(.idleTimeout,at:60)
    #expect(b.deadline == 85)
    b.update(85)
    #expect(b.pose == .rest)
    b.update(600)
    #expect(b.pose == .sleeping)
    #expect(b.deadline.isInfinite)
    b.send(.userInteraction(.greet),at:601)
    #expect(b.pose == .greet)
    b.random = false
    b.sleepMinutes = 0
    b.reset(at:602)
    #expect(b.deadline.isInfinite)
}
@Test func conflicts() {
    var b = Behavior()
    var tasks = TaskScenario()
    tasks.send(.start,"a",on:&b,at:0)
    tasks.send(.thinking,"a",on:&b,at:1)
    tasks.send(.start,"a",on:&b,at:1)
    #expect(b.pose == .thinking)
    tasks.send(.start,"b",on:&b,at:2)
    tasks.send(.failure,"a",on:&b,at:3)
    #expect(b.pose == .working)
    b.send(.userInteraction(.happy),at:4)
    tasks.send(.progress,"b",on:&b,at:5)
    #expect(b.pose == .happy)
    b.update(8)
    #expect(b.pose == .working)
    tasks.send(.cancel,"b",on:&b,at:9)
    tasks.send(.success,"b",on:&b,at:10)
    #expect(b.pose == .rest)
}
@Test func screens() {
    let main = CGRect(x:0,y:50,width:1440,height:820)
    let left = CGRect(x:-1200,y:-300,width:1200,height:900)
    let p = CGPoint(x:-550,y:-120)
    #expect(Geometry.fit(p,160,[main,left]) == p)
    #expect(Geometry.fit(p,160,[main]) == Geometry.fit(nil,160,[main]))
    #expect(Geometry.fit(.init(x:1300,y:790),280,[main]) == CGPoint(x:1160,y:590))
}
@Test func assets() throws {
    let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
    let c = try Catalog(root.appendingPathComponent("Characters/chatgpt"))
    #expect(c.pictures.count == c.poses.count)
    #expect(c.styles.count == c.poses.count)
}

@Test func expressionPreferences() {
    let domain = "DeskMuseTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName:domain)!
    defer { prefs.removePersistentDomain(forName:domain) }
    var choices = Expressions()
    choices.base = .idea
    choices.idle = [.sleeping]
    choices.click = [.tea]
    choices.save(prefs)
    var b = Behavior()
    b.expressions = Expressions(prefs)
    b.idleDelay = {60}
    b.dwell = {20}
    b.reset(at:0)
    #expect(b.pose == .idea)
    b.update(60)
    #expect(b.pose == .sleeping && !b.asleep)
    #expect(b.deadline == 80)
    b.update(80)
    #expect(b.pose == .idea)
    #expect(b.expressions.click == [.tea])
    b.send(.userInteraction(.sleeping),at:81)
    b.update(85)
    #expect(b.pose == .idea)
    b.send(.sleep,at:86)
    #expect(b.asleep && b.deadline.isInfinite)
    prefs.set(["unknown"],forKey:"idlePoses")
    #expect(Expressions(prefs).idle == Expressions().idle)
}

@Test func restingIsAwake() {
    var b = Behavior()
    b.reset(at:0)
    #expect(b.pose == .rest && !b.asleep)
    b.send(.userInteraction(.idea),at:2)
    #expect(b.pose == .idea && b.speaking)
    b.update(6)
    #expect(b.pose == .rest && !b.asleep)
    b.update(603)
    #expect(b.asleep && b.pose == .sleeping)
    b.send(.userInteraction(.greet),at:604)
    b.update(610)
    #expect(!b.asleep && b.pose == .rest)
}

@Test func renamedAppPreservesPreferences() {
    let domain = "DeskMuseTests." + UUID().uuidString
    let old = domain + ".previous"
    let prefs = UserDefaults(suiteName:domain)!
    defer {
        prefs.removePersistentDomain(forName:domain)
        prefs.removePersistentDomain(forName:old)
    }
    prefs.setPersistentDomain(["basePose":"sleeping","clickPoses":["happy","idea"],
                               "idlePoses":["tea"],"origin":"{1743, 70}","size":150,
                               "gesture":false,"wander":true,"unrelated":"ignore"],forName:old)
    prefs.set(180,forKey:"size")
    prefs.importPreviousSettings(from:old)
    let expressions = Expressions(prefs)
    #expect(expressions.base == .sleeping && expressions.click == [.happy,.idea])
    #expect(expressions.idle == [.tea])
    #expect(prefs.string(forKey:"origin") == "{1743, 70}")
    #expect(prefs.integer(forKey:"size") == 180)
    #expect(prefs.bool(forKey:"wander") && prefs.object(forKey:"gesture") as? Bool == false)
    #expect(prefs.object(forKey:"unrelated") == nil)
    prefs.removeObject(forKey:"basePose")
    prefs.importPreviousSettings(from:old)
    #expect(prefs.object(forKey:"basePose") == nil)
    #expect(prefs.persistentDomain(forName:old)?["basePose"] as? String == "sleeping")
}

@Test func finishingForegroundTaskImmediatelyHandsOff() {
    for event in [TaskEvent.Action.success, .failure, .cancel] {
        for thinking in [false,true] {
            var b = Behavior()
            var tasks = TaskScenario(mapping:TaskMapping(profiles:["a":TaskProfile(name:"A",working:"tea"),
                          "b":TaskProfile(name:"B",working:"reading",thinking:"idea",success:"confidence")]))
            tasks.send(.start,"b",on:&b,at:0)
            if thinking { tasks.send(.thinking,"b",on:&b,at:1) }
            tasks.send(.start,"a",on:&b,at:2)
            #expect(b.pose == .tea)
            tasks.send(event,"a",on:&b,at:3)
            #expect(b.pose == (thinking ? .idea : .reading))
            #expect(tasks.engine.runs.values.map(\.task) == ["b"] && !b.speaking && !b.canStroll)
            tasks.send(event,"a",on:&b,at:4)
            #expect(b.pose == (thinking ? .idea : .reading))
            tasks.send(.success,"b",on:&b,at:5)
            #expect(b.pose == .confidence && b.speaking)
            tasks.send(.start,"a",run:"next",on:&b,at:6)
            #expect(b.pose == .tea && !b.speaking)
        }
    }
}

@Test func userFeedbackSurvivesHandoff() {
    var b = Behavior()
    var tasks = TaskScenario()
    tasks.send(.start,"a",on:&b,at:0)
    b.send(.userInteraction(.shy),at:1)
    tasks.send(.start,"b",on:&b,at:2)
    tasks.send(.thinking,"b",on:&b,at:3)
    tasks.send(.cancel,"a",on:&b,at:4)
    #expect(b.pose == .shy && b.deadline == 4.5)
    b.update(4.5)
    #expect(b.pose == .thinking && !b.speaking)
}

@Test func nonRepeatingClickIdleAndCancelUserFeedback() {
    var b = Behavior()
    b.expressions.click = [.greet, .happy]
    b.expressions.idle = [.reading, .tea]
    b.idleDelay = { 60 }
    b.dwell = { 20 }
    b.reset(at: 0)

    var prevClick: Pose?
    for _ in 0..<12 {
        let next = b.pickClickPose()
        #expect(next != prevClick)
        prevClick = next
    }

    b.send(.userInteraction(.happy), at: 1)
    #expect(b.pose == .happy && b.speaking)
    b.cancelUserFeedback(at: 1.2)
    #expect(b.pose == .rest && !b.speaking)

    b.reset(at: 0)
    b.update(60)
    let firstIdle = b.pose
    #expect(firstIdle == .reading || firstIdle == .tea)
    b.update(80)
    #expect(b.pose == .rest)
    b.update(140)
    #expect(b.pose != firstIdle && (b.pose == .reading || b.pose == .tea))
}

@Test func launchGuardDetectsVolumeAndTranslocatedPaths() {
    #expect(LaunchGuard.isUninstalledVolumeOrTranslocated("/Volumes/DeskMuse 1.2.1/DeskMuse.app"))
    #expect(LaunchGuard.isUninstalledVolumeOrTranslocated("/private/var/folders/xx/T/AppTranslocation/ABC/d/DeskMuse.app"))
    #expect(!LaunchGuard.isUninstalledVolumeOrTranslocated("/Applications/DeskMuse.app"))
    #expect(!LaunchGuard.isUninstalledVolumeOrTranslocated("/Users/demo/Applications/DeskMuse.app"))
    #expect(LaunchGuard.otherRunningInstance(bundleID: nil, currentPID: 1) == nil)
    #expect(LaunchGuard.otherRunningInstance(bundleID: "", currentPID: 1) == nil)
    #expect(LaunchGuard.reopenNotificationName(bundleID: "io.github.example.App")?.rawValue == "io.github.example.App.reopen")
    #expect(LaunchGuard.reopenNotificationName(bundleID: "") == nil)
}
