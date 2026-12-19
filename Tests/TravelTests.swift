import Testing
import DeskMuseTasks
import Foundation
import CoreGraphics
@testable import DeskMuse

private let display = CGRect(x:-1920,y:-300,width:1920,height:1050)
private let resources = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Characters/chatgpt")

@Test func roundTripOnEitherEdge() throws {
    for size:CGFloat in [100,160,280] {
        for left in [true,false] {
            let start = CGPoint(x:left ? display.minX : display.maxX-size,y:display.minY)
            let route = try #require(Route(.stroll,origin:start,size:size,screen:display))
            var x = start.x
            var count = 0
            for frame in route.frames {
                let delta = frame.x-x
                #expect(frame.x >= display.minX && frame.x+size <= display.maxX)
                if frame.name.hasPrefix("turn") {
                    #expect(delta == 0)
                } else {
                    let positive = left == (count < 48)
                    #expect(frame.name.hasPrefix(positive ? "right-" : "left-"))
                    #expect(delta == (positive ? size : -size)*Route.step)
                    #expect(frame.seconds == 1/12.0)
                    count += 1
                }
                x = frame.x
            }
            #expect(count == 96)
            #expect(x == start.x)
            #expect(route.frames.reduce(0){ $0+$1.seconds } < 10)
        }
    }
}

@Test func shortRouteAndTurn() throws {
    let tiny = CGRect(x:0,y:0,width:160,height:160)
    #expect(Route(.stroll,origin:.zero,size:160,screen:tiny) == nil)
    #expect(Route(.turn,origin:CGPoint(x:-1,y:0),size:160,screen:tiny) == nil)
    let turn = try #require(Route(.turn,origin:.zero,size:160,screen:tiny))
    #expect(turn.frames.allSatisfy { $0.x == 0 })
    #expect(turn.frames.map(\.name) == [2,3,4,5,0,1,2].map { "turn-\($0)" })
    let short = try #require(Route(.stroll,origin:.zero,size:160,screen:CGRect(x:0,y:0,width:190,height:160)))
    #expect(short.frames.filter { $0.name.hasPrefix("right-") }.count == 6)
    #expect(short.frames.allSatisfy { $0.x >= 0 && $0.x <= 30 })
    #expect(short.frames.last?.x == 0)
}

@Test func travelAssetsAndTiming() throws {
    var names = Set<String>()
    for kind in [Trip.turn,.stroll] {
        let route = try #require(Route(kind,origin:display.origin,size:160,screen:display))
        var journey = try #require(Journey(route,root:resources,now:{0}))
        #expect(Journey(route,root:resources.appendingPathComponent("absent"),now:{0}) == nil)
        names.formUnion(journey.images.keys)
        let early = journey.advance(at:0)
        #expect(early && journey.index == 0)
        let delayed = journey.advance(at:12)
        #expect(delayed && journey.index == 1 && journey.deadline > 12)
        while journey.advance(at:journey.deadline) {
            #expect(journey.picture != nil)
        }
        #expect(journey.index == route.frames.count-1)
    }
    #expect(names.count == 30)
}

@Test func automaticWalkEligibility() {
    var model = Behavior()
    model.idleDelay = {60}
    model.dwell = {25}
    model.reset(at:0)
    #expect(model.canStroll)
    model.update(60)
    #expect(!model.canStroll)
    model.update(85)
    #expect(model.canStroll)
    model.send(.userInteraction(.idea),at:86)
    #expect(!model.canStroll)
    var tasks = TaskScenario()
    tasks.send(.start,"job",on:&model,at:92)
    tasks.send(.thinking,"job",on:&model,at:93)
    #expect(!model.canStroll)
    tasks.send(.cancel,"job",on:&model,at:94)
    #expect(model.canStroll)
    model.update(694)
    #expect(model.asleep && !model.canStroll)
}
