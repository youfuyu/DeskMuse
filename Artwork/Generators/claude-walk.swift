// Registered turn views and articulated Victorian long-skirt gait for Claude V2.
// Reads Artwork/Claude/turnaround.png (1536x1024, 3x2 aligned 512x512 views)
// and outputs all 30 frames into .build/artwork/claude/Travel/{turn,left,right}/.
import AppKit
import CoreGraphics
import Foundation

typealias C = CGFloat
func pt(_ x: C, _ y: C) -> CGPoint { CGPoint(x: x, y: y) }
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ value: Int, _ a: C = 1) -> CGColor {
    CGColor(
        srgbRed: C((value >> 16) & 255) / 255,
        green: C((value >> 8) & 255) / 255,
        blue: C(value & 255) / 255,
        alpha: a
    )
}

func path(_ x: C, _ y: C) -> CGMutablePath {
    let a = CGMutablePath()
    a.move(to: pt(x, y))
    return a
}

extension CGMutablePath {
    func l(_ x: C, _ y: C) { addLine(to: pt(x, y)) }
    func q(_ x: C, _ y: C, _ a: C, _ b: C) { addQuadCurve(to: pt(a, b), control: pt(x, y)) }
    func c(_ x: C, _ y: C, _ m: C, _ n: C, _ a: C, _ b: C) {
        addCurve(to: pt(a, b), control1: pt(x, y), control2: pt(m, n))
    }
}

extension CGContext {
    func paint(_ image: CGImage) {
        saveGState()
        translateBy(x: 0, y: 512)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(x: 0, y: 0, width: 512, height: 512))
        restoreGState()
    }
    func wash(_ p: CGPath, _ colors: [Int], _ start: CGPoint, _ end: CGPoint) {
        saveGState()
        addPath(p)
        clip()
        let grad = CGGradient(colorsSpace: srgb, colors: colors.map { rgb($0) } as CFArray, locations: nil)!
        drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        restoreGState()
    }
    func line(_ p: CGPath, _ color: Int, _ width: C = 1.2) {
        setLineWidth(width)
        setStrokeColor(rgb(color))
        addPath(p)
        strokePath()
    }
}

let sourceURL = URL(fileURLWithPath: "Artwork/Claude/turnaround.png")
let source = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(sourceURL as CFURL, nil)!, 0, nil)!
precondition(source.width == 1536 && source.height == 1024)

let destRoot = URL(fileURLWithPath: ".build/artwork/claude/Travel")
for group in ["turn", "left", "right"] {
    try FileManager.default.createDirectory(at: destRoot.appendingPathComponent(group), withIntermediateDirectories: true)
}

// Views are already centered (boot sole at x=256, y=492) in Artwork/Claude/turnaround.png
let views = (0..<6).map { source.cropping(to: CGRect(x: ($0 % 3) * 512, y: ($0 / 3) * 512, width: 512, height: 512))! }

func saveCel(_ group: String, _ name: String, _ body: (CGContext) -> Void) throws {
    let ctx = CGContext(
        data: nil, width: 512, height: 512,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: srgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.translateBy(x: 0, y: 512)
    ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .high
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    body(ctx)
    let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try data.write(to: destRoot.appendingPathComponent("\(group)/\(name).png"))
}

// 1. Export all 6 turnaround views (turn-0..5)
for idx in views.indices {
    try saveCel("turn", "turn-\(idx)") { ctx in
        ctx.paint(views[idx])
    }
}

// 2. Anti-slip gait matching DeskMuse Sources/Travel.swift (Route.step = 13/512 per frame).
//    The planted boot retreats exactly 13 px per frame while the window advances 13 px.
struct Foot {
    let x, lift, pitch: C
    init(_ x: C, _ lift: C = 0, _ pitch: C = 0) {
        self.x = x
        self.lift = lift
        self.pitch = pitch * .pi / 180
    }
}

let cycle = [
    Foot(39), Foot(26), Foot(13), Foot(0), Foot(-13), Foot(-26), Foot(-39),
    Foot(-44, 17, 26), Foot(-33, 24, 21), Foot(-8, 22, 12), Foot(18, 14, 1), Foot(36, 6, -9)
]

// Draw Claude's brown Victorian lace-up ankle boot & lower leg emerging gracefully beneath the long skirt hem (y ~ 438).
// Local coordinates face RIGHT (+x is forward, y=492 is sole baseline).
func drawBootLeg(_ ctx: CGContext, _ foot: Foot, rise: C, far: Bool) {
    let ax = foot.x
    let ay = 463.0 - foot.lift - (far ? 2.5 : 0)
    let hip = pt(-2, 378 - rise)

    // Upper calf/ankle shaft tucked inside the long skirt hem
    let dx = ax - hip.x, dy = ay - hip.y
    let dist = hypot(dx, dy)
    let bend = sqrt(max(0, 48.0 * 48.0 - dist * dist / 4.0))
    let kx = hip.x + dx / 2 + dy * bend / max(1, dist)
    let ky = hip.y + dy / 2 - dx * bend / max(1, dist)

    let leg = path(hip.x - 13, hip.y)
    leg.q(kx - 13, ky, ax - 11, ay + 2)
    leg.l(ax + 11, ay + 2)
    leg.q(kx + 12, ky, hip.x + 13, hip.y)
    leg.closeSubpath()
    ctx.wash(
        leg,
        far ? [0x8E6B5B, 0xC9A798, 0xDFC4B7] : [0xA9816E, 0xEED0C2, 0xFFE9DE],
        pt(kx - 14, ky - 20), pt(kx + 10, ky + 15)
    )
    ctx.line(leg, 0x6E4838, 1.1)

    // Articulated Victorian brown leather lace-up ankle boot (sole bottom at ay + 29 = 492 when lift == 0!)
    ctx.saveGState()
    ctx.translateBy(x: ax, y: ay)
    ctx.rotate(by: foot.pitch)

    // Boot shaft + vamp + low square block heel
    let boot = path(-12, -14)
    boot.l(12, -14)                // ankle collar top
    boot.l(13, 3)                  // front shin
    boot.c(20, 10, 34, 13, 33, 22) // rounded toe box
    boot.q(32, 29, 12, 29)         // front sole
    boot.l(2, 26)                  // arch cutout
    boot.l(0, 29)                  // square block heel front
    boot.l(-13, 29)                // heel bottom
    boot.l(-14, 10)                // heel counter
    boot.closeSubpath()

    ctx.wash(
        boot,
        far ? [0x613C2A, 0x482B1E, 0x2F1B12] : [0x8D5A3D, 0x693F2A, 0x44271A],
        pt(-10, -10), pt(22, 29)
    )
    ctx.line(boot, 0x311B12, 1.5)

    // Subtle ankle cuff fold
    let cuff = path(-12, -11); cuff.q(0, -9, 12, -11)
    ctx.line(cuff, far ? 0x3D2317 : 0x523020, 1.1)

    // Delicate criss-cross front boot laces (3 eyelets)
    for row in 0..<3 {
        let ly = -6.0 + C(row) * 5.2
        let lace = path(5, ly); lace.l(13, ly + 1.5)
        ctx.line(lace, far ? 0x361E14 : 0x462619, 1.1)
    }

    // Dark leather sole & heel rim
    let sole = path(-13, 27); sole.l(0, 27); sole.l(3, 24); sole.q(18, 28, 32, 24)
    ctx.line(sole, 0x28150E, 1.6)

    // Soft warm leather toe highlight
    if !far {
        let gleam = path(16, 14); gleam.q(24, 15, 28, 19)
        ctx.line(gleam, 0xB98463, 1.4)
    }

    ctx.restoreGState()
}

struct ClaudeSide {
    let index: Int // 0 = left profile (facing -x), 4 = right profile (facing +x)
    var sign: C { index == 0 ? -1 : 1 }
    // Pivot x of shoulder/body center on the 512px canvas (measured on measure_profiles.png):
    // Left profile (turn-0): center x=256, shoulder/sleeve axis x=269 (13px behind center -> local x = -13)
    // Right profile (turn-4): center x=256, shoulder/sleeve axis x=243 (13px behind center -> local x = -13)
    var art: CGImage { views[index] }

    // Paint the unreflected view transformed into local facing-right coordinates (center at x=0)
    func original(_ ctx: CGContext) {
        ctx.saveGState()
        ctx.scaleBy(x: sign, y: 1)
        ctx.translateBy(x: -256, y: 0)
        ctx.paint(art)
        ctx.restoreGState()
    }

    // Articulated ivory gathered sleeve + hand clipped cleanly from her own unreflected side view!
    // In local facing-right coords, sleeve sits around x = -30..+6, y = 246..354, shoulder pivot at (-13, 252).
    func arm(_ ctx: CGContext, angle: C, far: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: far ? 4 : -13, y: 252)
        ctx.rotate(by: angle)
        ctx.translateBy(x: 13, y: -252)
        let sleeve = path(-29, 248)
        sleeve.l(4, 248)
        sleeve.l(4, 308)
        sleeve.l(2, 324)
        sleeve.q(4, 344, -6, 353)
        sleeve.q(-19, 355, -24, 342)
        sleeve.l(-26, 322)
        sleeve.q(-33, 305, -29, 248)
        sleeve.closeSubpath()
        ctx.addPath(sleeve)
        ctx.clip()
        original(ctx)
        if far {
            ctx.setFillColor(rgb(0x462A1D, 0.28))
            ctx.fill(CGRect(x: -38, y: 244, width: 52, height: 116))
        }
        ctx.restoreGState()
    }

    // Upper body, head, capelet, and long embroidered A-line Victorian skirt (excluding static boots below hem y ~ 438!)
    func torsoAndSkirt(_ ctx: CGContext, skirtSwing: C) {
        // 1. Upper figure (head, hair, capelet, bodice, waist) clipped cleanly above y=439 so static boots are removed
        ctx.saveGState()
        let upper = path(-256, 0)
        upper.l(256, 0)
        upper.l(256, 444)
        // Follow the curved ruffled ivory underskirt hem cleanly so legs emerge directly underneath
        upper.l(86, 444)
        upper.q(0, 450, -86, 440)
        upper.l(-256, 440)
        upper.closeSubpath()
        ctx.addPath(upper)
        ctx.clip()

        // Slight subtle long-skirt swish around waist (0, 272) for bottom half while head stays steady
        ctx.saveGState()
        ctx.clip(to: CGRect(x: -256, y: 0, width: 512, height: 274))
        original(ctx)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.translateBy(x: 0, y: 272)
        ctx.rotate(by: skirtSwing)
        ctx.translateBy(x: 0, y: -272)
        ctx.clip(to: CGRect(x: -256, y: 270, width: 512, height: 184))
        original(ctx)
        ctx.restoreGState()

        ctx.restoreGState()

        // 2. Reconstruct waist belt & deep tea-brown pleated skirt backing behind the swinging near sleeve!
        let belt = path(-24, 252)
        belt.l(6, 252); belt.l(6, 282); belt.l(-24, 282); belt.closeSubpath()
        ctx.wash(belt, [0x4B3226, 0x624335, 0x462D22], pt(-24, 266), pt(6, 266))
        let strap = path(-24, 264); strap.l(6, 264); strap.l(6, 274); strap.l(-24, 274); strap.closeSubpath()
        ctx.wash(strap, [0x3D261C, 0x56382B, 0x392319], pt(-24, 269), pt(6, 269))
        ctx.line(strap, 0x2F1B12, 0.9)

        let skirtBack = path(-24, 282)
        skirtBack.l(6, 282)
        skirtBack.l(8, 354)
        skirtBack.l(-28, 354)
        skirtBack.closeSubpath()
        ctx.wash(skirtBack, [0x583C2F, 0x69493A, 0x52372B], pt(-30, 316), pt(10, 316))
        // Subtle vertical skirt pleat shading lines matching Claude's A-line pleats
        let p1 = path(-18, 283); p1.l(-22, 353)
        ctx.line(p1, 0x452C21, 1.1)
        let p2 = path(-5, 283); p2.l(-6, 353)
        ctx.line(p2, 0x452C21, 1.1)

        // Restore crisp lower capelet hem right over the top of the sleeve pivot (y ~ 244..256)
        ctx.saveGState()
        let capeTrim = path(-46, 230)
        capeTrim.l(20, 230); capeTrim.l(18, 256); capeTrim.q(-12, 262, -46, 256); capeTrim.closeSubpath()
        ctx.addPath(capeTrim)
        ctx.clip()
        original(ctx)
        ctx.restoreGState()
    }

    func draw(_ ctx: CGContext, step: Int) {
        let phase = C(step) * 2.0 * .pi / 12.0
        let rise = 1.8 - 2.4 * cos(2.0 * phase - 0.65)
        let swing = 0.28 * cos(phase - 0.25)
        let skirtSwing = 0.020 * sin(phase - 0.25)

        ctx.translateBy(x: 256, y: 0)
        ctx.scaleBy(x: sign, y: 1)

        // 1. Far arm peeking subtly behind torso in counter-phase
        ctx.saveGState()
        ctx.translateBy(x: 0, y: -rise)
        arm(ctx, angle: -swing * 1.15, far: true)
        ctx.restoreGState()

        // 2. Articulated far & near legs/boots (anti-slip 13px/frame stride)
        drawBootLeg(ctx, cycle[(step + 6) % 12], rise: rise, far: true)
        drawBootLeg(ctx, cycle[step], rise: rise, far: false)

        // 3. Torso, head, capelet, long embroidered skirt & swinging near arm
        ctx.saveGState()
        ctx.translateBy(x: 0, y: -rise)
        torsoAndSkirt(ctx, skirtSwing: skirtSwing)
        arm(ctx, angle: swing, far: false)
        // Re-clip the short ivory capelet shoulder cleanly OVER the top of the swinging sleeve shoulder!
        ctx.saveGState()
        let shoulderCap = path(-44, 210)
        shoulderCap.l(16, 210); shoulderCap.l(16, 253); shoulderCap.q(-14, 261, -44, 254); shoulderCap.closeSubpath()
        ctx.addPath(shoulderCap)
        ctx.clip()
        original(ctx)
        ctx.restoreGState()
        ctx.restoreGState()
    }
}

for (group, viewIndex) in [("left", 0), ("right", 4)] {
    let side = ClaudeSide(index: viewIndex)
    for step in cycle.indices {
        try saveCel(group, "\(group)-\(step)") { side.draw($0, step: step) }
    }
}

print("TRAVEL OK (6 turn + 12 left + 12 right = 30 frames)")
