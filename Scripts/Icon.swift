import AppKit
import Foundation

let dir = URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
func rgb(_ color:UInt32,_ a:CGFloat = 1)->CGColor {
    CGColor(srgbRed:CGFloat(color>>16)/255,green:CGFloat(color>>8&255)/255,blue:CGFloat(color&255)/255,alpha:a)
}
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let size = n*scale
        let cs = CGColorSpace(name:CGColorSpace.sRGB)!
        let c = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
        c.translateBy(x:0,y:1024); c.scaleBy(x:1,y:-1)
        func gradient(_ colors:[CGColor],_ start:CGPoint,_ end:CGPoint) {
            let g = CGGradient(colorsSpace:cs,colors:colors as CFArray,locations:nil)!
            c.drawLinearGradient(g,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
        let rect = CGRect(x:91,y:91,width:842,height:842)
        let outline = CGPath(roundedRect:rect,cornerWidth:198,cornerHeight:198,transform:nil)
        c.saveGState()
        c.setShadow(offset:CGSize(width:0,height:-14),blur:27,color:rgb(0x08283d,0.33))
        c.addPath(outline);c.setFillColor(rgb(0x183752));c.fillPath()
        c.restoreGState()
        c.addPath(outline);c.clip()
        gradient([rgb(0x265879),rgb(0x12334e),rgb(0x0e263c)],CGPoint(x:280,y:90),CGPoint(x:630,y:870))
        let glow = CGGradient(colorsSpace:cs,colors:[rgb(0x4cced7,0.39),rgb(0x4cced7,0)] as CFArray,locations:nil)!
        c.drawRadialGradient(glow,startCenter:CGPoint(x:185,y:94),startRadius:6,endCenter:CGPoint(x:185,y:94),endRadius:538,options:[])
        func wave(_ y:CGFloat,_ v:CGFloat,_ color:UInt32,_ base:UInt32) {
            c.saveGState()
            c.move(to:CGPoint(x:-100,y:y))
            c.addCurve(to:CGPoint(x:495,y:y),control1:CGPoint(x:160,y:y-v),control2:CGPoint(x:317,y:y-v))
            c.addCurve(to:CGPoint(x:1100,y:y+15),control1:CGPoint(x:735,y:y+v),control2:CGPoint(x:864,y:y+v))
            c.addLine(to:CGPoint(x:1100,y:1050));c.addLine(to:CGPoint(x:-100,y:1050))
            c.closePath();c.clip()
            gradient([rgb(color),rgb(base)],CGPoint(x:195,y:y-105),CGPoint(x:756,y:y+130))
            c.restoreGState()
        }
        wave(715,107,0x46eed5,0x28c7b6)
        wave(784,-118,0x178fa8,0x06bfb1)
        wave(863,105,0x11bfb0,0x138495)
        c.saveGState()
        c.setShadow(offset:CGSize(width:0,height:-9),blur:15,color:rgb(0x001323,0.37))
        c.setStrokeColor(rgb(0xf6ffff));c.setLineWidth(size<50 ? 83 : 70);c.setLineCap(.round);c.setLineJoin(.round)
        c.move(to:CGPoint(x:290,y:297));c.addLine(to:CGPoint(x:458,y:426));c.addLine(to:CGPoint(x:290,y:555));c.strokePath()
        c.move(to:CGPoint(x:538,y:555));c.addLine(to:CGPoint(x:741,y:555));c.strokePath()
        c.restoreGState()
        c.addPath(outline);c.setStrokeColor(rgb(0xffffff,0.23));c.setLineWidth(9);c.strokePath()
        let rep = NSBitmapImageRep(cgImage:c.makeImage()!)
        let data = rep.representation(using:.png,properties:[:])!
        try data.write(to:dir.appendingPathComponent("icon_\(n)x\(n)\(scale==2 ? "@2x":"").png"))
    }
}
