#!/usr/bin/env swift
import AppKit

/// Full-bleed 1024 Screen Draw icon.
/// macOS applies the Dock squircle — do not pre-round the canvas.

let canvas: CGFloat = 1024
let output = URL(
    fileURLWithPath: CommandLine.arguments.count > 1
        ? CommandLine.arguments[1]
        : "icon-1024.png"
)

func srgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

guard let rep = NSBitmapImageRep(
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
) else {
    fputs("Could not create bitmap\n", stderr)
    exit(1)
}

rep.size = NSSize(width: canvas, height: canvas)
NSGraphicsContext.saveGraphicsState()
guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Could not create graphics context\n", stderr)
    exit(1)
}
NSGraphicsContext.current = context
NSGraphicsContext.current?.imageInterpolation = .high
NSGraphicsContext.current?.shouldAntialias = true
NSGraphicsContext.current?.cgContext.setShouldAntialias(true)
NSGraphicsContext.current?.cgContext.setAllowsAntialiasing(true)

let bounds = NSRect(x: 0, y: 0, width: canvas, height: canvas)

let base = srgb(0x1C1C1E)
let lift = srgb(0x242629)
base.setFill()
bounds.fill()

let wash = NSGradient(colors: [lift.withAlphaComponent(0.55), .clear, srgb(0x000000, 0.18)])
wash?.draw(in: bounds, relativeCenterPosition: NSPoint(x: -0.18, y: 0.22))

let rim = NSBezierPath(rect: bounds.insetBy(dx: 1.25, dy: 1.25))
rim.lineWidth = 2
srgb(0xFFFFFF, 0.10).setStroke()
rim.stroke()

let inner = NSBezierPath(rect: bounds.insetBy(dx: 3.5, dy: 3.5))
inner.lineWidth = 1
srgb(0xFFFFFF, 0.06).setStroke()
inner.stroke()

NSGraphicsContext.current?.cgContext.saveGState()
let center = CGPoint(x: canvas * 0.5 - 8, y: canvas * 0.5 + 10)
NSGraphicsContext.current?.cgContext.translateBy(x: center.x, y: center.y)
NSGraphicsContext.current?.cgContext.rotate(by: -44.0 * .pi / 180)

let halfW: CGFloat = 64
let rear: CGFloat = -392
let shoulder: CGFloat = 236
let neck: CGFloat = 332
let tip: CGFloat = 428
let graphiteStart: CGFloat = 354

func pencilSilhouette(to graphite: Bool) -> NSBezierPath {
    let path = NSBezierPath()
    let end = graphite ? tip : graphiteStart
    let endHalf: CGFloat = graphite ? 0 : 11
    path.move(to: CGPoint(x: rear + halfW, y: halfW))
    path.line(to: CGPoint(x: shoulder, y: halfW))
    path.line(to: CGPoint(x: neck, y: 14))
    if graphite {
        path.line(to: CGPoint(x: tip, y: 0))
        path.line(to: CGPoint(x: neck, y: -14))
    } else {
        path.line(to: CGPoint(x: end, y: endHalf))
        path.line(to: CGPoint(x: end, y: -endHalf))
    }
    path.line(to: CGPoint(x: shoulder, y: -halfW))
    path.line(to: CGPoint(x: rear + halfW, y: -halfW))
    path.appendArc(
        withCenter: CGPoint(x: rear + halfW, y: 0),
        radius: halfW,
        startAngle: 270,
        endAngle: 90,
        clockwise: true
    )
    path.close()
    return path
}

let body = pencilSilhouette(to: false)
let whole = pencilSilhouette(to: true)

srgb(0xF5F5F7).setFill()
body.fill()

NSGraphicsContext.current?.saveGraphicsState()
body.addClip()

let shadowPlane = NSBezierPath()
shadowPlane.move(to: CGPoint(x: rear - 20, y: -halfW - 4))
shadowPlane.line(to: CGPoint(x: neck + 20, y: -halfW - 4))
shadowPlane.line(to: CGPoint(x: neck + 20, y: -12))
shadowPlane.line(to: CGPoint(x: rear - 20, y: -14))
shadowPlane.close()
srgb(0xC7C7CC).setFill()
shadowPlane.fill()

let lightPlane = NSBezierPath()
lightPlane.move(to: CGPoint(x: rear - 20, y: halfW + 4))
lightPlane.line(to: CGPoint(x: neck + 20, y: halfW + 4))
lightPlane.line(to: CGPoint(x: neck + 20, y: 18))
lightPlane.line(to: CGPoint(x: rear - 20, y: 20))
lightPlane.close()
srgb(0xFFFFFF).setFill()
lightPlane.fill()

let edge = NSBezierPath()
edge.move(to: CGPoint(x: rear + 10, y: 21))
edge.line(to: CGPoint(x: neck - 8, y: 19))
edge.lineWidth = 3.0
edge.lineCapStyle = .round
srgb(0xFFFFFF, 0.72).setStroke()
edge.stroke()

NSGraphicsContext.current?.restoreGraphicsState()

let taper = NSBezierPath()
taper.move(to: CGPoint(x: shoulder - 2, y: halfW))
taper.line(to: CGPoint(x: neck, y: 14))
taper.line(to: CGPoint(x: graphiteStart, y: 10))
taper.line(to: CGPoint(x: graphiteStart, y: -10))
taper.line(to: CGPoint(x: neck, y: -14))
taper.line(to: CGPoint(x: shoulder - 2, y: -halfW))
taper.close()
srgb(0xE8E5E1).setFill()
taper.fill()

let taperLight = NSBezierPath()
taperLight.move(to: CGPoint(x: shoulder - 2, y: halfW))
taperLight.line(to: CGPoint(x: neck, y: 14))
taperLight.line(to: CGPoint(x: graphiteStart, y: 10))
taperLight.line(to: CGPoint(x: graphiteStart, y: 1))
taperLight.line(to: CGPoint(x: neck, y: 3))
taperLight.line(to: CGPoint(x: shoulder - 2, y: 16))
taperLight.close()
srgb(0xF5F5F7).setFill()
taperLight.fill()

let graphite = NSBezierPath()
graphite.move(to: CGPoint(x: graphiteStart, y: 10.5))
graphite.line(to: CGPoint(x: tip, y: 0))
graphite.line(to: CGPoint(x: graphiteStart, y: -10.5))
graphite.close()
srgb(0x3A3A3C).setFill()
graphite.fill()

let graphiteFace = NSBezierPath()
graphiteFace.move(to: CGPoint(x: graphiteStart, y: 10.5))
graphiteFace.line(to: CGPoint(x: tip, y: 0))
graphiteFace.line(to: CGPoint(x: graphiteStart, y: 1.4))
graphiteFace.close()
srgb(0x555558).setFill()
graphiteFace.fill()

let seam = NSBezierPath()
seam.move(to: CGPoint(x: graphiteStart, y: 10))
seam.line(to: CGPoint(x: graphiteStart, y: -10))
seam.lineWidth = 2.4
srgb(0xC7C7CC, 0.9).setStroke()
seam.stroke()

_ = whole

NSGraphicsContext.current?.cgContext.restoreGState()
NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Could not encode PNG\n", stderr)
    exit(1)
}

try png.write(to: output)
print("Wrote \(output.path)")
