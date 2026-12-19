// Export a compact contact animation. The short gaps are specific to the demo.
import AppKit
import UniformTypeIdentifiers

@main struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let role = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") } ?? "chatgpt"
        let root = URL(fileURLWithPath:"Characters/" + role)
        let art = try Catalog(root)
        let body = CommandLine.arguments.contains("--body")
        let gestures = CommandLine.arguments.contains("--gestures")
        let poses: [Pose] = gestures ? [.happy,.idea] : body ? [.working,.sleeping] : [.rest,.idea,.happy]
        let sets = poses.map { _ in art.animation }
        let side = body || gestures ? 312 : 212
        let panel = PetPanel()
        let canvas = NSView()
        panel.contentView = canvas
        panel.setFrame(CGRect(x:0,y:0,width:poses.count*side,height:side),display:true)
        let views = poses.enumerated().map { i, pose in
            let view = PetView(frame:CGRect(x:i*side,y:0,width:side,height:side))
            canvas.addSubview(view)
            view.wantsLayer = true
            view.image = art.pictures[pose]
            view.displayFrame(nil)
            view.display()
            return view
        }
        let cues: [(Int,Action,Int)] = gestures ?
            [(0,.gesture,150),(1,.gesture,835),(1,.blink,2210)] : body ? [(0,.accent,80),(0,.blink,1780)] : [(0,.blink,400),(1,.accent,890),(1,.blink,1810),(2,.accent,2290),(0,.blink,3370)]
        let duration = gestures ? 2900 : body ? 4300 : 4200
        var times = Set([0,duration])
        if body {
            for (i,p) in poses.enumerated() {
                guard let clip = sets[i].clips[p]?[.body] else { continue }
                var t = 0
                while t < duration {
                    for ms in clip.milliseconds {
                        times.insert(t)
                        t += ms
                    }
                }
            }
        }
        for (i,action,start) in cues {
            times.insert(start)
            var t = start
            for ms in sets[i].clips[poses[i]]?[action]?.milliseconds ?? [] {
                t += ms
                times.insert(t)
            }
        }
        // GIF decoders may stretch sub-20 ms frames.
        var starts = [Int]()
        for t in times.sorted() where t <= duration {
            if t == duration || (t < duration-20 && t-(starts.last ?? -20) >= 20) { starts.append(t) }
        }
        let url = URL(fileURLWithPath:gestures ? "dist/DeskMuse-happy-idea.gif" : body ? "dist/DeskMuse-typing-sleep.gif" : "dist/DeskMuse-preview.gif")
        let file = CGImageDestinationCreateWithURL(url as CFURL,UTType.gif.identifier as CFString,starts.count-1,nil)!
        CGImageDestinationSetProperties(file,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        for (t,end) in zip(starts,starts.dropFirst()) {
            let ctx = CGContext(data:nil,width:poses.count*side,height:side,bitsPerComponent:8,bytesPerRow:0,
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            for (i,p) in poses.enumerated() {
                var player = FramePlayer()
                var playing:Action?
                for (index,action,start) in cues where i == index && t >= start {
                    let time = Double(start)/1000
                    player.advance(to:time)
                    if let clip = sets[i].clips[p]?[action], player.play(clip,at:time) { playing = action }
                }
                player.advance(to:Double(t)/1000+0.0001)
                let view = views[i]
                if body, let clip = sets[i].clips[p]?[.body] {
                    var loop = FramePlayer()
                    loop.play(clip,at:0)
                    loop.advance(to:Double(t)/1000+0.0001)
                    view.showStill(sets[i].layer(for:p,action:.body,frame:loop.frame))
                }
                let moving = player.playing && playing == .gesture
                if gestures {
                    view.showStill(sets[i].layer(for:p,action:playing,frame:moving ? player.frame : nil))
                }
                view.displayFrame(sets[i].layer(for:p,action:playing,frame:moving ? player.overlay : player.frame))
                CATransaction.flush()
                ctx.saveGState()
                ctx.translateBy(x:CGFloat(i*side),y:0)
                ctx.beginTransparencyLayer(auxiliaryInfo:nil)
                view.layer!.render(in:ctx)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
            ctx.setBlendMode(.destinationOver)
            ctx.setFillColor(CGColor(srgbRed:0.935,green:0.953,blue:0.92,alpha:1))
            ctx.fill(CGRect(x:0,y:0,width:side*3,height:side))
            CGImageDestinationAddImage(file,ctx.makeImage()!,[kCGImagePropertyGIFDictionary:
                [kCGImagePropertyGIFDelayTime:Double(end-t)/1000]] as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(file))
    }
}
