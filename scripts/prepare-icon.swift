#!/usr/bin/env swift
import AppKit

guard CommandLine.arguments.count >= 3 else {
    fputs("usage: prepare-icon.swift <input> <output>\n", stderr)
    exit(1)
}

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])

guard let source = NSImage(contentsOf: input),
      let tiff = source.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff)
else {
    fputs("Could not read \(input.path)\n", stderr)
    exit(1)
}

let width = bitmap.pixelsWide
let height = bitmap.pixelsHigh

func pixel(_ x: Int, _ y: Int) -> (CGFloat, CGFloat, CGFloat) {
    let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
    return (
        color?.redComponent ?? 1,
        color?.greenComponent ?? 1,
        color?.blueComponent ?? 1
    )
}

func distance(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
    hypot(hypot(a.0 - b.0, a.1 - b.1), a.2 - b.2)
}

let corners = [
    pixel(2, 2),
    pixel(width - 3, 2),
    pixel(2, height - 3),
    pixel(width - 3, height - 3)
]
let cream = (
    corners.map(\.0).reduce(0, +) / 4,
    corners.map(\.1).reduce(0, +) / 4,
    corners.map(\.2).reduce(0, +) / 4
)

var minX = width, minY = height, maxX = 0, maxY = 0
for y in 0..<height {
    for x in 0..<width {
        let color = pixel(x, y)
        // Keep anything that isn't the cream field — the pencil body, ferrule, eraser, and lead.
        if distance(color, cream) > 0.08 {
            minX = min(minX, x)
            minY = min(minY, y)
            maxX = max(maxX, x)
            maxY = max(maxY, y)
        }
    }
}

guard maxX > minX, maxY > minY else {
    fputs("Could not find pencil pixels in \(input.path)\n", stderr)
    exit(1)
}

let inset = 8
minX = max(0, minX - inset)
minY = max(0, minY - inset)
maxX = min(width - 1, maxX + inset)
maxY = min(height - 1, maxY + inset)

let crop = NSRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
guard let cropped = bitmap.cgImage?.cropping(to: crop) else {
    fputs("Could not crop pencil\n", stderr)
    exit(1)
}

let canvas: CGFloat = 1024
let fill: CGFloat = 0.84
let scale = min(canvas * fill / crop.width, canvas * fill / crop.height)
let drawSize = NSSize(width: crop.width * scale, height: crop.height * scale)
let origin = NSPoint(
    x: (canvas - drawSize.width) / 2,
    y: (canvas - drawSize.height) / 2
)

let icon = NSImage(size: NSSize(width: canvas, height: canvas))
icon.lockFocus()
NSGraphicsContext.current?.imageInterpolation = .high
NSGraphicsContext.current?.shouldAntialias = true
NSColor(srgbRed: cream.0, green: cream.1, blue: cream.2, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: canvas, height: canvas).fill()
let croppedImage = NSImage(cgImage: cropped, size: crop.size)
croppedImage.draw(
    in: NSRect(origin: origin, size: drawSize),
    from: NSRect(origin: .zero, size: crop.size),
    operation: .sourceOver,
    fraction: 1
)
icon.unlockFocus()

guard let outTiff = icon.tiffRepresentation,
      let outRep = NSBitmapImageRep(data: outTiff),
      let png = outRep.representation(using: .png, properties: [:])
else {
    fputs("Could not encode icon PNG\n", stderr)
    exit(1)
}

try png.write(to: output)
print("Wrote \(output.path)  pencil \(Int(crop.width))×\(Int(crop.height)) → \(Int(drawSize.width))×\(Int(drawSize.height))")
