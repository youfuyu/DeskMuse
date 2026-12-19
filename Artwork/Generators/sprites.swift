// Pack full figures from the transparent two-by-two art boards, aligning the feet.
import AppKit
let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
let output = root.appendingPathComponent(".build/artwork/Expressions")
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
for name in CommandLine.arguments.dropFirst() {
    let ids = name.split(separator:"-").map(String.init)
    let bitmap = NSBitmapImageRep(data:try Data(contentsOf:root.appendingPathComponent("Artwork/Q2/\(name).png")))!
    let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
    precondition(bitmap.hasAlpha && bitmap.samplesPerPixel == 4 && bitmap.bitsPerSample == 8)
    let data = bitmap.bitmapData!
    func alpha(_ x:Int, _ y:Int) -> UInt8 { data[y*bitmap.bytesPerRow + x*4 + 3] }
    for (i,id) in ids.enumerated() {
        let cols = ids.count == 1 ? 1 : 2
        let x0 = (i%cols)*w/cols, x1 = (i%cols+1)*w/cols
        let split = (h*4/10...h*6/10).min { a,b in
            func cost(_ row:Int) -> Int {
                var total = abs(row-h/2)
                for x in x0..<x1 { total += Int(alpha(x,row)) }
                return total
            }
            return cost(a)<cost(b)
        }!
        let y0 = i<2 ? 0 : split, y1 = ids.count==1 || i>=2 ? h : split
        var l=x1, t=y1, r=x0, b=y0
        for y in y0..<y1 {
            for x in x0..<x1 where alpha(x,y)>80 {
                l = min(l,x); r = max(r,x); t = min(t,y); b = max(b,y)
            }
        }
        print(id,w,h,"rows",y0,y1,"bounds",l,t,r,b)
        let bounds = CGRect(x:l,y:t,width:r-l+1,height:b-t+1)
        let crop = bounds.insetBy(dx:-4,dy:-4).intersection(CGRect(x:x0,y:y0,width:x1-x0,height:y1-y0))
        let sprite = bitmap.cgImage!.cropping(to:crop)!
        let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let scale = 472 / max(bounds.width,bounds.height)
        ctx.interpolationQuality = .high
        ctx.draw(sprite,in:CGRect(x:256+(crop.minX-bounds.midX)*scale,y:20-(crop.maxY-bounds.maxY)*scale,width:crop.width*scale,height:crop.height*scale))
        try NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(id+".png"))
    }
}
