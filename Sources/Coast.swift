import SwiftUI

/// A scalable illustration of a harbor at the edge of the connection form.
struct Coast: View {
    @Environment(\.colorScheme) var scheme
    var body:some View {
        let night = scheme == .dark
        return Canvas { context,size in
            context.scaleBy(x:size.width/352,y:size.height/126)
            func c(_ day:UInt32,_ dusk:UInt32)->Color {Color(hex:night ? dusk:day)}
            func poly(_ points:[(Double,Double)],_ color:Color) {
                var shape = Path()
                for (i,p) in points.enumerated() {
                    let pt = CGPoint(x:p.0,y:p.1)
                    if i == 0 {shape.move(to:pt)} else {shape.addLine(to:pt)}
                }
                shape.closeSubpath()
                context.fill(shape,with:.color(color))
            }
            func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ color:Color,_ r:Double = 0){
                context.fill(Path(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerRadius:r),with:.color(color))
            }
            func dot(_ x:Double,_ y:Double,_ r:Double,_ color:Color) {
                context.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(color))
            }
            func line(_ a:Double,_ b:Double,_ d:Double,_ e:Double,_ color:Color,_ width:Double = 1){
                var path = Path();path.move(to:CGPoint(x:a,y:b));path.addLine(to:CGPoint(x:d,y:e))
                context.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:width,lineCap:.round))
            }
            let sky = c(0xc9ebec,0x28516b)
            context.fill(Path(CGRect(x:0,y:0,width:352,height:126)),with:.radialGradient(Gradient(colors:[sky,sky.opacity(0)]),center:CGPoint(x:239,y:79),startRadius:1,endRadius:156))
            let sun = c(0xffcc82,0xfde5b6)
            dot(181,52,28,sun.opacity(0.13))
            dot(181,52,21,sun.opacity(0.18))
            dot(181,52,15,sun)
            if night {
                for (x,y) in [(140,22),(217,13),(163,15),(280,34),(311,56),(126,45),(231,44)] {dot(Double(x),Double(y),0.9,.white.opacity(0.7))}
            }
            let cloud = Color.white.opacity(night ? 0.09:0.81)
            rect(132,41,40,3,cloud,2);rect(147,38,17,3.5,cloud,2)
            rect(275,47,35,3,cloud,3);rect(286,44,12,4,cloud,2)
            poly([(4,92),(94,70),(102,71),(128,64),(137,65),(149,70),(174,74),(187,69),(197,68),(227,55),(247,62),(262,68),(286,71),(314,64),(350,62),(352,96)],c(0xbddfe2,0x31536a))
            poly([(6,94),(84,84),(115,75),(139,82),(165,87),(214,71),(228,67),(249,70),(275,78),(302,72),(334,66),(352,71),(352,98)],c(0x8ec9cd,0x365f72))
            let water = c(0x95dcd8,0x2e7184)
            context.fill(Path(CGRect(x:0,y:88,width:352,height:38)),with:.linearGradient(Gradient(colors:[water,c(0x4cbabc,0x19576c)]),startPoint:CGPoint(x:140,y:87),endPoint:CGPoint(x:150,y:126)))
            for (x,y,w) in [(76,92,38),(132,98,29),(165,93,22),(176,95,20),(162,100,21),(130,107,41),(193,105,34),(62,115,90),(206,120,44),(155,112,9),(176,118,23),(12,100,24),(77,109,36),(182,90,25)]{
                rect(Double(x),Double(y),Double(w),1.4,Color.white.opacity(night ? 0.19:0.62),1)
            }
            let dark = c(0x225568,0x112f46)
            let mid = c(0x357987,0x174357)
            poly([(201,101),(218,94),(224,86),(238,80),(246,78),(261,82),(285,79),(298,85),(308,80),(348,80),(352,107),(221,105)],mid)
            poly([(228,86),(247,78),(269,78),(279,87),(264,92),(247,88),(234,88)],c(0x55a49b,0x2e746e))
            poly([(212,103),(252,92),(267,92),(274,89),(284,91),(290,89),(316,74),(352,72),(352,111),(304,110),(293,107),(266,106)],dark)
            let pine = c(0x1c6869,0x153d4d)
            for (x,y,h) in [(222,89,12),(229,85,19),(234,85,13),(282,87,16),(289,89,23),(298,89,31),(306,88,24),(313,82,34),(323,80,22),(332,82,34)]{
                let a = Double(x),b = Double(y),v = Double(h)
                line(a,b,a,b-v,pine,1.1)
                for j in 0..<3 {
                    let t = Double(j)
                    poly([(a,b-v+t*v*0.18),(a-v*(0.14+t*0.04),b-v*(0.5-0.2*t)),(a+v*(0.14+t*0.04),b-v*(0.5-0.2*t))],t == 2 ? pine:mid)
                }
            }
            let paper = c(0xfffcf1,0xcbd9d9)
            let shade = c(0xb7d6d8,0x6b939e)
            let cap = c(0xe8734d,0xc8664d)
            rect(257,69,21,14,paper)
            poly([(256,69),(266,61),(279,69)],cap)
            rect(267,74,4,9,mid)
            rect(273,73,3,4,mid)
            poly([(238,84),(245,35),(258,35),(264,84)],paper)
            poly([(253,35),(258,35),(264,84),(256,84)],shade)
            poly([(242,55),(243.5,45),(259.3,45),(260.5,55)],cap)
            poly([(239,76),(240.5,66),(261.8,66),(263,76)],cap)
            poly([(253,45),(259.3,45),(260.5,55),(254.1,55)],dark.opacity(0.17))
            poly([(255,66),(261.8,66),(263,76),(255.8,76)],dark.opacity(0.17))
            rect(247,74,5,10,dark,1.8)
            rect(248,58,3,5,mid,1);rect(249,38,2.6,4,mid,1)
            rect(239,32,25,3.5,dark,1)
            rect(245,21,13,11,dark)
            rect(247,22,9,9,Color(hex:0xffd883))
            rect(250,22,1,9,mid)
            rect(241,27,1.1,6,dark);rect(261,27,1.1,6,dark);rect(240,27,23,1.3,dark)
            poly([(241,21),(251.5,13),(262,21)],dark)
            line(251.5,10,251.5,15,dark,1.4);dot(251.5,10,1.2,dark)
            poly([(245,23),(200,19),(201,30),(245,25)],sun.opacity(night ? 0.35:0.16))
            poly([(231,98),(243,87),(248,89),(252,101),(211,104)],dark.opacity(0.56))
            poly([(210,104),(225,100),(230,102),(253,105),(231,107),(219,106)],mid)
            for (x,y,w) in [(228,109,52),(260,114,35),(279,116,30),(207,111,13)]{
                rect(Double(x),Double(y),Double(w),1.5,mid.opacity(0.58),1)
            }
            line(119,72,119,100,mid,1.1)
            poly([(117,74),(103,96),(117,96)],Color.white)
            poly([(121,80),(121,96),(132,96)],paper)
            poly([(102,98),(134,98),(129,102),(107,102)],dark)
            rect(107,104,23,1.5,Color.white.opacity(0.7))
            for (x,y,s) in [(199,29,1.0),(165,20,0.7),(142,56,0.65)] {
                let a = Double(x),b = Double(y)
                var bird = Path()
                bird.move(to:CGPoint(x:a-6*s,y:b));bird.addQuadCurve(to:CGPoint(x:a,y:b+3*s),control:CGPoint(x:a-2*s,y:b-0.5*s))
                bird.addQuadCurve(to:CGPoint(x:a+7*s,y:b-1*s),control:CGPoint(x:a+2*s,y:b-1*s))
                context.stroke(bird,with:.color(c(0x367488,0xa4c9d1)),style:StrokeStyle(lineWidth:1.25,lineCap:.round))
            }
        }
        .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.white,location:0.34),.init(color:.white,location:0.87),.init(color:.clear,location:1)],startPoint:.leading,endPoint:.trailing))
        .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.white,location:0.105)],startPoint:.top,endPoint:.bottom))
        .accessibilityHidden(true)
    }
}
