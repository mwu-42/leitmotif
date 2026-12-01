import AppKit

// leitmotif's icon: 易 ("change", the symbol on dredg's album Leitmotif), drawn from a Song-style serif,
// white on black like toyl's. Drawn at 1024 points; make.sh makes the .icns from it.
// Usage: draw <out.png> [font name]

let size: CGFloat = 1024
let fontName = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "STSongti-SC-Black"
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let context = NSGraphicsContext.current!.cgContext

// The tile, on Apple's icon grid: 824 square, corners about 185.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)
context.saveGState()
let shadow = NSShadow()
shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
shadow.shadowBlurRadius = 28
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.set()
NSColor.black.setFill()
shape.fill()
context.restoreGState()

// The character, scaled so its outline (not its em square) is 560 across at most, and centred on it.
guard let font = NSFont(name: fontName, size: 1000) else { fatalError("no font \(fontName)") }
var glyph = CGGlyph(0)
var character = UniChar(("易" as Unicode.Scalar).value)
guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1), let outline = CTFontCreatePathForGlyph(font, glyph, nil) else {
    fatalError("no 易 in \(fontName)")
}
let box = outline.boundingBoxOfPath
let scale = 560 / max(box.width, box.height)
context.translateBy(x: size / 2, y: size / 2)
context.scaleBy(x: scale, y: scale)
context.translateBy(x: -box.midX, y: -box.midY)
context.addPath(outline)
context.setFillColor(NSColor.white.cgColor)
context.fillPath()

image.unlockFocus()

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "leitmotif.png"
guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("couldn't draw the icon") }
try! png.write(to: URL(fileURLWithPath: output))
print("drew \(output)")
