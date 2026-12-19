// Author registered transparent cel layers in Q2 canvas coordinates (origin at top left).
import AppKit

struct Eye {
    let rim: [CGPoint]       // trace from outer lash tip across upper lid to inner corner
    let outside, inside: CGPoint
    let bottom: CGFloat
    init(_ xy: [CGFloat], _ x:CGFloat,_ y:CGFloat,_ u:CGFloat,_ v:CGFloat,_ b:CGFloat) {
        rim = stride(from:0,to:xy.count,by:2).map { CGPoint(x:xy[$0], y:xy[$0+1]) }
        outside = CGPoint(x:x,y:y)
        inside = CGPoint(x:u,y:v)
        bottom = b
    }
}

let eyes: [String:[Eye]] = [
    "rest":[Eye([208,141,218,146,230,135,245,131,261,133,276,149],234,166,270,165,174),
            Eye([346,156,336,148,337,141,322,141,308,145,298,159],326,174,300,169,180)],
    "idea":[Eye([205,151,217,152,226,138,239,133,260,131,278,149],235,169,273,164,177),
            Eye([351,139,340,130,331,126,315,128,304,144],333,162,307,160,172)],
    "working":[Eye([217,168,228,171,250,164,277,172,289,190],243,197,283,201,211),
               Eye([364,194,354,190,348,177,327,180,311,197],337,212,313,207,219)],
    "thinking":[Eye([212,146,225,142,231,130,245,122,265,116,284,135],243,158,281,151,163),
                Eye([355,130,346,128,333,113,317,113,310,132],340,145,314,145,156)],
    "annoyed":[Eye([205,158,224,161,232,151,248,155,275,155,285,169],238,180,282,180,192),
               Eye([361,153,350,147,343,143,318,149,309,166],341,177,313,176,188)],
    "confidence":[Eye([204,154,217,156,230,144,245,141,264,144,277,162],232,177,270,177,188)],
    "greet":[Eye([215,149,227,149,235,137,253,134,273,134,284,153],239,167,280,163,177),
             Eye([358,159,347,155,339,142,323,143,311,147,307,164],333,173,308,170,183)],
    "reading":[Eye([212,171,223,174,239,164,253,162,277,166,286,186],235,197,279,202,212),
               Eye([362,202,352,197,348,184,325,184,310,199],332,218,307,212,223)],
    "shy":[Eye([216,145,228,147,244,140,270,143,287,165],239,173,281,179,190),
           Eye([359,187,349,182,348,167,326,166,309,183],332,197,313,194,206)],
    "confused":[Eye([200,180,216,175,222,162,245,154,260,156,270,168],234,193,269,184,196),
                Eye([346,133,336,138,325,126,308,132,298,147],332,161,301,163,177)]
]

func color(_ rgb:Int,_ alpha:CGFloat = 1) -> CGColor {
    CGColor(srgbRed:CGFloat(rgb >> 16)/255,green:CGFloat(rgb >> 8 & 255)/255,blue:CGFloat(rgb & 255)/255,alpha:alpha)
}

func drawLid(_ eye:Eye, _ amount:CGFloat, _ ctx:CGContext) {
    let tip = eye.rim[0]
    let a = eye.outside, b = eye.inside
    let dir:CGFloat = b.x > a.x ? 1 : -1
    let x = (a.x+b.x)/2
    let top = eye.rim.map(\.y).min()!
    let y = (a.y+b.y)/2
    let edge = CGPoint(x:a.x + dir*2, y:a.y - (1-amount)*10)
    let inner = CGPoint(x:b.x, y:b.y - (1-amount)*12)
    let mid = CGPoint(x:x,y:y + 11 - (1-amount)*40)
    ctx.saveGState()
    let lid = CGMutablePath()
    lid.addLines(between:eye.rim)
    if amount == 1 {
        lid.addLine(to:CGPoint(x:b.x+dir*3,y:eye.bottom))
        lid.addQuadCurve(to:CGPoint(x:a.x-dir*2,y:a.y+3),control:CGPoint(x:x,y:eye.bottom+6))
    } else {
        lid.addLine(to:CGPoint(x:inner.x+dir*1.5,y:inner.y))
        lid.addLine(to:inner)
        lid.addQuadCurve(to:edge,control:mid)
    }
    lid.addLine(to:CGPoint(x:a.x-dir*4, y:a.y+1))
    lid.addLine(to:CGPoint(x:tip.x+dir*7, y:tip.y+8))
    lid.closeSubpath()
    ctx.addPath(lid)
    ctx.clip()
    let gradient = CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB)!,
        colors:[color(0xf8d4be),color(0xffe5d9),color(0xffe7db)] as CFArray,locations:[0,0.48,1])!
    ctx.drawLinearGradient(gradient,start:CGPoint(x:x,y:top),end:CGPoint(x:x,y:eye.bottom),options:[.drawsAfterEndLocation])
    // Reconstruct the hair at the outer corner, where the open eyelashes overlap it.
    // Continue the locks behind the outer lash with the neighboring hair tones.
    let hair = CGMutablePath()
    let outer = CGPoint(x:tip.x+dir*10,y:tip.y)
    hair.move(to:CGPoint(x:tip.x-dir*2,y:top))
    hair.addLine(to:CGPoint(x:outer.x-dir*2,y:top))
    hair.addQuadCurve(to:CGPoint(x:a.x-dir*4,y:a.y+3),control:CGPoint(x:outer.x-dir*3,y:tip.y+3))
    hair.addLine(to:CGPoint(x:tip.x-dir*2,y:a.y+4))
    ctx.addPath(hair)
    ctx.clip()
    let strand = CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB)!,
         colors:[color(dir > 0 ? 0xeae6d6 : 0xd9d2c0),color(dir > 0 ? 0xddd3ba : 0x8d826c)] as CFArray,locations:[0,1])!
    ctx.drawLinearGradient(strand,start:tip,end:CGPoint(x:outer.x+dir*1,y:tip.y),options:[.drawsAfterEndLocation,.drawsBeforeStartLocation])
    ctx.restoreGState()

    // Soft lid crease follows the curve of the upper lashes.
    ctx.setStrokeColor(color(0xd48b71,0.55))
    ctx.setLineWidth(1)
    ctx.move(to:CGPoint(x:edge.x+dir*7,y:edge.y-6))
    ctx.addQuadCurve(to:CGPoint(x:b.x-dir*2,y:inner.y-4),control:CGPoint(x:x,y:mid.y-7))
    ctx.strokePath()
    let wing = CGPoint(x:edge.x-dir*11,y:edge.y-6)
    let lash = CGMutablePath()
    lash.move(to:wing)
    lash.addQuadCurve(to:edge,control:CGPoint(x:edge.x-dir*4,y:edge.y-3))
    lash.addQuadCurve(to:inner,control:mid)
    lash.addQuadCurve(to:CGPoint(x:edge.x-dir*4,y:edge.y+2),
                      control:CGPoint(x:mid.x,y:mid.y+10))
    lash.addQuadCurve(to:wing,control:CGPoint(x:wing.x+dir*4,y:wing.y+6))
    ctx.setFillColor(color(0x402318))
    ctx.addPath(lash)
    ctx.fillPath()
    let tuft = CGMutablePath()
    tuft.addLines(between:[CGPoint(x:edge.x,y:edge.y+1),CGPoint(x:edge.x-dir*6,y:edge.y+5),
                           CGPoint(x:edge.x+dir*9,y:edge.y+3)])
    ctx.addPath(tuft)
    ctx.fillPath()
}

let root = URL(fileURLWithPath:".build/artwork/Animation")
func frame(_ pose:String, _ name:String, _ draw:(CGContext)->Void) throws {
    let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:0,
                        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x:0,y:512)
    ctx.scaleBy(x:1,y:-1)
    draw(ctx)
    let dir = root.appendingPathComponent(pose)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    try NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!
        .write(to:dir.appendingPathComponent(name+".png"))
}

for (pose,pair) in eyes {
    for (index,amount) in [CGFloat(0.45),1,0.72].enumerated() {
        try frame(pose,"blink-\(index)") { ctx in pair.forEach { drawLid($0,amount,ctx) } }
    }
}

// Pose-specific accents. Coordinates are local to the same original canvas.
func star(_ ctx: CGContext, x: CGFloat, y: CGFloat, size: CGFloat) {
    guard size > 0.5 else { return }
    ctx.saveGState()
    ctx.translateBy(x:x,y:y)
    ctx.scaleBy(x:size*0.78,y:size)
    ctx.move(to:CGPoint(x:0,y:-1))
    for _ in 0..<4 {
        ctx.addQuadCurve(to:CGPoint(x:1,y:0),control:CGPoint(x:0.1,y:-0.1))
        ctx.rotate(by:.pi/2)
    }
    ctx.setFillColor(color(0xfff5b3))
    ctx.setStrokeColor(color(0xdf921c))
    ctx.setLineWidth(1.8/size)
    ctx.drawPath(using:.fillStroke)
    ctx.restoreGState()
}

let accents = ["idea","happy","working","tea"]
for pose in accents {
    for i in 0..<8 {
        let phase = (CGFloat(i)+0.5)/8
        let strength = sin(phase * .pi)
        try frame(pose,"accent-\(i)") { ctx in
            switch pose {
            case "idea":
                let bulb = CGPoint(x:394,y:104)
                let glow = CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB)!,
                    colors:[color(0xffffec,0.75*strength),color(0xffd037,0.30*strength),color(0xffd037,0)] as CFArray,
                    locations:[0,0.4,1])!
                ctx.drawRadialGradient(glow,startCenter:bulb,startRadius:0,endCenter:bulb,endRadius:67,options:[])
                star(ctx,x:432+phase*12,y:103-phase*19,size:strength*15)
                star(ctx,x:412,y:62-phase*18,size:max(0,sin((phase-0.22)*4))*11)
            case "happy":
                star(ctx,x:88-phase*10,y:107-phase*31,size:strength*17)
                star(ctx,x:417+phase*9,y:143-phase*26,size:strength*18)
                star(ctx,x:400,y:93-phase*19,size:max(0,sin((phase-0.23)*4))*9)
            case "working":
                for n in 0...2 {
                    let pulse = max(0,sin((phase-CGFloat(n)*0.21)*5.6))
                    guard pulse > 0 else { continue }
                    let x = CGFloat(253+n*17)
                    ctx.setLineCap(.round)
                    ctx.setLineWidth(4)
                    ctx.setStrokeColor(color(0xf0a429,pulse))
                    ctx.move(to:CGPoint(x:x,y:277-pulse*3))
                    ctx.addLine(to:CGPoint(x:x+CGFloat(n-1)*6,y:277-pulse*16))
                    ctx.strokePath()
                }
            case "tea":
                for n in 0...1 {
                    let x = CGFloat(299+n*11)
                    let y = 198-phase*24
                    ctx.setLineWidth(3.1)
                    ctx.setLineCap(.round)
                    ctx.setStrokeColor(color(0xfffdf5,0.86*strength))
                    ctx.move(to:CGPoint(x:x,y:y))
                    ctx.addCurve(to:CGPoint(x:x+3,y:y-27),control1:CGPoint(x:x+11,y:y-11),control2:CGPoint(x:x-9,y:y-17))
                    ctx.strokePath()
                }
            default: break
            }
        }
    }
}

struct Cue: Encodable {
    var frames:[String]
    var milliseconds:[Int]
    var priority:Int
    var loops = false
    var delay:[Double]
    var overlays:[String:String]? = nil
}

var clips:[String:[String:Cue]] = [:]
for pose in eyes.keys {
    clips[pose,default:[:]]["blink"] = Cue(frames:["blink-0","blink-1","blink-2","blink-0"],
        milliseconds:[40,76,38,50],priority:1,delay:[4.2,8.5])
}
for pose in accents {
    let tick = pose == "tea" ? 150 : (pose == "working" ? 75 : 90)
    clips[pose,default:[:]]["accent"] = Cue(frames:(0..<8).map { "accent-\($0)" },
        milliseconds:Array(repeating:tick,count:8),priority:2,delay:pose == "tea" ? [2.5,4] : [9,16])
}
// Body cels play independently of the face and accent track. Two bursts
// followed by a short reading pause. Sleep has a slower exhale than inhale.
let run = (0..<8).map { "body-\($0)" }
clips["working",default:[:]]["body"] = Cue(
    frames:run + run + [run[0],run[1],run[2],run[3],run[4],run[7]],
    milliseconds:[115,90,115,95,110,95,110,170, 105,95,110,95,120,100,115,350, 130,100,110,95,120,650],
    priority:0,loops:true,delay:[1,1])
clips["sleeping"] = ["body":Cue(frames:run,
    milliseconds:[650,450,400,450,600,550,550,650],priority:0,loops:true,delay:[1,1])]
// The lamp flashes after the fingertip rises. The two claps have separate sparkles.
func gesture(_ pose:String,_ beat:[Int],_ accents:[Int?]) {
    let frames = beat.indices.map { "gesture-\($0)" }
    var overlays:[String:String] = [:]
    for (frame,index) in zip(frames,accents) {
        if let index { overlays[frame] = "accent-\(index)" }
    }
    clips[pose,default:[:]]["gesture"] = Cue(frames:frames,milliseconds:beat,
        priority:3,delay:[12,22],overlays:overlays)
}
gesture("happy",[60,65,90,55,70,75,60,80,60,80,95,100],
    [nil,0,1,2,4,6,7,0,2,3,5,7])
gesture("idea",[65,75,100,65,55,70,85,95,95,95,100,115],
    [nil,nil,nil,nil,0,1,2,3,4,5,6,7])

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
try encoder.encode(clips).write(to:root.appendingPathComponent("clips.json"))
