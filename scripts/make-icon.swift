import AppKit
import CoreGraphics

// Renders the 1024×1024 Crab app icon entirely in code (no image assets, no AI image generator):
// a coral squircle with a soft glass highlight and a seven-bar white audio waveform.

let canvas: CGFloat = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(canvas),
    pixelsHigh: Int(canvas),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
ctx.clear(CGRect(x: 0, y: 0, width: canvas, height: canvas))
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// MARK: Background squircle

let squircle = CGRect(x: 92, y: 92, width: 840, height: 840)
let bodyPath = NSBezierPath(roundedRect: squircle, xRadius: 188, yRadius: 188)

ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 34, color: NSColor.black.withAlphaComponent(0.30).cgColor)
NSColor(calibratedRed: 0.90, green: 0.25, blue: 0.22, alpha: 1).setFill()
bodyPath.fill()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 1.00, green: 0.64, blue: 0.36, alpha: 1),
    NSColor(calibratedRed: 0.89, green: 0.21, blue: 0.22, alpha: 1),
])!
gradient.draw(in: bodyPath, angle: -55)

// Soft glass highlight at the top and a thin inner rim.
let highlight = NSBezierPath(ovalIn: CGRect(x: 150, y: 470, width: 724, height: 520))
NSColor.white.withAlphaComponent(0.10).setFill()
highlight.fill()
NSColor.white.withAlphaComponent(0.22).setStroke()
let rim = NSBezierPath(roundedRect: squircle.insetBy(dx: 5, dy: 5), xRadius: 183, yRadius: 183)
rim.lineWidth = 6
rim.stroke()

// MARK: Audio waveform (the original mark)

let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

func bar(x: CGFloat, centerY: CGFloat, width: CGFloat, height: CGFloat) {
    let rect = CGRect(x: x, y: centerY - height / 2, width: width, height: height)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
    ctx.setFillColor(white)
    ctx.fillPath()
}

let barHeights: [CGFloat] = [140, 270, 410, 560, 380, 240, 140]
let barWidth: CGFloat = 64
let barSpacing: CGFloat = 96
let barStartX: CGFloat = 192
for (index, height) in barHeights.enumerated() {
    bar(x: barStartX + CGFloat(index) * barSpacing, centerY: 512, width: barWidth, height: height)
}

NSGraphicsContext.restoreGraphicsState()

guard CommandLine.arguments.count > 1 else {
    fputs("usage: make-icon.swift <out.png>\n", stderr)
    exit(2)
}
let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
