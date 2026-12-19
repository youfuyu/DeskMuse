import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main struct Preview {
    static func main() throws {
        let role = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") } ?? "chatgpt"
        let root = URL(fileURLWithPath:"Characters/" + role)
        let size: CGFloat = 224
        let width = 2*size+75
        let screen = CGRect(x:0,y:0,width:width,height:size)
        let origin = CGPoint(x:10,y:0)
        let routes = [Trip.turn,.stroll].map { Route($0,origin:origin,size:size,screen:screen)! }
        let dest = URL(fileURLWithPath:"dist/DeskMuse-walk.gif")
        let count = routes.reduce(0){ $0 + $1.frames.count }
        let file = CGImageDestinationCreateWithURL(dest as CFURL,UTType.gif.identifier as CFString,count,nil)!
        CGImageDestinationSetProperties(file,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        for route in routes {
            var journey = Journey(route,root:root,now:{0})!
            repeat {
                let ctx = CGContext(data:nil,width:Int(width),height:Int(size)+8,bitsPerComponent:8,bytesPerRow:0,
                    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.setFillColor(CGColor(srgbRed:0.935,green:0.953,blue:0.92,alpha:1))
                ctx.fill(CGRect(x:0,y:0,width:width,height:size+8))
                ctx.setFillColor(CGColor(srgbRed:0.64,green:0.72,blue:0.59,alpha:0.22))
                ctx.fillEllipse(in:CGRect(x:journey.frame.x+size/2-36,y:8,width:72,height:6))
                ctx.interpolationQuality = .high
                ctx.draw(journey.picture!,in:CGRect(x:journey.frame.x.rounded(),y:3,width:size,height:size))
                let delay = journey.frame.seconds + (journey.index == route.frames.count-1 ? 0.44:0)
                CGImageDestinationAddImage(file,ctx.makeImage()!,[kCGImagePropertyGIFDictionary:
                    [kCGImagePropertyGIFDelayTime:delay]] as CFDictionary)
            } while journey.advance(at:journey.deadline)
        }
        precondition(CGImageDestinationFinalize(file))
    }
}
