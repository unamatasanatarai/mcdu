// Draws Resources/AppIcon.png (SPEC.md §12.8): a Total Commander window in a macOS rounded square.
// Offscreen Core Graphics only, no window. Usage:
//   swiftc -o /tmp/gen scripts/generate_icon.swift && /tmp/gen Resources/AppIcon.png
import AppKit

let size = 1024
let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.png"

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Work top-down like a screen.
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

func fill(_ rect: CGRect, _ color: CGColor) {
    ctx.setFillColor(color)
    ctx.fill(rect)
}

func gradient(_ rect: CGRect, _ top: Int, _ bottom: Int, horizontal: Bool = false) {
    let g = CGGradient(colorsSpace: space, colors: [rgb(top), rgb(bottom)] as CFArray, locations: [0, 1])!
    ctx.saveGState()
    ctx.clip(to: rect)
    let end = horizontal ? CGPoint(x: rect.maxX, y: rect.minY) : CGPoint(x: rect.minX, y: rect.maxY)
    ctx.drawLinearGradient(g, start: rect.origin, end: end, options: [])
    ctx.restoreGState()
}

/// Windows-classic 3D edge: light on top/left, dark on bottom/right (or the reverse when sunken).
func bevel(_ rect: CGRect, sunken: Bool, width w: CGFloat = 4) {
    let light = rgb(0xFFFFFF), dark = rgb(0x404040)
    fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: w), sunken ? dark : light)
    fill(CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height), sunken ? dark : light)
    fill(CGRect(x: rect.minX, y: rect.maxY - w, width: rect.width, height: w), sunken ? light : dark)
    fill(CGRect(x: rect.maxX - w, y: rect.minY, width: w, height: rect.height), sunken ? light : dark)
}

func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ pt: CGFloat, _ color: Int, bold: Bool = true) {
    let font = NSFont.monospacedSystemFont(ofSize: pt, weight: bold ? .heavy : .semibold)
    (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: NSColor(cgColor: rgb(color))!])
}

// The rounded square with a soft shadow.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 36, color: rgb(0x000000, 0.45))
ctx.addPath(squircle)
ctx.setFillColor(rgb(0xC0C0C0))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
gradient(body, 0xEDEDED, 0xA9A9A9)
// The window sits a little inside the rounded corners.
ctx.saveGState()
ctx.translateBy(x: 512, y: 512)
ctx.scaleBy(x: 0.9, y: 0.9)
ctx.translateBy(x: -512, y: -512)

// Title bar: the Windows 98 active-caption gradient.
let title = CGRect(x: 150, y: 150, width: 724, height: 96)
gradient(title, 0x000080, 0x1084D0, horizontal: true)
// A little disk glyph, then the name.
fill(CGRect(x: 172, y: 172, width: 52, height: 52), rgb(0xC0C0C0))
fill(CGRect(x: 182, y: 176, width: 32, height: 18), rgb(0x000080))
fill(CGRect(x: 186, y: 204, width: 24, height: 14), rgb(0xFFFFFF))
text("mcdu", 244, 160, 64, 0xFFFFFF)
for (i, glyph) in ["_", "□", "×"].enumerated() {
    let r = CGRect(x: 700 + CGFloat(i) * 56, y: 172, width: 48, height: 48)
    fill(r, rgb(0xC0C0C0))
    bevel(r, sunken: false, width: 3)
    text(glyph, r.minX + 11, r.minY - 2, 36, 0x000000)
}

// Two navy panels.
let panels = [CGRect(x: 150, y: 266, width: 354, height: 500), CGRect(x: 520, y: 266, width: 354, height: 500)]
for p in panels {
    fill(p, rgb(0x000080))
    bevel(p, sunken: true, width: 5)
}
// Left panel: folders, with the cyan cursor bar.
let names = ["..", "Applications", "Library", "System", "Users", "Volumes", "private", "opt"]
for (i, name) in names.enumerated() {
    let y = 286 + CGFloat(i) * 58
    if i == 4 {
        fill(CGRect(x: 158, y: y - 4, width: 338, height: 56), rgb(0x00A8A8))
        text("/" + name, 172, y, 38, 0x000000)
    } else {
        text("/" + name, 172, y, 38, i == 0 ? 0xFFFF55 : 0x55FFFF)
    }
}
// Right panel: ncdu usage bars, biggest first.
let fills = [10, 8, 6, 5, 3, 2, 1, 1]
for (i, n) in fills.enumerated() {
    let y = 286 + CGFloat(i) * 58
    let bar = "[" + String(repeating: "#", count: n) + String(repeating: " ", count: 10 - n) + "]"
    text(bar, 540, y, 38, i == 0 ? 0xFFFF55 : 0x55FFFF)
}

// Function-key bar: key on grey, label on cyan (the Commander look).
let keys = [("i", "Info"), ("d", "Del"), ("r", "Ref")]
for (i, key) in keys.enumerated() {
    let x = 150 + CGFloat(i) * 244
    let r = CGRect(x: x, y: 784, width: 236, height: 84)
    fill(r, rgb(0xC0C0C0))
    bevel(r, sunken: false, width: 4)
    text(key.0, x + 16, 790, 52, 0x000000)
    fill(CGRect(x: x + 62, y: 796, width: 160, height: 60), rgb(0x00A8A8))
    text(key.1, x + 74, 794, 50, 0x000000)
}

ctx.restoreGState()

// A thin gloss along the top edge.
let gloss = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.55), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 150), options: [])
ctx.restoreGState()

// A light rim around the rounded square.
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 3, dy: 3), cornerWidth: 182, cornerHeight: 182, transform: nil))
ctx.setStrokeColor(rgb(0xFFFFFF, 0.7))
ctx.setLineWidth(6)
ctx.strokePath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
print("wrote \(path)")
