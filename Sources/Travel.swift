import Foundation
import ImageIO

// Each route phase owns its frames. Older roles used one flat atlas directory.
struct TravelAssets {
    static let groups = ["turn":6,"left":12,"right":12]
    static let files = groups.keys.sorted().flatMap { group in
        (0..<(groups[group] ?? 0)).map { "\(group)/\(group)-\($0).png" }
    }
    let directory:URL
    let flat:Bool
    init(_ root:URL) {
        let dir = root.appendingPathComponent("Assets/Travel")
        directory = dir
        flat = !Self.groups.keys.contains { FileManager.default.fileExists(atPath:dir.appendingPathComponent($0).path) }
    }
    func source(_ relative:String) -> URL {
        directory.appendingPathComponent(flat ? (relative as NSString).lastPathComponent : relative)
    }
}

// Turnaround order on the atlas: left, left 3/4, front, right 3/4, right, back.
enum Trip { case stroll, turn }

struct TravelFrame: Equatable {
    let name: String
    let x: CGFloat
    let seconds: Double
}

struct Route {
    let origin: CGPoint
    let frames: [TravelFrame]
    static let step = CGFloat(13)/512
    static let fps = 12.0

    init?(_ trip:Trip, origin:CGPoint, size:CGFloat, screen:CGRect) {
        guard size > 0, screen.contains(CGRect(origin:origin,size:CGSize(width:size,height:size))) else { return nil }
        self.origin = origin
        var steps: [TravelFrame] = []
        func turn(_ indices:[Int], _ x:CGFloat) {
            for index in indices {
                steps.append(TravelFrame(name:"turn-\(index)",x:x,seconds:index == 2 ? 0.16 : 0.11))
            }
        }
        switch trip {
        case .turn:
            turn([2,3,4,5,0,1,2],origin.x)
        case .stroll:
            let left = origin.x - screen.minX
            let right = screen.maxX - size - origin.x
            let sign:CGFloat = right > left ? 1 : -1
            let delta = size * Self.step
            // Travel an integral number of half cycles and finish in passing stance.
            let count = min(48,6 * Int(floor(max(left,right)/(delta*6))))
            guard count >= 6 else { return nil }
            let end = origin.x + sign*CGFloat(count)*delta
            func walk(_ direction:CGFloat, from x:CGFloat) {
                let prefix = direction > 0 ? "right" : "left"
                for n in 1...count {
                    let position = x + direction*CGFloat(n)*delta
                    steps.append(TravelFrame(name:"\(prefix)-\((n+3)%12)",x:position,seconds:1/Self.fps))
                }
            }
            turn(sign > 0 ? [2,3,4] : [2,1,0],origin.x)
            walk(sign,from:origin.x)
            turn(sign > 0 ? [4,3,2,1,0] : [0,1,2,3,4],end)
            walk(-sign,from:end)
            turn(sign > 0 ? [0,1,2] : [4,3,2],origin.x)
        }
        frames = steps
    }
}

// Preflight and decode only the current trip. A partial set never starts moving.
struct Journey {
    let route:Route
    let images:[String:CGImage]
    private(set) var index = 0
    private(set) var deadline:Double
    var frame:TravelFrame { route.frames[index] }
    var picture:CGImage? { images[frame.name] }

    init?(_ route:Route, root:URL, now:()->Double) {
        var images:[String:CGImage] = [:]
        let assets = TravelAssets(root)
        for name in Set(route.frames.map(\.name)) {
            guard let group = name.split(separator:"-").first else { return nil }
            let url = assets.source("\(group)/\(name).png")
            guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
                  let img = CGImageSourceCreateImageAtIndex(src,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
                  img.width == 512, img.height == 512,
                  [.first,.last,.premultipliedFirst,.premultipliedLast].contains(img.alphaInfo) else { return nil }
            images[name] = img
        }
        self.route = route
        self.images = images
        deadline = now() + route.frames[0].seconds
    }

    // Delay rather than teleport after a menu tracking session or system sleep.
    mutating func advance(at time:Double) -> Bool {
        guard time >= deadline else { return true }
        guard index + 1 < route.frames.count else { return false }
        index += 1
        deadline = max(deadline,time - 0.01) + frame.seconds
        return true
    }
}
