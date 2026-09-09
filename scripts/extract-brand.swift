#!/usr/bin/env swift
import AppKit

guard CommandLine.arguments.count >= 3 else {
    fputs("usage: extract-brand.swift <brand-sheet.png> <resources-dir>\n", stderr)
    exit(1)
}

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let resources = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)

guard let source = NSImage(contentsOf: input),
      let tiff = source.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let cg = bitmap.cgImage
else {
    fputs("Could not read \(input.path)\n", stderr)
    exit(1)
}

let width = bitmap.pixelsWide
let height = bitmap.pixelsHigh

func lumaAt(_ x: Int, _ y: Int) -> CGFloat {
    let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
    let r = color?.redComponent ?? 1
    let g = color?.greenComponent ?? 1
    let b = color?.blueComponent ?? 1
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

func writePNG(_ image: NSImage, name: String) {
    try! FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    let url = resources.appendingPathComponent(name)
    let size = image.size
    let pixelsW = max(1, Int(round(size.width)))
    let pixelsH = max(1, Int(round(size.height)))
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelsW,
        pixelsHigh: pixelsH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fputs("Failed to encode \(name)\n", stderr)
        exit(1)
    }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    NSColor.clear.setFill()
    NSRect(origin: .zero, size: size).fill()
    image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode \(name)\n", stderr)
        exit(1)
    }
    try! data.write(to: url)
    print("Wrote \(name) \(pixelsW)×\(pixelsH)")
}

struct Box {
    var minX: Int
    var minY: Int
    var maxX: Int
    var maxY: Int
    var count: Int
    var width: Int { maxX - minX + 1 }
    var height: Int { maxY - minY + 1 }
    var area: Int { width * height }
    var cx: Double { Double(minX + maxX) / 2 }
}

func darkBoxes() -> [Box] {
    var visited = [Bool](repeating: false, count: width * height)
    var found: [Box] = []
    func idx(_ x: Int, _ y: Int) -> Int { y * width + x }
    for y in 0..<height {
        for x in 0..<width {
            if visited[idx(x, y)] || lumaAt(x, y) >= 0.22 { continue }
            var stack = [(x, y)]
            visited[idx(x, y)] = true
            var box = Box(minX: x, minY: y, maxX: x, maxY: y, count: 0)
            while let (cx, cy) = stack.popLast() {
                box.count += 1
                box.minX = min(box.minX, cx)
                box.minY = min(box.minY, cy)
                box.maxX = max(box.maxX, cx)
                box.maxY = max(box.maxY, cy)
                for (nx, ny) in [(cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)] {
                    if nx < 0 || ny < 0 || nx >= width || ny >= height { continue }
                    if visited[idx(nx, ny)] || lumaAt(nx, ny) >= 0.22 { continue }
                    visited[idx(nx, ny)] = true
                    stack.append((nx, ny))
                }
            }
            if box.count >= 400 { found.append(box) }
        }
    }
    return found.sorted { $0.area > $1.area }
}

func crop(_ box: Box, pad: Int) -> CGImage? {
    let x = max(0, box.minX - pad)
    let y = max(0, box.minY - pad)
    let w = min(width - x, box.width + pad * 2)
    let h = min(height - y, box.height + pad * 2)
    return cg.cropping(to: CGRect(x: x, y: y, width: w, height: h))
}

func pixelBuffer(_ image: CGImage) -> (UnsafeMutablePointer<UInt8>, Int, Int, CGContext) {
    let w = image.width
    let h = image.height
    let ctx = CGContext(
        data: nil,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let ptr = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
    return (ptr, w, h, ctx)
}

func luma(_ ptr: UnsafeMutablePointer<UInt8>, _ w: Int, _ x: Int, _ y: Int) -> CGFloat {
    let i = (y * w + x) * 4
    return (0.2126 * CGFloat(ptr[i]) + 0.7152 * CGFloat(ptr[i + 1]) + 0.0722 * CGFloat(ptr[i + 2])) / 255
}

/// Knock out light pixels connected to the crop border; keep remaining non-dark pixels as the glyph.
func interiorGlyph(_ image: CGImage, keepBright: Bool) -> NSImage {
    let (ptr, w, h, ctx) = pixelBuffer(image)
    var outside = [Bool](repeating: false, count: w * h)
    var stack: [(Int, Int)] = []
    func push(_ x: Int, _ y: Int) {
        let i = y * w + x
        if outside[i] { return }
        if luma(ptr, w, x, y) < 0.28 { return }
        outside[i] = true
        stack.append((x, y))
    }
    for x in 0..<w {
        push(x, 0)
        push(x, h - 1)
    }
    for y in 0..<h {
        push(0, y)
        push(w - 1, y)
    }
    while let (x, y) = stack.popLast() {
        if x + 1 < w { push(x + 1, y) }
        if x > 0 { push(x - 1, y) }
        if y + 1 < h { push(x, y + 1) }
        if y > 0 { push(x, y - 1) }
    }

    var minX = w, minY = h, maxX = 0, maxY = 0
    for y in 0..<h {
        for x in 0..<w {
            let i = (y * w + x) * 4
            let bright = luma(ptr, w, x, y) >= 0.28
            let keep: Bool
            if keepBright {
                keep = bright && !outside[y * w + x]
            } else {
                keep = !bright
            }
            if keep {
                if !keepBright {
                    ptr[i] = 0
                    ptr[i + 1] = 0
                    ptr[i + 2] = 0
                    ptr[i + 3] = 255
                }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            } else {
                ptr[i] = 0
                ptr[i + 1] = 0
                ptr[i + 2] = 0
                ptr[i + 3] = 0
            }
        }
    }
    let out = ctx.makeImage()!
    guard maxX > minX, maxY > minY else {
        return NSImage(cgImage: out, size: NSSize(width: w, height: h))
    }
    let pad = 2
    let rect = CGRect(
        x: max(0, minX - pad),
        y: max(0, minY - pad),
        width: min(w - max(0, minX - pad), maxX - minX + 1 + pad * 2),
        height: min(h - max(0, minY - pad), maxY - minY + 1 + pad * 2)
    )
    let cropped = out.cropping(to: rect)!
    return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
}

func squareCanvas(side: CGFloat, fill: NSColor, artwork: NSImage, fillFraction: CGFloat) -> NSImage {
    let canvas = NSImage(size: NSSize(width: side, height: side))
    canvas.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .high
    fill.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()
    let scale = min(
        side * fillFraction / artwork.size.width,
        side * fillFraction / artwork.size.height
    )
    let drawSize = NSSize(width: artwork.size.width * scale, height: artwork.size.height * scale)
    artwork.draw(
        in: NSRect(
            x: (side - drawSize.width) / 2,
            y: (side - drawSize.height) / 2,
            width: drawSize.width,
            height: drawSize.height
        ),
        from: NSRect(origin: .zero, size: artwork.size),
        operation: .sourceOver,
        fraction: 1
    )
    canvas.unlockFocus()
    return canvas
}

func templateFromPencil(_ artwork: NSImage, side: CGFloat) -> NSImage {
    let canvas = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
        NSGraphicsContext.current?.imageInterpolation = .high
        let scale = min(
            (rect.width * 0.88) / artwork.size.width,
            (rect.height * 0.88) / artwork.size.height
        )
        let drawSize = NSSize(width: artwork.size.width * scale, height: artwork.size.height * scale)
        artwork.draw(
            in: NSRect(
                x: (rect.width - drawSize.width) / 2,
                y: (rect.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            ),
            from: NSRect(origin: .zero, size: artwork.size),
            operation: .sourceOver,
            fraction: 1
        )
        return true
    }
    canvas.isTemplate = true
    return canvas
}

let dark = darkBoxes()
print("Dark regions: \(dark.prefix(8).map { "\($0.width)×\($0.height) @ \($0.minX),\($0.minY)" })")
guard let hero = dark.first, let heroCG = crop(hero, pad: 8) else {
    fputs("No hero tile\n", stderr)
    exit(1)
}

let whitePencil = interiorGlyph(heroCG, keepBright: true)
writePNG(whitePencil, name: "PencilGlyph.png")

let dock = squareCanvas(side: 1024, fill: .black, artwork: whitePencil, fillFraction: 0.74)
writePNG(dock, name: "icon-1024.png")

func blackGlyph(_ artwork: NSImage) -> NSImage {
    let size = artwork.size
    let glyph = NSImage(size: size)
    glyph.lockFocus()
    artwork.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
    NSColor.black.setFill()
    NSRect(origin: .zero, size: size).fill(using: .sourceIn)
    glyph.unlockFocus()
    return glyph
}

let lightIcon = squareCanvas(side: 1024, fill: .white, artwork: blackGlyph(whitePencil), fillFraction: 0.74)
writePNG(lightIcon, name: "icon-1024-light.png")

writePNG(templateFromPencil(blackGlyph(whitePencil), side: 36), name: "MenuBarPencil.png")
writePNG(templateFromPencil(blackGlyph(whitePencil), side: 64), name: "ToolbarPencil.png")

func knockoutSheetBackground(_ image: CGImage) -> NSImage {
    let (ptr, w, h, ctx) = pixelBuffer(image)
    let corner = luma(ptr, w, 2, 2)
    var outside = [Bool](repeating: false, count: w * h)
    var stack: [(Int, Int)] = []
    func push(_ x: Int, _ y: Int) {
        let i = y * w + x
        if outside[i] { return }
        if abs(luma(ptr, w, x, y) - corner) > 0.08 { return }
        outside[i] = true
        stack.append((x, y))
    }
    for x in 0..<w {
        push(x, 0)
        push(x, h - 1)
    }
    for y in 0..<h {
        push(0, y)
        push(w - 1, y)
    }
    while let (x, y) = stack.popLast() {
        if x + 1 < w { push(x + 1, y) }
        if x > 0 { push(x - 1, y) }
        if y + 1 < h { push(x, y + 1) }
        if y > 0 { push(x, y - 1) }
    }
    var minX = w, minY = h, maxX = 0, maxY = 0
    for y in 0..<h {
        for x in 0..<w {
            let i = (y * w + x) * 4
            if outside[y * w + x] {
                ptr[i] = 0
                ptr[i + 1] = 0
                ptr[i + 2] = 0
                ptr[i + 3] = 0
            } else {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
    }
    let out = ctx.makeImage()!
    let pad = 4
    let rect = CGRect(
        x: max(0, minX - pad),
        y: max(0, minY - pad),
        width: min(w - max(0, minX - pad), maxX - minX + 1 + pad * 2),
        height: min(h - max(0, minY - pad), maxY - minY + 1 + pad * 2)
    )
    let cropped = out.cropping(to: rect)!
    return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
}

let wordY0 = Int(Double(height) * 0.78)
let wordY1 = Int(Double(height) * 0.96)
if let wordCG = cg.cropping(to: CGRect(x: 160, y: wordY0, width: width - 320, height: max(40, wordY1 - wordY0))) {
    writePNG(knockoutSheetBackground(wordCG), name: "Wordmark.png")
}

print("Done")
