import AppKit
let base = URL(fileURLWithPath:".build/WireDesk.iconset")
try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in 1...2 {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,
            samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep:rep)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x:CGFloat(px)/100,y:CGFloat(px)/100)
        let shape = NSBezierPath(roundedRect:NSRect(x:6,y:6,width:88,height:88),xRadius:20,yRadius:20)
        NSGradient(starting:NSColor(calibratedRed:0.06,green:0.16,blue:0.60,alpha:1),
                   ending:NSColor(calibratedRed:0.08,green:0.72,blue:0.96,alpha:1))!.draw(in:shape,angle:60)
        func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ radius:CGFloat,_ color:NSColor) {
            color.setFill()
            NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:radius,yRadius:radius).fill()
        }
        box(18,34,59,42,7,.white)
        box(23,39,49,32,3,NSColor(calibratedRed:0.09,green:0.29,blue:0.7,alpha:1))
        box(40,27,9,9,1,.white)
        box(30,25,27,4,2,.white)
        box(54,18,31,47,7,NSColor(calibratedRed:0.03,green:0.15,blue:0.4,alpha:1))
        box(58,22,23,39,4,NSColor(calibratedRed:0.35,green:1,blue:0.85,alpha:1))
        box(65,25,9,2,1,.black)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try rep.representation(using:.png,properties:[:])!.write(to:base.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
