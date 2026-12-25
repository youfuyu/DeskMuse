// Procedural cel-layer animation generator for Claude V2 (2.5-head autumn-study chibi).
// Outputs registered 512x512 RGBA PNG frames and action.json files into .build/artwork/claude/.
import AppKit
import CoreGraphics
import Foundation

typealias F = CGFloat
typealias Pt = CGPoint
func p(_ x: F, _ y: F) -> Pt { Pt(x: x, y: y) }

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func ink(_ hex: Int, _ alpha: F = 1) -> CGColor {
    CGColor(
        srgbRed: F((hex >> 16) & 255) / 255,
        green: F((hex >> 8) & 255) / 255,
        blue: F(hex & 255) / 255,
        alpha: alpha
    )
}

func makeContext() -> CGContext {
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
    return ctx
}

func drawSprite(_ ctx: CGContext, _ img: CGImage) {
    ctx.saveGState()
    ctx.translateBy(x: 0, y: 512)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 512, height: 512))
    ctx.restoreGState()
}

func loadBase(_ pose: String) -> CGImage {
    let url = URL(fileURLWithPath: "Characters/claude/Poses/\(pose)/base.png")
    let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(src, 0, nil)!
}

func loadPixels(_ img: CGImage) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: 512 * 512 * 4)
    let ctx = CGContext(
        data: &px, width: 512, height: 512,
        bitsPerComponent: 8, bytesPerRow: 512 * 4,
        space: srgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 512, height: 512))
    return px
}

func savePNG(_ ctx: CGContext, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try data.write(to: url)
}

func saveBufferPNG(_ px: inout [UInt8], to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let ctx = CGContext(
        data: &px, width: 512, height: 512,
        bitsPerComponent: 8, bytesPerRow: 512 * 4,
        space: srgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try data.write(to: url)
}

struct ActionMeta: Encodable {
    let frames: [String]
    let milliseconds: [Int]
    let priority: Int
    let loops: Bool
    let delay: [Double]
    var overlays: [String: String]? = nil
}

func writeActionJSON(_ meta: ActionMeta, to dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try enc.encode(meta).write(to: dir.appendingPathComponent("action.json"), options: .atomic)
}

func drawSparkle(_ ctx: CGContext, x: F, y: F, size: F, alpha: F = 1) {
    guard size > 0.6, alpha > 0.02 else { return }
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.translateBy(x: x, y: y)
    ctx.scaleBy(x: size * 0.78, y: size)
    ctx.move(to: p(0, -1))
    for _ in 0..<4 {
        ctx.addQuadCurve(to: p(1, 0), control: p(0.12, -0.12))
        ctx.rotate(by: .pi / 2)
    }
    ctx.setFillColor(ink(0xFFF6BF))
    ctx.setStrokeColor(ink(0xC98228))
    ctx.setLineWidth(1.6 / size)
    ctx.drawPath(using: .fillStroke)
    ctx.restoreGState()
}

func drawHalo(_ ctx: CGContext, x: F, y: F, radius: F, colorHex: Int, alpha: F) {
    guard alpha > 0.01, radius > 1 else { return }
    let grad = CGGradient(
        colorsSpace: srgb,
        colors: [ink(colorHex, alpha), ink(colorHex, alpha * 0.35), ink(colorHex, 0)] as CFArray,
        locations: [0, 0.45, 1]
    )!
    ctx.drawRadialGradient(grad, startCenter: p(x, y), startRadius: 0, endCenter: p(x, y), endRadius: radius, options: [])
}

func pathFrom(_ pts: [Pt]) -> CGMutablePath {
    let path = CGMutablePath()
    guard let first = pts.first else { return path }
    path.move(to: first)
    for pt in pts.dropFirst() { path.addLine(to: pt) }
    path.closeSubpath()
    return path
}

// MARK: - 1. Registered Blink Layers (10 open-eyed poses)

struct EyeSpec {
    let outer: Pt
    let peak: Pt
    let inner: Pt
    let bottom: F
    let wingDir: F
    let glasses: Bool
}

let claudeEyes: [String: [EyeSpec]] = [
    "rest": [
        EyeSpec(outer: p(158, 155), peak: p(181, 140), inner: p(200, 157), bottom: 175, wingDir: -1, glasses: false),
        EyeSpec(outer: p(276, 141), peak: p(255, 129), inner: p(233, 151), bottom: 165, wingDir: 1, glasses: false)
    ],
    "greet": [
        EyeSpec(outer: p(186, 153), peak: p(209, 138), inner: p(226, 155), bottom: 173, wingDir: -1, glasses: false),
        EyeSpec(outer: p(299, 140), peak: p(279, 127), inner: p(257, 148), bottom: 164, wingDir: 1, glasses: false)
    ],
    "reading": [
        EyeSpec(outer: p(183, 158), peak: p(204, 146), inner: p(222, 159), bottom: 174, wingDir: -1, glasses: false),
        EyeSpec(outer: p(295, 147), peak: p(275, 137), inner: p(255, 153), bottom: 167, wingDir: 1, glasses: false)
    ],
    "idea": [
        EyeSpec(outer: p(199, 152), peak: p(224, 137), inner: p(241, 155), bottom: 173, wingDir: -1, glasses: false),
        EyeSpec(outer: p(313, 141), peak: p(293, 125), inner: p(271, 147), bottom: 164, wingDir: 1, glasses: false)
    ],
    "shy": [
        EyeSpec(outer: p(172, 156), peak: p(193, 144), inner: p(210, 159), bottom: 174, wingDir: -1, glasses: false),
        EyeSpec(outer: p(286, 146), peak: p(265, 136), inner: p(242, 152), bottom: 167, wingDir: 1, glasses: false)
    ],
    "confidence": [
        EyeSpec(outer: p(176, 154), peak: p(198, 138), inner: p(216, 155), bottom: 173, wingDir: -1, glasses: false),
        EyeSpec(outer: p(289, 141), peak: p(269, 128), inner: p(247, 148), bottom: 164, wingDir: 1, glasses: false)
    ],
    "thinking": [
        EyeSpec(outer: p(185, 132), peak: p(207, 117), inner: p(224, 134), bottom: 151, wingDir: -1, glasses: false),
        EyeSpec(outer: p(294, 120), peak: p(275, 105), inner: p(253, 126), bottom: 141, wingDir: 1, glasses: false)
    ],
    "working": [
        EyeSpec(outer: p(206, 157), peak: p(228, 143), inner: p(245, 159), bottom: 176, wingDir: -1, glasses: false),
        EyeSpec(outer: p(320, 145), peak: p(299, 134), inner: p(277, 151), bottom: 167, wingDir: 1, glasses: false)
    ],
    "confused": [
        EyeSpec(outer: p(192, 154), peak: p(212, 141), inner: p(228, 155), bottom: 171, wingDir: -1, glasses: true),
        EyeSpec(outer: p(299, 141), peak: p(280, 127), inner: p(259, 146), bottom: 163, wingDir: 1, glasses: true)
    ],
    "annoyed": [
        EyeSpec(outer: p(175, 155), peak: p(197, 141), inner: p(214, 157), bottom: 174, wingDir: -1, glasses: false),
        EyeSpec(outer: p(288, 144), peak: p(267, 132), inner: p(246, 150), bottom: 166, wingDir: 1, glasses: false)
    ]
]

func sampleSkinColor(in basePx: [UInt8], around pt: Pt, radius: Int = 3) -> CGColor {
    var sr = 0.0, sg = 0.0, sb = 0.0, cnt = 0.0
    let cx = Int(round(pt.x)), cy = Int(round(pt.y))
    for dy in -radius...radius {
        for dx in -radius...radius {
            let x = max(0, min(511, cx + dx)), y = max(0, min(511, cy + dy))
            let o = (y * 512 + x) * 4
            guard basePx[o + 3] > 220 else { continue }
            let r = Double(basePx[o]) / 255.0
            let g = Double(basePx[o + 1]) / 255.0
            let b = Double(basePx[o + 2]) / 255.0
            if r > 0.86 && g > 0.72 && b > 0.62 && (r - b) < 0.25 {
                sr += r; sg += g; sb += b; cnt += 1
            }
        }
    }
    guard cnt > 0 else { return ink(0xFDE6D8) }
    return CGColor(srgbRed: sr / cnt, green: sg / cnt, blue: sb / cnt, alpha: 1)
}

func drawClaudeLid(_ eye: EyeSpec, amount: F, basePx: [UInt8], in ctx: CGContext) {
    let o = eye.outer
    let pk = eye.peak
    let inn = eye.inner
    let midX = (o.x + inn.x) * 0.5
    let midY = (o.y + inn.y) * 0.5

    let closedY = midY + (eye.bottom - midY) * 0.55
    let lashY = pk.y + 4.0 + (closedY - (pk.y + 4.0)) * amount
    let outerY = o.y + (closedY - 2.0 - o.y) * amount
    let innerY = inn.y + (closedY + 1.0 - inn.y) * amount

    let topSkin = sampleSkinColor(in: basePx, around: p(midX, pk.y - 5.0), radius: 3)
    let botSkin = sampleSkinColor(in: basePx, around: p(midX, eye.bottom + 5.0), radius: 4)

    // Raised inner-upper slope covers the steep inner lash cleanly while staying inside glasses rims
    let topO = p(o.x + eye.wingDir * (eye.glasses ? 0.5 : 2.5), o.y - 2.0)
    let topIn = p(inn.x - eye.wingDir * 2.5, inn.y - (eye.glasses ? 5.5 : 7.0))
    let ctrl1 = p(o.x + (pk.x - o.x) * 0.52, pk.y - (eye.glasses ? 2.5 : 4.5))
    let ctrl2 = p(inn.x + (pk.x - inn.x) * 0.45, pk.y - (eye.glasses ? 3.5 : 6.0))

    let lidMask = CGMutablePath()
    lidMask.move(to: topO)
    lidMask.addCurve(to: topIn, control1: ctrl1, control2: ctrl2)
    if amount >= 0.99 {
        let botY = eye.bottom + 1.0
        let botCtrlY = 2.0 * botY - 0.5 * (inn.y + 2.5 + o.y + 2.5)
        lidMask.addLine(to: p(inn.x - eye.wingDir * 0.5, inn.y + 2.5))
        lidMask.addQuadCurve(to: p(o.x + eye.wingDir * 1.0, o.y + 2.5), control: p(midX, botCtrlY))
    } else {
        let lowCtrlY = 2.0 * (lashY + 1.5) - 0.5 * (innerY + outerY)
        lidMask.addLine(to: p(inn.x, innerY + 1.5))
        lidMask.addQuadCurve(to: p(o.x, outerY + 1.5), control: p(midX, lowCtrlY))
    }
    lidMask.closeSubpath()

    ctx.saveGState()
    ctx.addPath(lidMask)
    ctx.clip()
    let skinGrad = CGGradient(
        colorsSpace: srgb,
        colors: [topSkin, topSkin, botSkin] as CFArray,
        locations: [0, 0.48, 1]
    )!
    ctx.drawLinearGradient(
        skinGrad,
        start: p(midX, pk.y - 4),
        end: p(midX, eye.bottom + 2),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // Soft lid crease
    ctx.saveGState()
    ctx.setStrokeColor(ink(0xC9886B, 0.34))
    ctx.setLineWidth(0.9)
    let crease = CGMutablePath()
    let crO = p(o.x - eye.wingDir * 4.5, outerY - 5.0)
    let crIn = p(inn.x + eye.wingDir * 4.0, innerY - 4.0)
    let crPeakY = lashY - 5.5
    crease.move(to: crO)
    crease.addQuadCurve(to: crIn, control: p(midX, 2.0 * crPeakY - 0.5 * (crO.y + crIn.y)))
    ctx.addPath(crease)
    ctx.strokePath()
    ctx.restoreGState()

    // Graceful sepia-brown closed eyelash matching `tea` & `sleeping`
    let wingTip = p(o.x + eye.wingDir * (eye.glasses ? 2.5 : 4.5), outerY - 1.8)
    let midCurveY = amount >= 0.99 ? (lashY + 2.8) : (lashY - 2.0 * (1.0 - amount))
    let ctrlTopY = 2.0 * (midCurveY - 1.35) - 0.5 * ((outerY - 0.7) + (innerY - 0.5))
    let ctrlBotY = 2.0 * (midCurveY + 1.65) - 0.5 * ((outerY + 1.6) + (innerY - 0.5))
    let lash = CGMutablePath()
    lash.move(to: wingTip)
    lash.addQuadCurve(to: p(o.x, outerY - 0.7), control: p(o.x + eye.wingDir * 1.5, outerY - 1.5))
    lash.addQuadCurve(to: p(inn.x, innerY - 0.5), control: p(midX, ctrlTopY))
    lash.addQuadCurve(to: p(o.x, outerY + 1.6), control: p(midX, ctrlBotY))
    lash.addQuadCurve(to: wingTip, control: p(o.x + eye.wingDir * 2.0, outerY + 0.7))
    lash.closeSubpath()
    ctx.setFillColor(ink(0x4A2618))
    ctx.addPath(lash)
    ctx.fillPath()
}

func refineBlinkOverlay(_ overlayCtx: CGContext, basePx: [UInt8], eyes: [EyeSpec]) -> [UInt8] {
    let img = overlayCtx.makeImage()!
    var ov = loadPixels(img)

    func isHairPixel(_ x: Int, _ y: Int) -> Bool {
        let o = (y * 512 + x) * 4
        let r = Int(basePx[o]), g = Int(basePx[o + 1]), b = Int(basePx[o + 2])
        let lum = (r + g + b) / 3
        return lum >= 118 && r >= 145 && (r - b) >= 36 && g < 214
    }

    for eye in eyes {
        let minX = max(0, Int(min(eye.outer.x, eye.inner.x)) - 10)
        let maxX = min(511, Int(max(eye.outer.x, eye.inner.x)) + 10)
        let minY = max(0, Int(eye.peak.y) - 12)
        let maxY = min(511, Int(eye.bottom) + 8)
        let bw = maxX - minX + 1
        let bh = maxY - minY + 1

        var hairMask = [Bool](repeating: false, count: bw * bh)
        var q = [(Int, Int)]()
        func trySeed(_ x: Int, _ y: Int) {
            let lx = x - minX, ly = y - minY
            guard lx >= 0 && lx < bw && ly >= 0 && ly < bh else { return }
            let idx = ly * bw + lx
            if !hairMask[idx] && isHairPixel(x, y) {
                hairMask[idx] = true
                q.append((x, y))
            }
        }
        for x in minX...maxX { trySeed(x, minY) }
        let outerEdgeX = eye.wingDir < 0 ? minX : maxX
        for y in minY...maxY { trySeed(outerEdgeX, y) }

        var head = 0
        let hairStopY = Int(eye.peak.y) + 2
        while head < q.count {
            let (cx, cy) = q[head]; head += 1
            for (dx, dy) in [(-1,0),(1,0),(0,-1),(0,1)] {
                let nx = cx + dx, ny = cy + dy
                guard nx >= minX && nx <= maxX && ny >= minY && ny <= maxY else { continue }
                let nearOuterMargin = eye.wingDir < 0 ? (nx <= Int(eye.outer.x) + 10) : (nx >= Int(eye.outer.x) - 10)
                if ny <= hairStopY || nearOuterMargin {
                    trySeed(nx, ny)
                }
            }
        }

        for y in minY...maxY {
            for x in minX...maxX {
                let o = (y * 512 + x) * 4
                guard ov[o + 3] > 0 else { continue }
                let ovLum = (Int(ov[o]) + Int(ov[o + 1]) + Int(ov[o + 2])) / 3
                guard ovLum > 145 else { continue }

                if hairMask[(y - minY) * bw + (x - minX)] {
                    ov[o] = 0; ov[o + 1] = 0; ov[o + 2] = 0; ov[o + 3] = 0
                    continue
                }
                if eye.glasses {
                    let br = Int(basePx[o]), bg = Int(basePx[o + 1]), bb = Int(basePx[o + 2])
                    let midX = (eye.outer.x + eye.inner.x) * 0.5
                    let midY = (eye.peak.y + eye.bottom) * 0.5
                    let dx = (F(x) - midX) / max(1, abs(eye.inner.x - eye.outer.x) * 0.48)
                    let dy = (F(y) - midY) / max(1, (eye.bottom - eye.peak.y) * 0.48)
                    if (dx * dx + dy * dy) > 0.85 && br >= 95 && br <= 190 && bg >= 75 && bg <= 165 && bb >= 45 && bb <= 130 && (br - bb) >= 24 {
                        ov[o] = 0; ov[o + 1] = 0; ov[o + 2] = 0; ov[o + 3] = 0
                    }
                }
            }
        }
    }
    return ov
}

// MARK: - 2. Body Loop Animations (`working` pen writing + `sleeping` desk breathing & Zzz)

func generateWorkingBody(outRoot: URL) throws {
    let base = loadBase("working")
    let dir = outRoot.appendingPathComponent("working/body")

    // Exact pen + writing-hand silhouette on working/base.png:
    // Pen nib ~(216, 305), pen shaft up to ~(202, 270), hand & ruffled cuff ~(195..224, 280..304)
    let penHandMask = pathFrom([
        p(195, 268), p(212, 268), p(225, 286), p(224, 307),
        p(211, 309), p(197, 301), p(192, 286)
    ])

    // 8 smooth writing strokes across the open cream journal page + subtle brass lamp glow
    let strokes: [(dx: F, dy: F, rot: F, lamp: F)] = [
        (-2.2, -0.6, -0.05, 0.10),
        (-0.8,  1.2, -0.02, 0.14),
        ( 1.2, -0.8,  0.03, 0.18),
        ( 2.8,  1.0,  0.06, 0.21),
        ( 4.0, -0.5,  0.07, 0.18),
        ( 2.4,  1.1,  0.04, 0.15),
        ( 0.5, -0.7,  0.00, 0.12),
        (-1.4,  0.8, -0.04, 0.10)
    ]

    for (i, s) in strokes.enumerated() {
        let ctx = makeContext()

        // 1. Draw static figure (face, hair, desk, chair, boots, inkwell, left hand 100% untouched!)
        //    excluding only the small pen+hand region so we can paint clean backing underneath
        ctx.saveGState()
        let bgClip = CGMutablePath()
        bgClip.addRect(CGRect(x: 0, y: 0, width: 512, height: 512))
        bgClip.addPath(penHandMask)
        ctx.addPath(bgClip)
        ctx.clip(using: .evenOdd)
        drawSprite(ctx, base)
        ctx.restoreGState()

        // 2. Paint clean warm backing behind the moving pen & hand (blouse ivory upper, cream journal lower)
        ctx.saveGState()
        ctx.addPath(penHandMask)
        ctx.clip()
        // Upper backing: soft ivory blouse/sleeve behind pen shaft (y < 292)
        let blouseRect = CGRect(x: 190, y: 266, width: 40, height: 28)
        let blouseGrad = CGGradient(colorsSpace: srgb, colors: [ink(0xEFE1D0), ink(0xDEC9B3)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(blouseGrad, start: p(205, 268), end: p(215, 293), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        _ = blouseRect
        // Lower backing: cream open journal paper (y >= 292)
        let pagePath = pathFrom([p(190, 292), p(230, 294), p(230, 312), p(190, 312)])
        ctx.addPath(pagePath); ctx.setFillColor(ink(0xF6EAD3)); ctx.fillPath()
        // Subtle handwritten sepia ink lines on the cream page
        ctx.setStrokeColor(ink(0x9E7D5E, 0.45))
        ctx.setLineWidth(1.0)
        for row in 0..<3 {
            let ly = 297.0 + F(row) * 4.2
            ctx.move(to: p(196, ly)); ctx.addLine(to: p(221, ly + 1.2)); ctx.strokePath()
        }
        ctx.restoreGState()

        // 3. Draw articulated pen & hand pivoted near the cuff/wrist (202, 286)
        ctx.saveGState()
        ctx.translateBy(x: 202 + s.dx, y: 286 + s.dy)
        ctx.rotate(by: s.rot)
        ctx.translateBy(x: -202, y: -286)
        ctx.addPath(penHandMask)
        ctx.clip()
        drawSprite(ctx, base)
        ctx.restoreGState()

        // 4. Tiny warm golden nib glint on downstrokes
        if s.dy > 0.3 {
            drawHalo(ctx, x: 215 + s.dx, y: 304 + s.dy, radius: 6.5, colorHex: 0xFFE38C, alpha: 0.48)
        }

        // 5. Gentle cozy breathing warm glow from the antique brass study lamp (147, 254)
        drawHalo(ctx, x: 147, y: 256, radius: 34, colorHex: 0xFFE69A, alpha: s.lamp)

        try savePNG(ctx, to: dir.appendingPathComponent("body-\(i).png"))
    }

    // Two brisk writing bursts followed by a thoughtful reading pause
    let run = (0..<8).map { "body-\($0)" }
    let meta = ActionMeta(
        frames: run + run + [run[0], run[1], run[2], run[3], run[6], run[7]],
        milliseconds: [
            115, 95, 110, 95, 115, 100, 115, 180,
            110, 95, 115, 95, 120, 100, 115, 360,
            125, 105, 115, 100, 130, 620
        ],
        priority: 0,
        loops: true,
        delay: [1, 1]
    )
    try writeActionJSON(meta, to: dir)
    print("BODY working OK (8 frames)")
}

func generateSleepingBody(outRoot: URL) throws {
    let base = loadBase("sleeping")
    let dir = outRoot.appendingPathComponent("sleeping/body")

    // Head + hair + folded arms resting above the desk surface (tightly excluding lamp, inkwell, and wooden chair back!)
    let sleeperMask = pathFrom([
        p(180, 104), p(345, 104), p(342, 204), p(314, 256),
        p(292, 282), p(266, 290), p(214, 289), p(192, 278),
        p(182, 240)
    ])

    for i in 0..<8 {
        let phase = F(i) / 8.0
        let breath = (1.0 - cos(phase * 2.0 * .pi)) * 0.5
        let rise = 2.0 * breath
        let turn = 0.011 * breath

        let ctx = makeContext()

        // 1. Static desk, chair, lamp, inkwell, open book, pen, skirt & boots
        ctx.saveGState()
        let stillClip = CGMutablePath()
        stillClip.addRect(CGRect(x: 0, y: 0, width: 512, height: 512))
        stillClip.addPath(sleeperMask)
        ctx.addPath(stillClip)
        ctx.clip(using: .evenOdd)
        drawSprite(ctx, base)
        ctx.restoreGState()

        // 2. Subtle warm backing sliver under folded arms/head so lifting 2px never creates a transparent gap
        ctx.saveGState()
        let seam = pathFrom([p(195, 276), p(315, 276), p(295, 294), p(205, 294)])
        ctx.addPath(seam); ctx.clip()
        drawSprite(ctx, base)
        ctx.restoreGState()

        // 3. Gently rising/breathing head & folded arms
        ctx.saveGState()
        ctx.translateBy(x: 274, y: 278 - rise)
        ctx.rotate(by: turn)
        ctx.translateBy(x: -274, y: -278)
        ctx.addPath(sleeperMask)
        ctx.clip()
        drawSprite(ctx, base)
        ctx.restoreGState()

        // 4. Staggered pair of refined sepia-brown & warm-ivory outlined `Z` marks floating gently upward-left
        for n in 0...1 {
            let t = (phase + F(n) * 0.5).truncatingRemainder(dividingBy: 1.0)
            let strength = sin(.pi * t)
            let s = 4.2 + 6.5 * t
            ctx.saveGState()
            ctx.translateBy(x: 198 - 44 * t + 4.5 * sin(t * 2.0 * .pi), y: 176 - 78 * t)
            ctx.rotate(by: -0.16 + 0.28 * t)
            let z = CGMutablePath()
            z.move(to: p(-s, -s))
            z.addLine(to: p(s, -s))
            z.addLine(to: p(-s, s))
            z.addLine(to: p(s, s))
            ctx.setAlpha(min(1.0, 1.35 * strength))
            ctx.addPath(z); ctx.setStrokeColor(ink(0xFFF8EC)); ctx.setLineWidth(s * 0.44 + 3.4); ctx.strokePath()
            ctx.addPath(z); ctx.setStrokeColor(ink(0x654638)); ctx.setLineWidth(s * 0.44); ctx.strokePath()
            ctx.restoreGState()
        }

        try savePNG(ctx, to: dir.appendingPathComponent("body-\(i).png"))
    }

    let meta = ActionMeta(
        frames: (0..<8).map { "body-\($0)" },
        milliseconds: [650, 450, 400, 450, 600, 550, 550, 650],
        priority: 0,
        loops: true,
        delay: [1, 1]
    )
    try writeActionJSON(meta, to: dir)
    print("BODY sleeping OK (8 frames)")
}

// MARK: - 3. Independent & Synced Accent Overlays (`tea`, `idea`, `happy`, `working`)

func drawAccentFrame(pose: String, index i: Int, in ctx: CGContext) {
    let phase = (F(i) + 0.5) / 8.0
    let strength = sin(phase * .pi)
    switch pose {
    case "tea":
        // Two gentle translucent warm-ivory curling black-tea steam wisps rising from teacup (212, 198)
        for n in 0...1 {
            let x = 207.0 + F(n) * 10.5
            let y = 195.0 - phase * 26.0
            let drift = sin(phase * 2.0 * .pi + F(n) * 1.4) * 3.0
            ctx.saveGState()
            ctx.setLineWidth(2.6)
            ctx.setStrokeColor(ink(0xFFFDF5, 0.78 * strength))
            let wisp = CGMutablePath()
            wisp.move(to: p(x, y))
            wisp.addCurve(
                to: p(x + 2.0 + drift, y - 24.0),
                control1: p(x + 9.0, y - 8.5),
                control2: p(x - 7.5, y - 16.0)
            )
            ctx.addPath(wisp)
            ctx.strokePath()
            ctx.restoreGState()
        }
    case "idea":
        // Warm golden radiance + crisp sparkles around Claude's 12-petal sunburst emblem (143, 198)
        drawHalo(ctx, x: 143, y: 198, radius: 52, colorHex: 0xFFE58A, alpha: 0.58 * strength)
        drawSparkle(ctx, x: 112 - phase * 9, y: 176 - phase * 14, size: strength * 12.5)
        drawSparkle(ctx, x: 168 + phase * 6, y: 164 - phase * 12, size: max(0, sin((phase - 0.18) * 3.8)) * 10.5)
        drawSparkle(ctx, x: 124, y: 230 - phase * 10, size: max(0, sin((phase - 0.30) * 4.2)) * 9.0)
    case "happy":
        // Warm golden autumn sparkles dancing around her floating maple leaves
        drawSparkle(ctx, x: 118 - phase * 7, y: 186 - phase * 18, size: strength * 13.0)
        drawSparkle(ctx, x: 382 + phase * 7, y: 188 - phase * 16, size: strength * 13.5)
        drawSparkle(ctx, x: 132 - phase * 5, y: 292 - phase * 14, size: max(0, sin((phase - 0.22) * 4.0)) * 9.5)
        drawSparkle(ctx, x: 374 + phase * 5, y: 312 - phase * 14, size: max(0, sin((phase - 0.32) * 4.0)) * 10.0)
    case "working":
        // Soft warm brass lamp pulse (147, 254) + tiny rising golden focus motes above open journal
        drawHalo(ctx, x: 147, y: 256, radius: 44, colorHex: 0xFFE48E, alpha: 0.45 * strength)
        for n in 0...2 {
            let pulse = max(0, sin((phase - F(n) * 0.20) * 4.8))
            drawSparkle(ctx, x: 205 + F(n) * 20, y: 288 - phase * 18 - F(n) * 4, size: pulse * 7.5, alpha: pulse * 0.9)
        }
    default:
        break
    }
}

func generateAccents(outRoot: URL) throws {
    let specs: [(pose: String, ms: Int, delay: [Double])] = [
        ("tea", 150, [2.5, 4.0]),
        ("idea", 90, [9.0, 16.0]),
        ("happy", 90, [9.0, 16.0]),
        ("working", 95, [7.0, 13.0])
    ]
    for spec in specs {
        let dir = outRoot.appendingPathComponent("\(spec.pose)/accent")
        for i in 0..<8 {
            let ctx = makeContext()
            drawAccentFrame(pose: spec.pose, index: i, in: ctx)
            try savePNG(ctx, to: dir.appendingPathComponent("accent-\(i).png"))
        }
        let meta = ActionMeta(
            frames: (0..<8).map { "accent-\($0)" },
            milliseconds: Array(repeating: spec.ms, count: 8),
            priority: 2,
            loops: false,
            delay: spec.delay
        )
        try writeActionJSON(meta, to: dir)
    }
    print("ACCENT OK (4 poses)")
}

// MARK: - 4. Gestures with Synced Overlays (`idea` sunburst bloom + `happy` maple flutter & joyful sway)

func generateIdeaGesture(outRoot: URL) throws {
    let base = loadBase("idea")
    let dir = outRoot.appendingPathComponent("idea/gesture")

    // Exact region of the floating golden sunburst + 2 tiny sparkles on idea/base.png (well clear of hair & raised hand!)
    let sunburstRegion = pathFrom([
        p(100, 158), p(175, 158), p(175, 224), p(155, 250), p(100, 250)
    ])

    // 12 beats: anticipation -> pop out of open book -> overshoot bloom -> gentle spin & settle
    let keyframes: [(scale: F, rot: F, lift: F, bodyPop: F, eyeGleam: F)] = [
        (0.28, -0.55, 0.25, -0.5, 0.0),
        (0.16, -0.65, 0.10, -1.2, 0.0),
        (0.10, -0.70, 0.00, -1.8, 0.0),
        (0.45, -0.45, 0.45,  0.6, 0.2),
        (0.92, -0.22, 0.88,  2.4, 0.65),
        (1.16, -0.08, 1.06,  3.2, 1.00),
        (1.10,  0.04, 1.03,  2.2, 0.92),
        (0.98,  0.06, 0.98,  1.0, 0.80),
        (0.96,  0.02, 0.99,  0.4, 0.65),
        (1.02, -0.02, 1.01,  0.8, 0.55),
        (1.01,  0.00, 1.00,  0.3, 0.35),
        (1.00,  0.00, 1.00,  0.0, 0.15)
    ]

    for (i, k) in keyframes.enumerated() {
        let ctx = makeContext()

        // 1. Standing figure with subtle buoyant vertical "aha!" lift anchored at boots (256, 488)
        ctx.saveGState()
        let sy = 1.0 + k.bodyPop / 460.0
        let sx = 1.0 - k.bodyPop / 920.0
        ctx.translateBy(x: 256, y: 488)
        ctx.scaleBy(x: sx, y: sy)
        ctx.translateBy(x: -256, y: -488)
        let bodyClip = CGMutablePath()
        bodyClip.addRect(CGRect(x: 0, y: 0, width: 512, height: 512))
        bodyClip.addPath(sunburstRegion)
        ctx.addPath(bodyClip)
        ctx.clip(using: .evenOdd)
        drawSprite(ctx, base)

        // Subtle warm golden catchlights in both amber eyes at peak insight!
        if k.eyeGleam > 0.05 {
            for (ex, ey) in [(F(222), F(159)), (F(291), F(151))] {
                drawHalo(ctx, x: ex, y: ey, radius: 9, colorHex: 0xFFF09A, alpha: 0.45 * k.eyeGleam)
                ctx.setFillColor(ink(0xFFFDF0, 0.9 * k.eyeGleam))
                let r = 2.1 * k.eyeGleam
                ctx.fillEllipse(in: CGRect(x: ex - r, y: ey - r, width: r * 2, height: r * 2))
            }
        }
        ctx.restoreGState()

        // 2. Blooming, gently rotating golden sunburst emblem rising from the open book toward (143, 198)
        let cx = 143.0 + (1.0 - k.lift) * 20.0
        let cy = 198.0 + (1.0 - k.lift) * 34.0
        ctx.saveGState()
        ctx.setAlpha(min(1.0, 0.3 + k.lift * 0.9))
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: k.rot)
        ctx.scaleBy(x: k.scale, y: k.scale)
        ctx.translateBy(x: -143, y: -198)
        ctx.addPath(sunburstRegion)
        ctx.clip()
        drawSprite(ctx, base)
        ctx.restoreGState()

        try savePNG(ctx, to: dir.appendingPathComponent("gesture-\(i).png"))
    }

    // Synced accent frames owned inside idea/gesture/
    for i in 0..<8 {
        let ctx = makeContext()
        drawAccentFrame(pose: "idea", index: i, in: ctx)
        try savePNG(ctx, to: dir.appendingPathComponent("accent-\(i).png"))
    }

    let beat = [65, 75, 95, 65, 55, 70, 85, 95, 95, 95, 100, 115]
    let accents: [Int?] = [nil, nil, nil, nil, 0, 1, 2, 3, 4, 5, 6, 7]
    var overlays = [String: String]()
    for (idx, acc) in accents.enumerated() {
        if let acc { overlays["gesture-\(idx)"] = "accent-\(acc)" }
    }
    let meta = ActionMeta(
        frames: (0..<12).map { "gesture-\($0)" },
        milliseconds: beat,
        priority: 3,
        loops: false,
        delay: [12, 22],
        overlays: overlays
    )
    try writeActionJSON(meta, to: dir)
    print("GESTURE idea OK (12 frames + 8 synced accents)")
}

func generateHappyGesture(outRoot: URL) throws {
    let base = loadBase("happy")
    let dir = outRoot.appendingPathComponent("happy/gesture")

    // Exact isolated masks for the 3 floating terracotta autumn maple leaves & 2 tiny sparkles on happy/base.png
    let leafTopLeft = pathFrom([p(100, 180), p(165, 180), p(165, 238), p(100, 238)])
    let leafMidLeft = pathFrom([p(116, 280), p(175, 280), p(175, 344), p(116, 344)])
    let leafBotRight = pathFrom([p(338, 308), p(396, 308), p(396, 368), p(338, 368)])
    let starTopRight = pathFrom([p(368, 168), p(406, 168), p(406, 214), p(368, 214)])
    let leaves: [(path: CGPath, center: Pt, phaseOff: F)] = [
        (leafTopLeft, p(132, 206), 0.0),
        (leafMidLeft, p(148, 316), 1.8),
        (leafBotRight, p(364, 336), 3.4),
        (starTopRight, p(384, 190), 1.0)
    ]

    for i in 0..<12 {
        let t = F(i) / 12.0
        let sway = sin(t * 2.0 * .pi) * 0.026
        let bounce = abs(sin(t * 2.0 * .pi)) * 3.2

        let ctx = makeContext()

        // 1. Poised joyful figure swaying gently & bouncing lightly, anchored at boots (256, 488)
        ctx.saveGState()
        ctx.translateBy(x: 256, y: 488)
        ctx.rotate(by: sway)
        ctx.scaleBy(x: 1.0 - bounce / 900.0, y: 1.0 + bounce / 450.0)
        ctx.translateBy(x: -256, y: -488)
        let bodyClip = CGMutablePath()
        bodyClip.addRect(CGRect(x: 0, y: 0, width: 512, height: 512))
        for lf in leaves { bodyClip.addPath(lf.path) }
        ctx.addPath(bodyClip)
        ctx.clip(using: .evenOdd)
        drawSprite(ctx, base)
        ctx.restoreGState()

        // 2. Fluttering, gently spinning terracotta autumn maple leaves in the breeze!
        for lf in leaves {
            let wave = sin(t * 2.0 * .pi + lf.phaseOff)
            let lift = cos(t * 2.0 * .pi + lf.phaseOff)
            ctx.saveGState()
            ctx.translateBy(x: lf.center.x + wave * 5.0, y: lf.center.y - lift * 7.0)
            ctx.rotate(by: wave * 0.24)
            ctx.translateBy(x: -lf.center.x, y: -lf.center.y)
            ctx.addPath(lf.path)
            ctx.clip()
            drawSprite(ctx, base)
            ctx.restoreGState()
        }

        try savePNG(ctx, to: dir.appendingPathComponent("gesture-\(i).png"))
    }

    // Synced accent frames owned inside happy/gesture/
    for i in 0..<8 {
        let ctx = makeContext()
        drawAccentFrame(pose: "happy", index: i, in: ctx)
        try savePNG(ctx, to: dir.appendingPathComponent("accent-\(i).png"))
    }

    let beat = [65, 70, 85, 65, 70, 75, 65, 80, 65, 80, 90, 95]
    let accents: [Int?] = [nil, 0, 1, 2, 4, 6, 7, 0, 2, 3, 5, 7]
    var overlays = [String: String]()
    for (idx, acc) in accents.enumerated() {
        if let acc { overlays["gesture-\(idx)"] = "accent-\(acc)" }
    }
    let meta = ActionMeta(
        frames: (0..<12).map { "gesture-\($0)" },
        milliseconds: beat,
        priority: 3,
        loops: false,
        delay: [12, 22],
        overlays: overlays
    )
    try writeActionJSON(meta, to: dir)
    print("GESTURE happy OK (12 frames + 8 synced accents)")
}

// MARK: - Main Entry

let outRoot = URL(fileURLWithPath: ".build/artwork/claude")
let mode = CommandLine.arguments.dropFirst().first ?? "all"

if mode == "blink" || mode == "all" {
    let amounts: [F] = [0.48, 1.0, 0.74]
    for (pose, pair) in claudeEyes.sorted(by: { $0.key < $1.key }) {
        let basePx = loadPixels(loadBase(pose))
        let dir = outRoot.appendingPathComponent("\(pose)/blink")
        for (i, amt) in amounts.enumerated() {
            let ctx = makeContext()
            for eye in pair {
                drawClaudeLid(eye, amount: amt, basePx: basePx, in: ctx)
            }
            var refined = refineBlinkOverlay(ctx, basePx: basePx, eyes: pair)
            try saveBufferPNG(&refined, to: dir.appendingPathComponent("blink-\(i).png"))
        }
        let meta = ActionMeta(
            frames: ["blink-0", "blink-1", "blink-2", "blink-0"],
            milliseconds: [40, 76, 38, 50],
            priority: 1,
            loops: false,
            delay: [4.2, 8.5]
        )
        try writeActionJSON(meta, to: dir)
    }
    print("BLINK OK (\(claudeEyes.count) poses)")
}

if mode == "body" || mode == "all" {
    try generateWorkingBody(outRoot: outRoot)
    try generateSleepingBody(outRoot: outRoot)
}

if mode == "accent" || mode == "all" {
    try generateAccents(outRoot: outRoot)
}

if mode == "gesture" || mode == "all" {
    try generateIdeaGesture(outRoot: outRoot)
    try generateHappyGesture(outRoot: outRoot)
}
