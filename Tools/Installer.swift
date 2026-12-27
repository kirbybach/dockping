import AppKit

// Finder's background is 660 x 420 points. Draw at double resolution.
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1320, pixelsHigh: 840,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = context
let g = context.cgContext
g.scaleBy(x: 2, y: 2)
func color(_ n: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(n >> 16)/255, green: CGFloat((n >> 8) & 255)/255, blue: CGFloat(n & 255)/255, alpha: 1)
}
func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: 420-y) }
func line(_ points: [(CGFloat, CGFloat)], fill: Int) {
    g.setFillColor(color(fill).cgColor)
    g.addLines(between: points.map {point($0.0, $0.1)})
    g.closePath()
    g.fillPath()
}
func title(_ text: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ ink: Int) {
    let style: [NSAttributedString.Key:Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color(ink), .kern: -size*0.025]
    let size = (text as NSString).size(withAttributes: style)
    (text as NSString).draw(at: point((660-size.width)/2, y+size.height), withAttributes: style)
}
NSGradient(colors: [color(0xfafaf4),color(0xdaf1f7),color(0xadcfde)])!
    .draw(in: CGRect(x:0,y:0,width:660,height:420), angle: -90)
title("Welcome to DockPing", 38, 32, .bold, 0x09262d)
title("Drag DockPing to Applications, then open it from there.", 86, 16, .medium, 0x395967)
g.setLineCap(.round)
g.setLineJoin(.round)
g.setStrokeColor(color(0x20454c).cgColor)
g.setLineWidth(3.4)
g.setLineDash(phase: 0, lengths: [1,8])
g.move(to: point(250,209))
g.addCurve(to:point(398,202),control1:point(290,182),control2:point(350,181))
g.strokePath()
g.setLineDash(phase: 0, lengths: [])
g.setLineWidth(4)
g.addLines(between:[point(393,191), point(407,206), point(387,210)])
g.strokePath()
for (x,y,w): (CGFloat,CGFloat,CGFloat) in [(42,182,12),(69,167,18),(97,177,10),(556,135,13),(582,146,19),(607,133,10),(594,118,8)] {
    g.move(to:point(x-w/2,y-w*0.19))
    g.addQuadCurve(to:point(x,y+w*0.15),control:point(x-w*0.2,y-w*0.22))
    g.addQuadCurve(to:point(x+w/2,y-w*0.32),control:point(x+w*0.12,y-w*0.29))
    g.setLineWidth(w*0.098)
    g.strokePath()
}
line([(0,222),(35,239),(66,228),(92,259),(144,295),(188,290),(230,300),(288,283),(344,307),(409,288),(454,297),(533,275),(594,234),(615,241),(655,214),(660,217),(660,421),(0,421)],fill:0x8fb3c6)
line([(35,239),(66,228),(92,259),(69,244),(63,248),(66,236)],fill:0xf2f9f8)
line([(533,275),(594,234),(615,241),(655,214),(660,217),(660,228),(654,223),(621,249),(594,240),(588,252),(587,247)],fill:0xf2f9f8)
line([(0,259),(59,277),(74,275),(111,305),(152,314),(196,302),(263,322),(345,312),(450,322),(560,285),(581,289),(660,243),(660,420),(0,420)],fill:0x6394a3)
var seed = 31
func random() -> CGFloat {
    seed = (seed*16807)%2147483647
    return CGFloat(seed)/2147483647
}
for (i,ink) in [0x447f7e,0x266360,0x0c3941].enumerated() {
    let step = CGFloat(i+1)
    for x in stride(from: CGFloat(0), through: 663, by: 1.5) {
        let y = 335+step*20-80*pow(abs(x-330)/330,1.7)+sin(x/56+step*2)*9
        let h = (random()+0.2)*step*(6+abs(x-330)/40)
        line([(x,y),(x+2,y),(x+2,420),(x,420)],fill:ink)
        for k in 0...3 {
            let w = h*(0.05+CGFloat(k)*0.03)
            let tip = y-h+CGFloat(k)*h*0.2
            line([(x,tip),(x-w,tip+h*0.48),(x+w,tip+h*0.48)],fill:ink)
        }
    }
}
rep.size = NSSize(width:660,height:420)
try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
