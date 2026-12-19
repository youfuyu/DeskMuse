// Generate registered full-body cels for the Q2 illustrations. Coordinates in
// pixels from the upper left. The original transparent art is never overwritten.
import AppKit

typealias Pt = CGPoint
func p(_ x:CGFloat, _ y:CGFloat) -> Pt { Pt(x:x,y:y) }
func ink(_ hex:Int, _ alpha:CGFloat = 1) -> CGColor {
    CGColor(srgbRed:CGFloat(hex>>16)/255, green:CGFloat((hex>>8)&255)/255,
            blue:CGFloat(hex&255)/255,alpha:alpha)
}

func pathAt(_ x:CGFloat,_ y:CGFloat) -> CGMutablePath { let path = CGMutablePath(); path.move(to:p(x,y)); return path }
extension CGMutablePath {
    func l(_ x:CGFloat, _ y:CGFloat) { addLine(to:p(x,y)) }
    func q(_ a:CGFloat,_ b:CGFloat,_ x:CGFloat,_ y:CGFloat) {
        addQuadCurve(to:p(x,y),control:p(a,b))
    }
    func c(_ a:CGFloat,_ b:CGFloat,_ d:CGFloat,_ e:CGFloat,_ x:CGFloat,_ y:CGFloat) {
        addCurve(to:p(x,y),control1:p(a,b),control2:p(d,e))
    }
}

extension CGContext {
    func fill(_ path:CGPath, _ color:CGColor) {
        addPath(path); setFillColor(color); fillPath()
    }
    func line(_ path:CGPath, _ color:CGColor, _ width:CGFloat) {
        addPath(path); setStrokeColor(color); setLineWidth(width); strokePath()
    }
    func shade(_ path:CGPath,_ colors:[Int],_ a:Pt,_ b:Pt) {
        saveGState()
        addPath(path); clip()
        let g = CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB)!,
            colors:colors.map { ink($0) } as CFArray,locations:nil)!
        drawLinearGradient(g,start:a,end:b,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        restoreGState()
    }
    func sprite(_ art:CGImage) {
        saveGState()
        translateBy(x:0,y:512); scaleBy(x:1,y:-1)
        draw(art,in:CGRect(x:0,y:0,width:512,height:512))
        restoreGState()
    }
}

func typing(_ ctx:CGContext, art:CGImage, near:CGFloat, far:CGFloat, key:Int) {
    ctx.sprite(art)
    ctx.saveGState()
    // The foreground display bezel occludes the right side of the far hand.
    let deck = pathAt(237,275)
    deck.l(321,275); deck.l(302.5,331.5); deck.l(240,331.5)
    ctx.addPath(deck); ctx.clip()

    let under = pathAt(250,313)
    under.q(269,303,284,307); under.l(295,309); under.l(309,310)
    under.l(310,327); under.l(252,329)
    ctx.shade(under,[0x77583d,0x94765c,0x514230],p(276,308),p(276,326))
    let keys = pathAt(250,327.8)
    keys.l(312,314.6); keys.l(310,331); keys.l(250,329)
    ctx.shade(keys,[0x6e6259,0xbaa99e,0x6b5f58],p(275,320),p(275,331))
    for row in -1...1 {
        for j in 0...5 {
            let x = CGFloat(253+9*j+3*row)
            let y = 327-(x-253)*0.09+CGFloat(row)*3
            if row == -1 && x < 268 { continue }
            let button = pathAt(x,y)
            button.l(x+6,y+0.35)
            ctx.line(button,ink(0x403a38),2.3)
        }
    }

    // Far palm reaches around the screen. The fingers curl individually.
    let f = far*13
    let cuff = pathAt(285,311)
    cuff.q(288,302,297,301-f*0.36); cuff.q(305,294-f*0.28,317,303-f*0.63)
    cuff.l(309,320); cuff.l(291,323); cuff.closeSubpath()
    ctx.shade(cuff,[0xfff4eb,0xf3d7c6,0xb28c73],p(298,302-f*0.4),p(300,320))
    ctx.line(cuff,ink(0x845644),1.2)
    let back = pathAt(296,311-f*0.4)
    back.c(299,305-f*0.65,306,302-f,314,305-f)
    back.q(323,308-f,319,321-f)
    back.q(319,324-f,315,323-f)
    back.c(314,326-f,311,326-f,310,323-f)
    back.q(308,327-f,305,325-f)
    back.c(302,323-f,296,322-f*0.6,296,311-f*0.4)
    ctx.shade(back,[0xfff0e7,0xffdfcf,0xf1b497],p(309,306-f),p(306,325-f))
    ctx.line(back,ink(0x844533),1.3)
    for n in 0...1 {
        let x = CGFloat(305+5*n)
        let crease = pathAt(x,313-f)
        crease.q(x+3,316-f,x+3.4,324-f)
        ctx.line(crease,ink(0xb86049),1.15)
    }

    // Front wrist follows the palm with less travel. Stagger the three knuckles
    // and hold one fingertip against the key while its neighbors rise.
    let lift = near*14
    let wrist = lift*0.34
    let travel = CGFloat(key)*2.5
    let sleeve = pathAt(242,318)
    sleeve.c(244,308,249,302-wrist,255,304-wrist)
    sleeve.c(260,299-wrist,268,304-wrist,267,310-wrist)
    sleeve.l(259,327); sleeve.q(254,329,250,328)
    sleeve.c(244,328,242,322,242,318)
    ctx.shade(sleeve,[0xfff5ee,0xffe7d8,0xc39c83],p(247,307-wrist),p(262,324))
    ctx.line(sleeve,ink(0xa47e69,0.74),1.15)
    let seam = pathAt(249,307-wrist)
    seam.q(253,302-wrist,256,309-wrist)
    ctx.line(seam,ink(0xd0aa93),1)
    let root = CGFloat(265)+travel
    let first = 329-lift-(key == 1 ? 3:0)
    let second = 328-lift-(key == -1 ? 3:0)
    let third = 326-lift-(key == 1 ? 0:2)
    let thumb = pathAt(263,318-wrist)
    thumb.q(270,313-lift,root+16,316-lift*0.65)
    thumb.c(root+24,320-lift*0.65,root+18,325-lift*0.65,root+11,323-lift*0.65)
    thumb.l(265,325-wrist)
    ctx.shade(thumb,[0xf5c2a2,0xcf896e],p(270,315-lift),p(270,325-wrist))
    ctx.line(thumb,ink(0x884c38),1.1)
    let palm = pathAt(254,319-wrist)
    palm.c(255,310-wrist,root-4,307-lift,root+9,307-lift)
    palm.c(root+21,306-lift,root+28,314-lift,root+30,third-4)
    palm.q(root+32,third+1,root+27,third)
    palm.q(root+25,second+2,root+21,second)
    palm.q(root+18,first+2,root+15,first-1)
    palm.q(root+10,first-6,root+6,323-lift*0.84)
    palm.c(264,330-wrist,253,328-wrist,254,319-wrist)
    ctx.shade(palm,[0xffefe6,0xffe5d7,0xf7c6af,0xdf9278],p(root,308-lift),p(root+5,330-wrist))
    ctx.line(palm,ink(0x804733),1.45)
    for (start,tip,y) in [(9,21,second),(14,27,third),(19,30,third-5)] {
        let crease = pathAt(root+CGFloat(start),317-lift-CGFloat(start-9)*0.7)
        crease.q(root+CGFloat(tip)-2,y-8,root+CGFloat(tip),y)
        ctx.line(crease,ink(0xbb694c),1.3)
    }
    let gleam = pathAt(root+1,311-lift)
    gleam.q(root+5,309-lift,root+9,310-lift)
    ctx.line(gleam,ink(0xfffaf6,0.85),1.6)
    ctx.restoreGState()
}

func sleep(_ ctx:CGContext, art:CGImage, breath:CGFloat, phase:CGFloat) {
    // Back hair, knees, shoes and moon are the fixed contact points. Protect the
    // moon's seam by tracing it separately from the fringe in front of the ear.
    let head = pathAt(75,0)
    head.l(75,172); head.l(141,189); head.l(150,181)
    head.q(189,229,193,224); head.l(199,203)
    head.q(204,217,219,221)
    head.q(219,253,242,260); head.q(267,268,282,279)
    head.q(307,291,340,282); head.l(352,274)
    head.q(367,269,379,278)
    head.c(397,264,403,242,403,220)
    head.c(403,197,421,198,440,215)
    head.l(466,207); head.l(496,0); head.closeSubpath()

    let shoulder = pathAt(207,305)
    shoulder.q(213,288,222,286)
    shoulder.c(228,260,251,258,270,277)
    shoulder.q(286,284,282,306)
    shoulder.q(299,298,304,301)
    shoulder.l(320,307); shoulder.l(308,340)
    shoulder.q(278,339,254,333)
    shoulder.q(234,317,210,313); shoulder.closeSubpath()

    ctx.saveGState()
    let still = CGMutablePath()
    still.addRect(CGRect(x:0,y:0,width:512,height:512))
    still.addPath(head)
    ctx.addPath(still); ctx.clip(using:.evenOdd)
    ctx.sprite(art)
    ctx.restoreGState()

    // Backing slivers revealed as the sleeping head lifts.
    ctx.saveGState()
    ctx.addPath(head); ctx.clip()
    let lining = pathAt(145,181)
    lining.l(178,140); lining.l(318,201); lining.l(403,215)
    lining.q(400,264,379,278); lining.l(354,274)
    lining.l(337,290); lining.l(274,283); lining.l(217,261)
    lining.l(190,227); lining.l(153,189); lining.l(145,190)
    ctx.shade(lining,[0x858365,0xb7b498,0x706d4d],p(185,193),p(189,261))
    let collar = pathAt(240,256)
    collar.l(305,278); collar.l(283,298); collar.l(261,282)
    ctx.fill(collar,ink(0x694b37))
    let pillow = pathAt(283,286)
    pillow.l(348,267); pillow.l(379,278); pillow.l(351,276); pillow.l(329,294)
    ctx.shade(pillow,[0xb48f69,0xf8e5c6],p(319,274),p(319,287))
    ctx.restoreGState()
    // Continue the bow's lower edge into a lock of back hair.
    let lock = pathAt(147,180)
    lock.q(173,215,194,228);lock.l(197,214);lock.l(175,183)
    ctx.shade(lock,[0xe2dcc7,0x77745a],p(154,190),p(192,223))
    let seam = pathAt(210,305)
    seam.q(213,316,244,325); seam.l(252,331); seam.l(271,334)
    seam.l(268,328); seam.l(221,300)
    ctx.fill(seam,ink(0x384630))
    let sleeveBase = pathAt(253,327)
    sleeveBase.l(255,333); sleeveBase.l(288,342); sleeveBase.l(310,340); sleeveBase.l(316,320)
    ctx.fill(sleeveBase,ink(0xe2bfa6))

    func part(_ path:CGPath, at pivot:Pt, turn:CGFloat, rise:CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x:pivot.x,y:pivot.y-rise)
        ctx.rotate(by:turn)
        ctx.translateBy(x:-pivot.x,y:-pivot.y)
        ctx.addPath(path); ctx.clip()
        ctx.sprite(art)
        ctx.restoreGState()
    }
    part(shoulder,at:p(320,319),turn:0.046*breath,rise:0)
    part(head,at:p(394,251),turn:0.021*breath,rise:1.5*breath)

    // A staggered pair of outlined sleep marks floats with the exhale.
    for n in 0...1 {
        let t = (phase+CGFloat(n)*0.5).truncatingRemainder(dividingBy:1)
        let strength = sin(.pi*t)
        let s = 5+8*t
        ctx.saveGState()
        ctx.translateBy(x:110-53*t+5*sin(t*6.28),y:132-90*t)
        ctx.rotate(by:-0.17+0.35*t)
        let mark = pathAt(-s,-s)
        mark.l(s,-s);mark.l(-s,s); mark.l(s,s)
        ctx.setAlpha(min(1,1.4*strength))
        ctx.line(mark,ink(0xfff8e9),s*0.47+4)
        ctx.line(mark,ink(0x45664a),s*0.47)
        ctx.restoreGState()
    }
}

let root = URL(fileURLWithPath:".build/artwork")
for pose in ["working","sleeping"] {
    let src = root.appendingPathComponent("Expressions/\(pose).png")
    let art = NSBitmapImageRep(data:try Data(contentsOf:src))!.cgImage!
    let folder = root.appendingPathComponent("Animation/\(pose)")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let taps: [(CGFloat,CGFloat,Int)] = [
        (0,0.86,-1),(0.52,0.24,-1),(1,0,1),(0.45,0.53,1),
        (0,1,1),(0.38,0.32,1),(0.84,0,-1),(0.2,0.46,-1)
    ]
    for i in 0..<8 {
        let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x:0,y:512)
        ctx.scaleBy(x:1,y:-1)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        if pose == "working" {
            let (a,b,k) = taps[i]
            typing(ctx,art:art,near:a,far:b,key:k)
        } else {
            let phase = CGFloat(i)/8
            sleep(ctx,art:art,breath:(1-cos(phase*2 * .pi))/2,phase:phase)
        }
        let file = folder.appendingPathComponent("body-\(i).png")
        try NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!.write(to:file)
    }
}
