import AppKit

// leitmotif's icon: a mark made from 易 ("change", the character on dredg's album Leitmotif). Its 日 is a
// message bubble with a bar across it; its 勿 is the bubble's foot run on to the right and four sweeps hanging
// from it, arcs of one ellipse after another (a motif, repeating), the first one the bubble's tail. White on a
// graphite tile, toyl's family. Drawn at 1024 points; make.sh makes the .icns from it.

let weight: CGFloat = 58
var shapes: [CGPath] = []  // filled one by one, so where they overlap stays white
func stroke(_ path: CGPath) { shapes.append(path.copy(strokingWithWidth: weight, lineCap: .round, lineJoin: .round, miterLimit: 1)) }

// 日: the bubble and its bar.
let bubble = CGRect(x: 0, y: 0, width: 330, height: 250)
stroke(CGPath(roundedRect: bubble, cornerWidth: 74, cornerHeight: 74, transform: nil))
let bar = CGMutablePath()
bar.move(to: CGPoint(x: bubble.minX, y: bubble.midY))
bar.addLine(to: CGPoint(x: bubble.maxX, y: bubble.midY))
stroke(bar)
// 勿's 横: the bubble's foot, on to the right, where the outermost sweep turns down from it.
let right = bubble.maxX + 150
let foot = CGMutablePath()
foot.move(to: CGPoint(x: bubble.maxX - 74, y: 0))
foot.addLine(to: CGPoint(x: right, y: 0))
stroke(foot)

// The sweeps: from the foot, down and away to the left, along similar ellipses about a point off to the
// left, tapering to a rounded tip.
let centre = CGPoint(x: -110, y: 0)
func sweep(across rx: CGFloat, to end: CGFloat) {
    let ry = rx * 0.65, taper: CGFloat = 0.72, steps = 160
    var upper: [CGPoint] = [], lower: [CGPoint] = []
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps), a = end * t
        let p = CGPoint(x: centre.x + rx * cos(a), y: centre.y + ry * sin(a))
        let d = CGPoint(x: -rx * sin(a), y: ry * cos(a)), length = hypot(d.x, d.y)
        let half = weight * (1 - taper * pow(t, 1.4)) / 2
        upper.append(CGPoint(x: p.x - d.y / length * half, y: p.y + d.x / length * half))
        lower.append(CGPoint(x: p.x + d.y / length * half, y: p.y - d.x / length * half))
    }
    let shape = CGMutablePath()
    shape.addLines(between: upper + lower.reversed())
    shape.closeSubpath()
    shapes.append(shape)
    let tip = CGPoint(x: (upper.last!.x + lower.last!.x) / 2, y: (upper.last!.y + lower.last!.y) / 2), r = weight * (1 - taper) / 2
    shapes.append(CGPath(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: 2 * r, height: 2 * r), transform: nil))
}
let outer = right - centre.x, inner = bubble.minX + 100 - centre.x
for i in 0..<4 { sweep(across: outer - CGFloat(i) * (outer - inner) / 3, to: -(i == 0 ? 78 : 70) * .pi / 180) }

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let context = NSGraphicsContext.current!.cgContext

// The tile, on Apple's icon grid: 824 square, corners about 185, graphite darkening downwards.
let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor(white: 0, alpha: 0.3).cgColor)
context.addPath(tile)
context.setFillColor(NSColor.black.cgColor)
context.fillPath()
context.restoreGState()
context.saveGState()
context.addPath(tile)
context.clip()
let graphite = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                          colors: [NSColor(white: 0.17, alpha: 1).cgColor, NSColor(white: 0.02, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
context.drawLinearGradient(graphite, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
context.restoreGState()

// The mark, 600 across at most, centred on its outline.
let box = shapes.map(\.boundingBoxOfPath).reduce(CGRect.null) { $0.union($1) }
let scale = 600 / max(box.width, box.height)
context.translateBy(x: size / 2, y: size / 2)
context.scaleBy(x: scale, y: scale)
context.translateBy(x: -box.midX, y: -box.midY)
context.setFillColor(NSColor.white.cgColor)
for shape in shapes {
    context.addPath(shape)
    context.fillPath()
}

image.unlockFocus()

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "leitmotif.png"
guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("couldn't draw the icon") }
try! png.write(to: URL(fileURLWithPath: output))
print("drew \(output)")
