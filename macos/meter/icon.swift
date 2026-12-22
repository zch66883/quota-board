import AppKit
let target=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at:target,withIntermediateDirectories:true)
for base in [16,32,128,256,512] {
    for k in [1,2] {
        let side=base*k
        let canvas=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:canvas)
        let scale=CGFloat(side)/1024
        let tr=NSAffineTransform()
        tr.scale(by:scale)
        tr.concat()
        func rounded(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ r:CGFloat)->NSBezierPath {
            NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
        }
        let dark=NSColor(srgbRed:0.02,green:0.39,blue:0.36,alpha:1)
        let light=NSColor(srgbRed:0.08,green:0.69,blue:0.57,alpha:1)
        let tile=rounded(90,90,844,844,195)
        NSGradient(starting:light,ending:dark)!.draw(in:tile,angle:-70)
        NSColor.white.setFill()
        rounded(225,224,574,546,98).fill()
        NSColor(srgbRed:0.77,green:0.94,blue:0.90,alpha:1).setFill()
        rounded(225,595,574,175,93).fill()
        rounded(225,595,574,77,0).fill()
        dark.setFill()
        for x in [337,617]{rounded(x,678,70,147,35).fill()}
        for (n,v) in [125,230,176].enumerated() {
            (n==1 ? dark:light).setFill()
            rounded(335+136*n,310,82,v,41).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(base)x\(base)"+(k==2 ? "@2x":"")+".png"
        try canvas.representation(using:.png,properties:[:])!.write(to:target.appendingPathComponent(name))
    }
}
