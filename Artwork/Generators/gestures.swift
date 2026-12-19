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

// The eyes, hair ornament, resting leg and hem stay in their original registration.
// The two sleeve joints, palms, lifted knee and the mouth have separate timing.
typealias F = CGFloat
extension CGContext {
    func local(_ x:F,_ y:F,_ rotation:F = 0, _ draw:()->Void) {
        saveGState()
        translateBy(x:x,y:y); rotate(by:rotation)
        draw()
        restoreGState()
    }
    func piece(_ art:CGImage,_ path:CGPath) {
        saveGState(); addPath(path); clip(); sprite(art); restoreGState()
    }
    func base(_ art:CGImage, excluding paths:[CGPath]) {
        saveGState()
        setShouldAntialias(false)
        for path in paths {
            addRect(CGRect(x:0,y:0,width:512,height:512))
            addPath(path); clip(using:.evenOdd)
        }
        sprite(art); restoreGState()
    }
    func ellipse(_ x:F,_ y:F,_ w:F,_ h:F,_ color:CGColor) {
        setFillColor(color);fillEllipse(in:CGRect(x:x-w/2,y:y-h/2,width:w,height:h))
    }
    func halo(_ x:F,_ y:F,_ radius:F,_ color:Int,_ amount:F) {
        let grad = CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB)!,
            colors:[ink(color,amount),ink(color,0)] as CFArray,locations:[0,1])!
        drawRadialGradient(grad,startCenter:p(x,y),startRadius:0,endCenter:p(x,y),endRadius:radius,options:[])
    }
}

func smile(_ c:CGContext,_ happy:Bool, _ openness:F) {
    c.local(happy ? 304:293,193,happy ? -0.15 : -0.02) {
        c.halo(0,0,23,0xffe6dc,0.9)
        let cover = pathAt(-14,-11)
        cover.q(0,-16,14,-12); cover.c(18,-1,9,17,0,15)
        cover.c(-10,15,-17,4,-14,-11)
        c.shade(cover,[0xffe4d9,0xffe8de],p(0,-14),p(0,14))
        let w = happy ? 12+1.7*openness:6+6*openness
        let top = -3-8*openness, low = 3+9*openness
        let lip = pathAt(-w,top)
        lip.q(0,top+2*(1-openness),w,top-0.5)
        lip.c(w+1,1,w*0.64,low,0,low)
        lip.c(-w*0.57,low,-w-1,2,-w,top)
        c.shade(lip,[0x964735,0xed8873,0xffb3a1],p(0,top),p(0,low))
        c.saveGState();c.addPath(lip);c.clip()
        c.ellipse(-1,low*0.84,w*2,low*2.3,ink(0xffb1a0))
        c.halo(0,low,9,0xffd8ca,0.5)
        c.restoreGState()
        c.line(lip,ink(0xba6955,0.86),1.1)
    }
}

func cuff(_ c:CGContext) {
    let lace = pathAt(-16,-3)
    lace.c(-24,-1,-20,9,-13,9)
    lace.q(-7,15,0,11);lace.q(7,15,12,10)
    lace.c(21,10,23,0,16,-3);lace.q(12,-12,6,-7)
    lace.q(0,-11,-6,-7);lace.q(-14,-11,-16,-3)
    c.shade(lace,[0xe5c3ae,0xfff5ef,0xedccba,0xfff5ec,0xe9cabb,0xffefe5,0xd2a88f],
            p(-17,6),p(18,0))
    c.line(lace,ink(0x916b54),1.15)
    let pleat = pathAt(-7,3);pleat.q(-11,7,-12,9)
    pleat.move(to:p(3,3));pleat.q(5,7,3,12)
    c.line(pleat,ink(0xb99179,0.53),1.1)
}

// Solve sleeve length and axis from the elbow and wrist rather than stretching a crop.
func sleeve(_ c:CGContext,_ elbow:Pt,_ wrist:Pt) {
    let h = hypot(wrist.x-elbow.x,wrist.y-elbow.y)
    c.local(elbow.x,elbow.y,atan2(wrist.x-elbow.x,elbow.y-wrist.y)) {
        let cloth = pathAt(-13,-h)
        cloth.c(-15,7-h,-25,12-h,-19,-1)
        cloth.q(-18,11,-8,15);cloth.q(5,21,16,9)
        cloth.c(24,-4,18,-h+9,12,-h)
        cloth.closeSubpath()
        c.shade(cloth,[0xcca086,0xf4d8c9,0xfff3e9,0xffe9dc,0xd2a991],p(-21,-h/2),p(21,-h/2+6))
        c.line(cloth,ink(0x845e4b),1.25)
        let fold = pathAt(-14,1)
        fold.q(-12,9,0,14);fold.q(-11,5,-14,1)
        c.fill(fold,ink(0xdfbca5,0.63))
        let gather = pathAt(-14,-h+7)
        gather.q(-3,-h+8,-8,-h+20);gather.q(-6,-h+14,0,-h+7)
        gather.q(8,-h+16,14,-h+10);gather.l(10,-h+3)
        c.fill(gather,ink(0xc8987c,0.47))
        let light = pathAt(-10,-h+17);light.q(-13,-h+19,-13,-h+24)
        c.line(light,ink(0xfff7ef),2)
    }
}

func palm(_ c:CGContext, far:Bool) {
    let hand = pathAt(-9,1)
    hand.c(-10,-6,-15,-13,-11,-25)
    hand.q(-10,-37,-6,-32)
    hand.q(-4,-42,0,-35)
    hand.q(4,-39,5,-32)
    hand.q(10,-34,10,-27)
    hand.l(10,-17)
    hand.c(11,-20,17,-23,14,-13)
    hand.q(13,-8,9,-3);hand.l(9,2)
    hand.q(0,7,-9,1)
    c.shade(hand,far ? [0xe69979,0xffd9c9,0xffede3,0xe59e80] :
        [0xf0ab8c,0xffe0d1,0xfff4ec,0xf3b399],p(-13,-20),p(14,-21))
    c.line(hand,ink(0xa3543a),1.2)
    for x:F in [-6,0,5] {
        let crease = pathAt(x,x == 0 ? -35 : -32)
        crease.q(x-0.5,-25,x-0.4,-19)
        c.line(crease,ink(0xc66f53),1)
    }
    let thumb = pathAt(10,-17);thumb.q(7,-15,6,-11)
    c.line(thumb,ink(0xd07e60),1.1)
    c.halo(-2,-10,7,0xffae8a,0.26)
}

func cheer(_ c:CGContext,_ art:CGImage,open:F,kick:F,laugh:F) {
    let shoe = pathAt(241,390)
    shoe.q(234,394,235,400);shoe.l(245,420)
    shoe.l(247,422);shoe.q(238,452,220,445)
    shoe.q(208,439,209,395);shoe.closeSubpath()
    let leg = pathAt(209,389)
    leg.l(228,389);leg.q(247,395,263,387)
    leg.q(279,391,292,387);leg.l(296,385)
    leg.l(296,421);leg.l(260,430);leg.l(247,454);leg.l(209,454)
    leg.closeSubpath()
    c.base(art,excluding:[leg])
    c.saveGState(); c.setShouldAntialias(false); c.addPath(leg);c.clip();c.setShouldAntialias(true)
    let hair = pathAt(199,382)
    hair.l(279,380); hair.l(270,401)
    hair.q(250,413,233,412);hair.q(214,421,202,416)
    c.shade(hair,[0x767057,0xada687,0x625e48],p(207,404),p(263,408))
    c.line(hair,ink(0x554b39),1)
    let shin = pathAt(276,378)
    shin.l(311,380);shin.l(312,445);shin.l(260,445);shin.q(266,399,276,378)
    c.shade(shin,[0x8b5e46,0xf2d7cb,0xf8e6dc],p(276,384),p(279,440))
    c.line(shin,ink(0x764a39),1.6)
    let hem = pathAt(200,380)
    hem.l(300,381);hem.l(294,394);hem.q(271,397,262,392)
    hem.q(247,403,236,395);hem.q(217,400,204,387)
    c.shade(hem,[0x825b41,0xf4d7c4],p(230,384),p(230,399))
    c.line(hem,ink(0x80533b),1)
    c.restoreGState()
    // The original hem covers the top edge of the newly bent knee.
    c.saveGState()
    let behind = pathAt(190,370)
    behind.q(212,395,236,392);behind.q(245,393,262,387)
    behind.q(279,394,292,387);behind.l(297,385)
    behind.l(316,464);behind.l(190,464);behind.closeSubpath()
    c.addPath(behind); c.clip()
    c.local(278,398,kick) {
        c.translateBy(x:-278,y:-398)
        let calf = pathAt(265,366)
        calf.l(294,368);calf.c(296,405,292,410,265,417)
        calf.q(240,425,226,414);calf.q(225,397,239,393)
        calf.q(265,389,265,366)
        c.shade(calf,[0x9a705a,0xf2d0be,0xffefe6,0xf8dbcc],p(261,382),p(257,423))
        c.line(calf,ink(0x82523e),1.55)
        c.piece(art,shoe)
    }
    c.restoreGState()
    // Continue the front ruffles and neck ribbon into the gap between the palms.
    let dress = pathAt(249,260)
    dress.l(260,241);dress.l(263,218);dress.l(305,220)
    dress.l(320,254);dress.q(330,270,321,286)
    dress.q(313,297,293,283);dress.l(284,294)
    dress.q(268,304,251,290);dress.closeSubpath()
    c.shade(dress,[0xab785e,0xffe1d0,0xffefe3,0xd7ad93,0xffede3,0xb48b70],p(249,267),p(322,270))
    let chin = pathAt(257,208)
    chin.q(272,199,284,209);chin.l(303,217);chin.l(296,223)
    chin.q(275,219,257,208)
    c.shade(chin,[0xffe7dd,0xffe3d6,0xd08666],p(274,209),p(275,224))
    let edge = pathAt(253,207);edge.q(276,219,301,217)
    c.line(edge,ink(0x95503c),1.35)
    let waist = pathAt(252,278)
    waist.q(283,294,318,279);waist.l(317,287)
    waist.q(294,297,287,295);waist.q(273,302,253,295)
    c.shade(waist,[0x1a2c14,0x435d35,0x263b1e],p(255,282),p(318,282))
    for side:F in [-1,1] {
        c.local(287,237) {
            c.scaleBy(x:side,y:1)
            let tail = pathAt(1,4)
            tail.l(11,33);tail.l(20,26);tail.l(5,2)
            c.shade(tail,[0x182c16,0x426032],p(3,9),p(13,29))
            c.line(tail,ink(0x152510),1)
            let bow = pathAt(0,-2); bow.q(28,-14,18,2)
            bow.q(23,19,1,5);bow.closeSubpath()
            c.shade(bow,[0x455f37,0x203819,0x445f36,0x26371f],p(11,-7),p(14,11))
            c.line(bow,ink(0x192811),1.3)
        }
    }
    c.ellipse(287,237,11,11,ink(0xbf7612));c.ellipse(287,236,8,8,ink(0xffcc43))
    c.ellipse(285,235,3,3,ink(0xfffae2))
    smile(c,true,laugh)
    for side:F in [1,-1] {
        let wrist = p(283+side*(10.5+32*open),244-5*open-3*side)
        let elbow = p(287+side*(18+6*open),277-3*side)
        sleeve(c,elbow,wrist)
        c.local(wrist.x,wrist.y, -0.32 + side*(0.59*open-0.045)) {
            c.scaleBy(x:-side,y:1)
            palm(c,far:side > 0)
            cuff(c)
        }
    }
    for x:F in [253,335] { c.halo(x,x == 253 ? 186:171,18,0xfa846c,0.23*laugh) }
}

func pointer(_ c:CGContext,_ reach:F) {
    // Bend the index at both knuckles. The three tucked fingers curl over the palm.
    let knuckle = p(-5,-25)
    let a = 0.92-0.82*reach, b = 2.38-2.24*reach
    let joint = p(knuckle.x+13*sin(a),knuckle.y-13*cos(a))
    let tip = p(joint.x+12*sin(b),joint.y-12*cos(b))
    let hand = pathAt(-9,1)
    hand.c(-13,-5,-14,-12,-12,-19)
    hand.q(-12,-26,-9,-27)
    hand.l(joint.x-4*cos(a),joint.y-4*sin(a))
    hand.l(tip.x-4*cos(b),tip.y-4*sin(b))
    hand.c(tip.x-4*cos(b)+6*sin(b),tip.y-4*sin(b)-6*cos(b),
           tip.x+4*cos(b)+6*sin(b),tip.y+4*sin(b)-6*cos(b),tip.x+4*cos(b),tip.y+4*sin(b))
    hand.l(joint.x+4*cos(b),joint.y+4*sin(b))
    hand.l(0,-24);hand.q(18,-31,16,-12)
    hand.q(15,-6,9,-2);hand.l(9,2);hand.q(0,6,-9,1)
    c.shade(hand,[0xffc2a4,0xffeee3,0xffe2d2,0xe59a7e],p(-13,-30),p(16,-16))
    c.line(hand,ink(0x98503b),1.35)
    for i in 0...2 {
        let x = F(i)*4, y = F(i)*4
        let finger = pathAt(x+1,y-26)
        finger.q(x+8,y-30,x+9,y-23)
        finger.q(x+9,y-19,x+2,y-15)
        finger.c(x-4,y-14,x-4,y-19,x+1,y-21)
        finger.q(x+5,y-24,x+1,y-26)
        c.shade(finger,[0xffcfb8,0xfff3ea,0xffc6ac],p(x,y-26),p(x+7,y-17))
        c.line(finger,ink(0xad6049),1.05)
    }
    let thumb = pathAt(-12,-10)
    thumb.c(-15,-21,-11,-25,-6,-24)
    thumb.l(1,-23);thumb.q(6,-18,-3,-17)
    thumb.q(1,-13,-2,-9)
    c.shade(thumb,[0xffecdf,0xffdcc9],p(-7,-22),p(-6,-10))
    c.line(thumb,ink(0xad6049),1.15)
}

func inspiration(_ c:CGContext,_ art:CGImage,reach:F,lift:F,light:F) {
    let lamp = pathAt(339,51)
    lamp.q(376,96,369,166);lamp.l(437,160);lamp.l(465,149)
    lamp.l(465,34);lamp.l(345,34);lamp.closeSubpath()
    let arm = pathAt(318,230)
    arm.q(339,201,355,177);arm.l(368,161)
    arm.l(398,161);arm.l(398,228);arm.l(382,231)
    arm.l(362,261);arm.q(338,280,319,274)
    arm.l(318,265);arm.q(310,255,318,230)
    c.base(art,excluding:[arm,lamp])
    // Reconstruct locks behind the bent elbow, stopping at the cheek and ribbon.
    c.saveGState()
    c.setShouldAntialias(false);c.addPath(arm);c.clip();c.setShouldAntialias(true)
    let hair = pathAt(310,215)
    hair.q(350,174,364,169)
    hair.c(354,208,380,215,392,254)
    hair.l(399,296);hair.l(309,279)
    c.shade(hair,[0x514931,0x908971,0xd4ceb6,0x716953,0xeee8d5],p(312,243),p(388,208))
    c.line(hair,ink(0x584933),1.2)
    let curl = pathAt(355,180)
    curl.c(338,210,374,215,385,255)
    curl.c(390,235,342,230,352,207)
    c.shade(curl,[0xaca48a,0xf2edde,0xd8d0b7],p(361,214),p(383,229))
    c.line(curl,ink(0x796c56,0.7),1)
    let tendril = pathAt(355,186)
    tendril.c(336,212,328,220,358,244)
    tendril.c(357,234,340,223,350,218)
    c.shade(tendril,[0x837a61,0xeee9d9,0xbab59a],p(334,210),p(354,209))
    c.line(tendril,ink(0x847c66),1)
    let strand = pathAt(359,193)
    strand.c(356,211,371,216,375,227)
    c.line(strand,ink(0xf6f2e2,0.78),1.4)
    let under = pathAt(306,229)
    under.q(322,222,332,242);under.l(340,261)
    under.q(332,280,311,256)
    c.shade(under,[0xf7d9c9,0xffefe5,0xcca488],p(322,231),p(320,254))
    c.line(under,ink(0x80523c),1.4)
    c.restoreGState()

    let elbow = p(335+5*(1-lift),257+9*(1-lift))
    let angle = 1.11-0.62*lift
    let wrist = p(elbow.x+40*sin(angle),elbow.y-40*cos(angle))
    sleeve(c,elbow,wrist)
    c.local(wrist.x,wrist.y,0.69-0.25*lift) {
        pointer(c,reach)
        cuff(c)
    }
    smile(c,false,0.16+0.84*min(1,reach))
    // A short arc out of the fingertip, then settle on the original bulb.
    if light > 0 {
        let x = 394+(1-light)*12, y = 106+(1-light)*43
        c.local(x,y,(light-1)*0.64) {
            let scale = 0.2+light*0.8
            c.scaleBy(x:scale,y:scale)
            c.translateBy(x:-394,y:-106)
            c.setAlpha(min(1,light*1.4))
            c.piece(art,lamp)
        }
        let gleam = min(1,max(0,(light-0.6)*1.8))
        for (x,y) in [(251,153),(316,149)] {
            c.halo(F(x),F(y),12,0xffef90,0.45*gleam)
            c.ellipse(F(x),F(y),4*gleam,4*gleam,ink(0xfffbe6))
        }
    }
}
let root = URL(fileURLWithPath:".build/artwork")
func generate(_ pose:String, frames:[(F,F,F)], paint:(CGContext,CGImage,F,F,F)->Void) throws {
    let url = root.appendingPathComponent("Expressions/\(pose).png")
    let art = NSBitmapImageRep(data:try Data(contentsOf:url))!.cgImage!
    let dir = root.appendingPathComponent("Animation/\(pose)")
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    for (index,frame) in frames.enumerated() {
        let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:0,
             space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x:0,y:512);ctx.scaleBy(x:1,y:-1)
        ctx.setLineCap(.round);ctx.setLineJoin(.round)
        paint(ctx,art,frame.0,frame.1,frame.2)
        let png = NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!
        try png.write(to:dir.appendingPathComponent("gesture-\(index).png"))
    }
}

try generate("happy",frames:[
    (0.29,-0.04,0.7),(0.78,-0.1,0.42),(1,-0.11,0.36),(0.64,0,0.62),
    (0,0.13,1),(0.12,0.21,1.08),(0.65,0.12,0.8),(0.89,-0.04,0.58),
    (0.55,-0.08,0.7),(0,0.06,1.05),(0.09,0.15,1),(0.03,0.06,0.93)
],paint:cheer)
try generate("idea",frames:[
    (0.28,0.34,0),(0.06,0.12,0),(0,0,0),(0.35,0.48,0),
    (0.88,0.98,0.44),(1,1.17,0.89),(1,1.09,1.13),(1,0.96,1.06),
    (1,0.93,0.95),(1,0.99,0.97),(1,1.025,1.015),(1,1,1)
],paint:inspiration)
