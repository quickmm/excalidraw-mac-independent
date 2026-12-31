import AppKit
guard CommandLine.arguments.count == 3 else {
    fatalError("Expected short version and output directory")
}
let version = CommandLine.arguments[1]
let destination = URL(fileURLWithPath:CommandLine.arguments[2], isDirectory:true)
let width=660, height=376
func rgb(_ hex:Int) -> NSColor {
    NSColor(srgbRed:CGFloat((hex >> 16) & 255)/255,green:CGFloat((hex >> 8) & 255)/255,blue:CGFloat(hex & 255)/255,alpha:1)
}
func point(_ x:CGFloat,_ y:CGFloat) -> NSPoint { NSPoint(x:x,y:CGFloat(height)-y) }
func render(_ scale:Int) throws {
    let bmp=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width*scale,pixelsHigh:height*scale,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let context=NSGraphicsContext(bitmapImageRep:bmp)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=context
    context.cgContext.scaleBy(x:CGFloat(scale),y:CGFloat(scale))
    let size=NSSize(width:width,height:height)
    let rect=NSRect(origin:.zero,size:size)
    NSGradient(starting:rgb(0xEEEAFD),ending:rgb(0xFFFFFF))!.draw(in:rect,angle:83)
    func star(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ c:Int){
        let path=NSBezierPath()
        path.move(to:point(x,y-r))
        for (dx,dy) in [(0.25,-0.25),(0.83,0.0),(0.25,0.25),(0.0,1.0),(-0.25,0.25),(-0.83,0.0),(-0.25,-0.25)] {
            path.line(to:point(x+dx*r,y+dy*r))
        }
        path.close();rgb(c).setFill();path.fill()
    }
    func line(_ text:String, y:CGFloat, font:NSFont, color:Int, spacing:CGFloat=0) {
        let t=NSAttributedString(string:text,attributes:[.font:font,.foregroundColor:rgb(color),.kern:spacing])
        t.draw(at:point(330-t.size().width/2,y+t.size().height/2))
    }
    let word=NSMutableAttributedString(string:"Excalidraw",attributes:[.font:NSFont.systemFont(ofSize:34,weight:.bold),.foregroundColor:rgb(0x2e2947),.kern:-1.1])
    word.addAttribute(.foregroundColor,value:rgb(0x7157df),range:NSRange(location:6,length:4))
    word.draw(at:point(330-word.size().width/2,53+word.size().height/2))
    star(216,59,8,0xB3A2FB);star(439,40,10,0xFFBB42);star(452,53,5,0xA08AEF)
    line("将 Excalidraw 拖到右侧的「应用程序」文件夹",y:94,font:.systemFont(ofSize:15,weight:.medium),color:0x57526F)
    let route=NSBezierPath()
    route.move(to:point(256,193));route.curve(to:point(316,196),controlPoint1:point(267,209),controlPoint2:point(322,221))
    route.curve(to:point(307,199),controlPoint1:point(314,167),controlPoint2:point(281,190))
    route.curve(to:point(400,191),controlPoint1:point(328,212),controlPoint2:point(371,194))
    route.lineWidth=3;route.lineCapStyle = .round;route.setLineDash([6,7],count:2,phase:0);rgb(0x826AE0).setStroke();route.stroke()
    let arrow=NSBezierPath()
    arrow.move(to:point(387,180));arrow.line(to:point(402,191));arrow.line(to:point(390,204))
    arrow.lineWidth=3.5;arrow.lineJoinStyle = .round;arrow.lineCapStyle = .round;arrow.stroke()
    for n in 0...7 {for m in 0...4 {
        let value=CGFloat(0.34)-0.027*CGFloat(n+m)
        rgb(0xB2A2F2).withAlphaComponent(value).setFill()
        let xx=CGFloat(n*13)+10,yy=CGFloat(m*13)+9
        for x in [xx,660-xx]{NSBezierPath(ovalIn:NSRect(x:x,y:yy,width:2,height:2)).fill()}
    }}
    line("\(version)     ·     macOS 13+     ·     Apple 芯片与 Intel",y:339,font:.systemFont(ofSize:12,weight:.medium),color:0x766E92,spacing:0.1)
    NSGraphicsContext.restoreGraphicsState()
    bmp.size=size
    let path=scale==1 ? "Setup.png" : "Setup@2x.png"
    try bmp.representation(using:.png,properties:[:])!.write(to:destination.appendingPathComponent(path))
}
try render(1)
try render(2)
