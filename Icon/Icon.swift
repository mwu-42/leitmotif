import AppKit

// leitmotif's icon: a mark made from the lower half of 易 ("change", the character on dredg's album Leitmotif),
// its 勿: a stroke across, turning down at its right end, and four sweeps hanging from it, each parallel to the
// last (a motif, repeating), all one weight and one gap apart, their tips in a line; and a gap above it, 日's
// foot, as 日 sits on 勿 in 易. White ink on black paper, in black and white only. Drawn at
// 1024 points; make.sh makes the .icns from it.

let weight: CGFloat = 48, gap: CGFloat = 50
var shapes: [CGPath] = []  // filled one by one, so where they overlap stays white
func stroke(_ path: CGPath) { shapes.append(path.copy(strokingWithWidth: weight, lineCap: .round, lineJoin: .round, miterLimit: 1)) }

// The first sweep: down from the stroke across and away to the left, a quarter of an ellipse or so; each of the
// others the same curve moved out from it (so the gap between them is the same all along), each as far round as
// it takes to end on the same upright line as the first.
let rx: CGFloat = 260, ry: CGFloat = 190, tips = rx * cos(80 * CGFloat.pi / 180)
func sweep(_ out: CGFloat) -> [CGPoint] {
    var points: [CGPoint] = []
    for i in 0...720 {
        let a = -CGFloat(i) / 720 * .pi
        let normal = CGPoint(x: ry * cos(a), y: rx * sin(a)), length = hypot(normal.x, normal.y)
        let p = CGPoint(x: rx * cos(a) + normal.x / length * out, y: ry * sin(a) + normal.y / length * out)
        if p.x <= tips, let last = points.last {
            // Cut where it crosses the line.
            let t = (last.x - tips) / (last.x - p.x)
            points.append(CGPoint(x: tips, y: last.y + (p.y - last.y) * t))
            break
        }
        points.append(p)
    }
    return points
}
let step = weight + gap
for i in 0..<4 {
    let arc = CGMutablePath()
    arc.addLines(between: sweep(CGFloat(i) * step))
    stroke(arc)
}
// 勿's 横: the stroke across, from the first sweep to the outermost, which turns down from its end.
// Over it, one gap above, 日's foot, as long as it.
for y in [0, step] {
    let bar = CGMutablePath()
    bar.addLines(between: [CGPoint(x: rx, y: y), CGPoint(x: rx + 3 * step, y: y)])
    stroke(bar)
}

/// The mark, `across` wide at most, centred on its outline at `centre`.
func drawMark(in context: CGContext, across: CGFloat, centre: CGPoint, colour: CGColor) {
    let box = shapes.map(\.boundingBoxOfPath).reduce(CGRect.null) { $0.union($1) }
    let scale = across / max(box.width, box.height)
    context.saveGState()
    context.translateBy(x: centre.x, y: centre.y)
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: -box.midX, y: -box.midY)
    context.setFillColor(colour)
    for shape in shapes {
        context.addPath(shape)
        context.fillPath()
    }
    context.restoreGState()
}

let arguments = CommandLine.arguments
let output = arguments.count > 1 ? arguments[1] : "leitmotif.png"
func write(_ bitmap: NSBitmapImageRep?) {
    guard let png = bitmap?.representation(using: .png, properties: [:]) else { fatalError("couldn't draw the icon") }
    try! png.write(to: URL(fileURLWithPath: output))
    print("drew \(output)")
}

// `--mark <pixels>`: just the mark, black on clear, that many pixels square: the menu bar's (macOS tints it).
if arguments.count > 3, arguments[2] == "--mark", let pixels = Int(arguments[3]) {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    drawMark(in: context, across: CGFloat(pixels) * 0.9, centre: CGPoint(x: CGFloat(pixels) / 2, y: CGFloat(pixels) / 2), colour: CGColor(gray: 0, alpha: 1))
    write(bitmap)
    exit(0)
}

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let context = NSGraphicsContext.current!.cgContext

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func grey(_ white: CGFloat, _ alpha: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [white, white, white, alpha])! }
let ink = grey(0.95)

// The tile, on Apple's icon grid (824 square, corners about 185): black paper, a little lighter at the upper left,
// its rim just catching the light.
let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: grey(0, 0.3))
context.addPath(tile)
context.setFillColor(grey(0))
context.fillPath()
context.restoreGState()
context.saveGState()
context.addPath(tile)
context.clip()
let paper = CGGradient(colorsSpace: space, colors: [grey(0.14), grey(0.02)] as CFArray, locations: nil)!
context.drawLinearGradient(paper, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
context.restoreGState()
context.addPath(tile)
context.setLineWidth(6)
context.setStrokeColor(grey(1, 0.12))
context.strokePath()

drawMark(in: context, across: 440, centre: CGPoint(x: size / 2, y: size / 2), colour: ink)

image.unlockFocus()
write(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
