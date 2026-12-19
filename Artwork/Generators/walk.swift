// Registered turn views and articulated gait for the Q2 costume.
// All joint coordinates are expressed on the original 512 px artwork.
import AppKit

let source = NSBitmapImageRep(data:try Data(contentsOf:URL(fileURLWithPath:"Artwork/Q2/turnaround.png")))!.cgImage!
precondition(source.width == 1536 && source.height == 1024)
let dest = URL(fileURLWithPath:".build/artwork/Travel")
try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
let canvas = CGRect(x:0,y:0,width:512,height:512)
let views = (0..<6).map { source.cropping(to:CGRect(x:$0%3*512,y:$0/3*512,width:512,height:512))! }
let centers: [CGFloat] = [261,222,229,292,272,224]
let soles: [CGFloat] = [485,487,487,489,489,488]
typealias C = CGFloat
func pt(_ x:C,_ y:C)->CGPoint { CGPoint(x:x,y:y) }
func rgb(_ value:Int, _ a:C = 1)->CGColor {
    CGColor(srgbRed:C(value>>16)/255,green:C(value>>8&255)/255,blue:C(value&255)/255,alpha:a)
}
func path(_ x:C,_ y:C)->CGMutablePath {
    let a = CGMutablePath(); a.move(to:pt(x,y)); return a
}
extension CGMutablePath {
    func l(_ x:C,_ y:C) { addLine(to:pt(x,y)) }
    func q(_ x:C,_ y:C,_ a:C,_ b:C) { addQuadCurve(to:pt(a,b),control:pt(x,y)) }
    func c(_ x:C,_ y:C,_ m:C,_ n:C,_ a:C,_ b:C) {
        addCurve(to:pt(a,b),control1:pt(x,y),control2:pt(m,n))
    }
}
extension CGContext {
    func paint(_ image:CGImage) {
        saveGState()
        translateBy(x:0,y:512); scaleBy(x:1,y:-1)
        draw(image,in:canvas)
        restoreGState()
    }
    func wash(_ p:CGPath,_ colors:[Int],_ start:CGPoint,_ end:CGPoint) {
        saveGState()
        addPath(p); clip()
        let grad = CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB)!,
                              colors:colors.map{rgb($0)} as CFArray,locations:nil)!
        drawLinearGradient(grad,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        restoreGState()
    }
    func line(_ p:CGPath,_ color:Int,_ width:C = 1.2){
        setLineWidth(width); setStrokeColor(rgb(color)); addPath(p); strokePath()
    }
}

func cel(_ name:String,_ body:(CGContext)->Void) throws {
    let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:0,
                        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x:0,y:512); ctx.scaleBy(x:1,y:-1)
    ctx.interpolationQuality = .high
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    body(ctx)
    let data = NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!
    try data.write(to:dest.appendingPathComponent(name+".png"))
}

for index in views.indices {
    try cel("turn-\(index)") { ctx in
        ctx.translateBy(x:256-centers[index],y:492-soles[index])
        ctx.paint(views[index])
    }
}

// The support ankle retreats 13 pixels for every 13 pixels of forward travel.
// The other foot rolls off the toe, clears the floor, then lands heel first.
struct Foot {
    let x, lift, pitch:C
    init(_ x:C,_ lift:C = 0,_ pitch:C = 0) {
        self.x=x; self.lift=lift; self.pitch=pitch * .pi/180
    }
}
let cycle = [Foot(39),Foot(26),Foot(13),Foot(0),Foot(-13),Foot(-26),Foot(-39),
             Foot(-45,19,29),Foot(-34,28,24),Foot(-8,25,14),Foot(18,17,1),Foot(36,8,-10)]

func leg(_ ctx:CGContext, _ foot:Foot, rise:C, far:Bool) {
    let ax = foot.x, ay = 458-foot.lift-(far ? 3:0)
    let hip = pt(-2,330-rise)
    // Equal-length links. The near and far knees articulate in the direction of travel.
    let dx = ax-hip.x, dy = ay-hip.y
    let distance = hypot(dx,dy)
    let bend = sqrt(max(0,67.5*67.5-distance*distance/4))
    let kx = hip.x+dx/2+dy*bend/distance
    let ky = hip.y+dy/2-dx*bend/distance
    let shin = path(hip.x-20,hip.y)
    shin.q(kx-21,ky-17,kx-17,ky)
    shin.c(kx-18,ky+17,ax-14,ay-23,ax-14,ay+7)
    shin.l(ax+14,ay+8)
    shin.c(ax+12,ay-22,kx+14,ky+19,kx+16,ky+4)
    shin.q(kx+21,ky-6,hip.x+20,hip.y)
    ctx.wash(shin,far ? [0xb28670,0xe9cabe,0xffe4d7] : [0xc2957f,0xf9dcd0,0xfff3ec],
             pt(kx-18,ky-35),pt(kx+7,ky+20))
    ctx.line(shin,0x825b49)
    ctx.saveGState()
    ctx.translateBy(x:ax,y:ay); ctx.rotate(by:foot.pitch)
    let shoe = path(-17,0)
    shoe.q(-11,5,5,6); shoe.q(15,0,16,-2)
    shoe.c(27,9,50,8,46,23)
    shoe.q(45,35,12,33)
    shoe.l(1,30); shoe.l(-2,33); shoe.l(-17,32)
    shoe.q(-22,11,-17,0)
    ctx.wash(shoe,far ? [0x495636,0x384527,0x1d281a]:[0x6a7c4d,0x465736,0x263221],pt(0,3),pt(1,32))
    ctx.line(shoe,0x202819,1.6)
    let inset = path(5,7); inset.q(14,4,17,2)
    inset.q(25,9,34,11); inset.q(17,19,5,7)
    ctx.wash(inset,[0xeebfa9,0xfff1e8],pt(5,4),pt(25,13)); ctx.line(inset,0x3c3b28)
    let strap = path(-1,8); strap.q(8,-3,15,-1)
    strap.l(19,2); strap.q(9,5,6,11); strap.closeSubpath()
    ctx.wash(strap,[0x324324,0x75854b],pt(0,6),pt(12,2));ctx.line(strap,0x34341d)
    let button = CGPath(ellipseIn:CGRect(x:-4,y:5,width:10,height:10),transform:nil)
    ctx.wash(button,[0xffeb8e,0xcf862a],pt(1,5),pt(1,14));ctx.line(button,0x734412)
    let sole = path(-18,28); sole.c(1,26,32,34,46,23)
    ctx.line(sole,0x1f2916,1.5)
    ctx.restoreGState()
}

struct Side {
    let index:Int
    var sign:C { index == 0 ? -1:1 }
    var pivot:C { index == 0 ? 263:278 }
    var art:CGImage { views[index] }
    // Only the joint coordinates are local to the facing direction.
    // The actual painting always comes from its own unreflected cell.
    func original(_ ctx:CGContext) {
        ctx.saveGState()
        ctx.scaleBy(x:sign,y:1); ctx.translateBy(x:-pivot,y:0)
        ctx.paint(art)
        ctx.restoreGState()
    }
    func arm(_ ctx:CGContext, angle:C, far:Bool) {
        ctx.saveGState()
        ctx.translateBy(x:far ? 13:0,y:249)
        ctx.rotate(by:angle)
        ctx.translateBy(x:0,y:-249)
        let sleeve = path(-23,243)
        sleeve.q(-17,231,-8,235); sleeve.q(-4,228,4,234)
        sleeve.q(14,228,23,243); sleeve.l(19,251)
        sleeve.q(31,255,22,277); sleeve.l(16,282)
        sleeve.l(25,300); sleeve.q(25,307,16,310)
        sleeve.q(31,318,13,326); sleeve.q(12,348,4,350)
        sleeve.q(-10,354,-15,343)
        sleeve.l(-19,326);sleeve.q(-32,321,-15,310)
        sleeve.q(-28,307,-23,295); sleeve.l(-15,278)
        sleeve.q(-34,266,-21,251);sleeve.closeSubpath()
        ctx.addPath(sleeve);ctx.clip()
        original(ctx)
        if far {
            ctx.setFillColor(rgb(0x4d3022,0.2));ctx.fill(CGRect(x:-30,y:235,width:60,height:120))
        }
        ctx.restoreGState()
    }
    func torso(_ ctx:CGContext) {
        ctx.saveGState()
        // Follow the original hem. The legs sit between skirt and trailing hair.
        let cut = path(-300,0)
        cut.l(230,0); cut.l(230,410); cut.l(62,410)
        if index == 0 {
            cut.l(52,385); cut.q(37,391,35,389)
            cut.l(35,384); cut.q(14,382,1,384)
            cut.l(0,389); cut.q(-22,392,-49,383)
        } else {
            cut.l(46,387); cut.q(30,391,17,389)
            cut.l(17,382); cut.q(-2,380,-13,383)
            cut.l(-13,390); cut.q(-37,390,-54,381)
        }
        cut.l(-68,375); cut.l(-68,310);cut.l(-300,310)
        cut.closeSubpath()
        ctx.addPath(cut);ctx.clip()
        original(ctx)
        ctx.restoreGState()
        // Restore belt and pleated cloth behind the moving sleeve.
        let belt = path(-22,255);belt.l(20,255);belt.l(19,284);belt.l(-19,284)
        ctx.wash(belt,[0x23361a,0x556441,0x37442c],pt(-20,265),pt(20,281))
        let skirt = path(-22,327)
        skirt.l(20,327);skirt.l(22,353);skirt.q(4,355,-21,352)
        ctx.wash(skirt,[0xd0a689,0xffebdf,0xfbe2d3,0xfff1e6],pt(-18,335),pt(18,351))
        for row in [1,0] {
            let top = C(282+row*25)
            let cloth = path(-17,top)
            cloth.q(-2,top+2,16,top)
            cloth.q(20,top+13,32,top+24)
            cloth.c(25,top+23,24,top+32,13,top+29)
            cloth.c(1,top+25,-9,top+35,-17,top+30)
            cloth.q(-24,top+26,-31,top+28)
            cloth.q(-23,top+15,-17,top)
            ctx.wash(cloth,[0xcfa891,0xffe8da,0xfff2e9,0xe7c2aa,0xffeade,0xcfa891,0xfff2e9],
                     pt(-27,top+18),pt(28,top+14))
            ctx.line(cloth,0x996f58,1)
            let fold = path(-14,top+25);fold.q(0,top+28,11,top+26)
            ctx.line(fold,0xfff9ef,1.6)
        }
    }
    func draw(_ ctx:CGContext, index:Int) {
        let phase = C(index)*2 * .pi/12
        let rise = 2.5-3.5*cos(2*phase-0.65)
        let swing = 0.355*cos(phase-0.25)
        ctx.translateBy(x:256,y:0)
        ctx.scaleBy(x:sign,y:1)
        let y = 492-soles[self.index]-rise
        ctx.saveGState()
        ctx.translateBy(x:0,y:y)
        // Trailing curls move behind the skirt, but never in front of the feet.
        ctx.saveGState()
        let curls = path(-260,285)
        curls.l(-50,285);curls.l(-50,365);curls.l(-18,388)
        curls.q(-20,409,-28,412);curls.q(-41,431,-72,425)
        curls.l(-260,430)
        ctx.addPath(curls); ctx.clip()
        original(ctx)
        ctx.restoreGState()
        arm(ctx,angle:-swing*1.19,far:true)
        ctx.restoreGState()
        leg(ctx,cycle[(index+6)%12],rise:rise,far:true)
        leg(ctx,cycle[index],rise:rise,far:false)
        ctx.translateBy(x:0,y:y)
        torso(ctx)
        arm(ctx,angle:swing,far:false)
    }
}
for (name,i) in [("left",0),("right",4)] {
    let side = Side(index:i)
    for step in cycle.indices {
        try cel("\(name)-\(step)") { side.draw($0,index:step) }
    }
}
