// Draws Resources/AppIcon.png (SPEC.md §12.8): a minimal Commander panel in a macOS rounded square.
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

// The rounded square (Apple's 824 pt grid on 1024), navy, with a soft shadow.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 30, color: rgb(0x000000, 0.4))
ctx.addPath(squircle)
ctx.setFillColor(rgb(0x00006E))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
let background = CGGradient(colorsSpace: space, colors: [rgb(0x0A1AA8), rgb(0x000066)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(background, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
ctx.restoreGState()

// The panel's double-line frame (═ ║), in cyan.
ctx.setStrokeColor(rgb(0x55FFFF, 0.9))
ctx.setLineWidth(10)
for inset: CGFloat in [196, 222] {
    ctx.stroke(CGRect(x: inset, y: inset, width: 1024 - 2 * inset, height: 1024 - 2 * inset))
}

// Usage bars, biggest first; the top one is the cursor row.
let left: CGFloat = 286, full: CGFloat = 452, height: CGFloat = 76
for (i, fraction) in [1.0, 0.68, 0.44, 0.24].enumerated() {
    let rect = CGRect(x: left, y: 300 + CGFloat(i) * 118, width: full * CGFloat(fraction), height: height)
    ctx.setFillColor(i == 0 ? rgb(0x55FFFF) : rgb(0x55FFFF, 0.55))
    ctx.fill(rect)
}

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
print("wrote \(path)")
