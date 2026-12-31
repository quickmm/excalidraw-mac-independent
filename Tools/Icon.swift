import AppKit

// The source is Excalidraw's unmodified, scalable public/favicon.svg.
// Render a new vector representation at each requested icon size.
let source = try String(contentsOfFile:"Tools/Excalidraw.svg", encoding:.utf8)
// AppKit uses the native viewBox size for nested SVGs unless an explicit
// viewport is supplied. Use the same 100% size as the web renderer.
let art = Data(source.replacingOccurrences(of:"<svg viewBox=", with:"<svg width=\"1000\" height=\"1000\" viewBox=").utf8)
func render(_ pixels:Int,_ name:String)throws {
    guard let logo = NSImage(data:art) else {fatalError("Unreadable Excalidraw SVG")}
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx=NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.current=ctx
    ctx.imageInterpolation = .high
    ctx.cgContext.setShouldAntialias(true)
    let inset = CGFloat(pixels) * 0.09765625
    let edge = CGFloat(pixels) - inset*2
    let shadow=NSShadow()
    shadow.shadowBlurRadius=CGFloat(pixels)*0.0185
    shadow.shadowOffset=NSSize(width:0,height: -CGFloat(pixels)*0.010)
    shadow.shadowColor=NSColor.black.withAlphaComponent(0.24)
    shadow.set()
    logo.draw(in:NSRect(x:inset,y:inset,width:edge,height:edge),from:.zero,operation:.sourceOver,fraction:1)
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/Excalidraw.iconset/"+name+".png"))
}
for n in [16,32,128,256,512]{
    try render(n,"icon_\(n)x\(n)")
    try render(2*n,"icon_\(n)x\(n)@2x")
}
