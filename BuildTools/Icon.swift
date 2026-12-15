import AppKit
import Foundation

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func point(_ x:Double,_ y:Double) -> NSPoint { NSPoint(x:x,y:y) }
func color(_ r:Double,_ g:Double,_ b:Double) -> NSColor { NSColor(srgbRed:r,green:g,blue:b,alpha:1) }
for base in [16,32,128,256,512] {
    for retina in [1,2] {
        let width = base*retina
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:width,bitsPerSample:8,
            samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ctx = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x:Double(width)/1024,y:Double(width)/1024)
        let rect = NSBezierPath(roundedRect:NSRect(x:76,y:76,width:872,height:872),xRadius:205,yRadius:205)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.27)
        shadow.shadowBlurRadius = 21; shadow.shadowOffset = NSSize(width:0,height:-13)
        shadow.set(); color(0.025,0.37,0.40).setFill(); rect.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting:color(0.015,0.28,0.36),ending:color(0.065,0.76,0.64))!.draw(in:rect,angle:73)
        let leaf = NSBezierPath()
        leaf.move(to:point(241,343))
        leaf.curve(to:point(799,753),controlPoint1:point(232,661),controlPoint2:point(626,595))
        leaf.curve(to:point(348,279),controlPoint1:point(788,400),controlPoint2:point(636,209))
        leaf.curve(to:point(645,552),controlPoint1:point(426,381),controlPoint2:point(576,434))
        leaf.curve(to:point(272,250),controlPoint1:point(469,446),controlPoint2:point(343,375))
        leaf.curve(to:point(241,343),controlPoint1:point(246,207),controlPoint2:point(201,227))
        leaf.close()
        NSGradient(starting:color(0.64,0.99,0.87),ending:.white)!.draw(in:leaf,angle:100)
        for (x,y,r) in [(318.0,712.0,108.0),(476,800,45)] {
            let s = NSBezierPath()
            s.move(to:point(x,y+r))
            s.curve(to:point(x+r,y),controlPoint1:point(x+r*0.16,y+r*0.24),controlPoint2:point(x+r*0.25,y+r*0.14))
            s.curve(to:point(x,y-r),controlPoint1:point(x+r*0.25,y-r*0.14),controlPoint2:point(x+r*0.14,y-r*0.25))
            s.curve(to:point(x-r,y),controlPoint1:point(x-r*0.14,y-r*0.25),controlPoint2:point(x-r*0.25,y-r*0.14))
            s.curve(to:point(x,y+r),controlPoint1:point(x-r*0.25,y+r*0.14),controlPoint2:point(x-r*0.14,y+r*0.25))
            NSColor.white.setFill();s.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(base)x\(base)" + (retina == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to: directory.appendingPathComponent(filename))
    }
}
