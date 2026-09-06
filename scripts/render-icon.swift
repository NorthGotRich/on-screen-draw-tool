#!/usr/bin/env swift
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

NSGraphicsContext.current?.imageInterpolation = .high
NSGraphicsContext.current?.shouldAntialias = true

NSColor(srgbRed: 0.953, green: 0.894, blue: 0.769, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()

let center = CGPoint(x: size / 2, y: size / 2)
let transform = NSAffineTransform()
transform.translateX(by: center.x, yBy: center.y)
transform.rotate(byDegrees: -48)
transform.concat()

func roundedRect(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

let streak = NSBezierPath()
streak.move(to: CGPoint(x: -40, y: -20))
streak.line(to: CGPoint(x: 310, y: 18))
streak.lineWidth = 54
streak.lineCapStyle = .round
NSColor(srgbRed: 0.96, green: 0.78, blue: 0.18, alpha: 0.72).setStroke()
streak.stroke()

let body = roundedRect(NSRect(x: -340, y: -46, width: 520, height: 92), radius: 18)
NSColor(srgbRed: 0.35, green: 0.22, blue: 0.12, alpha: 1).setFill()
body.fill()

let wood = roundedRect(NSRect(x: 80, y: -46, width: 150, height: 92), radius: 8)
NSColor(srgbRed: 0.83, green: 0.64, blue: 0.38, alpha: 1).setFill()
wood.fill()

let ferrule = roundedRect(NSRect(x: -188, y: -50, width: 78, height: 100), radius: 10)
NSColor(srgbRed: 0.82, green: 0.68, blue: 0.22, alpha: 1).setFill()
ferrule.fill()
NSColor(srgbRed: 0.62, green: 0.5, blue: 0.12, alpha: 1).setStroke()
let ferruleStroke = roundedRect(NSRect(x: -188, y: -50, width: 78, height: 100), radius: 10)
ferruleStroke.lineWidth = 6
ferruleStroke.stroke()
for y in [-18, 0, 18] as [CGFloat] {
    let groove = NSBezierPath()
    groove.move(to: CGPoint(x: -180, y: y))
    groove.line(to: CGPoint(x: -118, y: y))
    groove.lineWidth = 3
    NSColor(srgbRed: 0.62, green: 0.5, blue: 0.12, alpha: 0.7).setStroke()
    groove.stroke()
}

let eraser = roundedRect(NSRect(x: -348, y: -46, width: 168, height: 92), radius: 22)
NSColor(srgbRed: 0.91, green: 0.55, blue: 0.62, alpha: 1).setFill()
eraser.fill()

let tip = NSBezierPath()
tip.move(to: CGPoint(x: 210, y: -46))
tip.line(to: CGPoint(x: 210, y: 46))
tip.line(to: CGPoint(x: 348, y: 0))
tip.close()
NSColor(srgbRed: 0.83, green: 0.64, blue: 0.38, alpha: 1).setFill()
tip.fill()

let lead = NSBezierPath()
lead.move(to: CGPoint(x: 300, y: -16))
lead.line(to: CGPoint(x: 300, y: 16))
lead.line(to: CGPoint(x: 348, y: 0))
lead.close()
NSColor(srgbRed: 0.18, green: 0.16, blue: 0.14, alpha: 1).setFill()
lead.fill()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:])
else {
    fputs("Could not encode icon PNG\n", stderr)
    exit(1)
}

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png")
try png.write(to: output)
print("Wrote \(output.path)")
