#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: make_icon.swift <input_image> <output_png> [output_icns]\n", stderr)
    exit(1)
}

let inputPath = CommandLine.arguments[1]
let outputPNGPath = CommandLine.arguments[2]
let outputICNSPath = CommandLine.arguments.count >= 4 ? CommandLine.arguments[3] : nil

guard let srcImage = NSImage(contentsOfFile: inputPath),
      let cgSource = srcImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to load input image: \(inputPath)\n", stderr)
    exit(1)
}

func renderIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.interpolationQuality = .high

    let s = CGFloat(size)
    // Official macOS HIG app icon grid: 824x824 tile centered on 1024x1024 canvas
    let inset = s * (100.0 / 1024.0)
    let tileRect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let cornerRadius = tileRect.width * 0.2237

    let squirclePath = NSBezierPath(roundedRect: tileRect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Soft macOS icon drop shadow
    cg.saveGState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.014)
    shadow.shadowBlurRadius = s * 0.028
    shadow.set()
    NSColor.black.setFill()
    squirclePath.fill()
    cg.restoreGState()

    // Clip to squircle and draw source artwork
    cg.saveGState()
    squirclePath.addClip()
    cg.draw(cgSource, in: tileRect)

    // Subtle top inner glass rim highlight
    let strokePath = NSBezierPath(
        roundedRect: tileRect.insetBy(dx: s * 0.002, dy: s * 0.002),
        xRadius: cornerRadius,
        yRadius: cornerRadius
    )
    NSColor.white.withAlphaComponent(0.18).setStroke()
    strokePath.lineWidth = max(1.0, s * 0.004)
    strokePath.stroke()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func pngData(for rep: NSBitmapImageRep) -> Data {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG\n", stderr)
        exit(1)
    }
    return data
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var big = value.bigEndian
    withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
}

let masterRep = renderIcon(size: 1024)
let masterPNG = pngData(for: masterRep)
try! masterPNG.write(to: URL(fileURLWithPath: outputPNGPath))

if let icnsPath = outputICNSPath {
    // Standard Apple ICNS PNG chunks (16px through 1024px @1x and @2x)
    let entries: [(String, Int)] = [
        ("icp4", 16),   // 16x16 @1x
        ("ic11", 32),   // 16x16 @2x
        ("icp5", 32),   // 32x32 @1x
        ("ic12", 64),   // 32x32 @2x
        ("ic07", 128),  // 128x128 @1x
        ("ic13", 256),  // 128x128 @2x
        ("ic08", 256),  // 256x256 @1x
        ("ic14", 512),  // 256x256 @2x
        ("ic09", 512),  // 512x512 @1x
        ("ic10", 1024)  // 512x512 @2x
    ]

    var pngCache: [Int: Data] = [1024: masterPNG]
    var chunks = Data()

    for (fourCC, px) in entries {
        let imgData: Data
        if let cached = pngCache[px] {
            imgData = cached
        } else {
            imgData = pngData(for: renderIcon(size: px))
            pngCache[px] = imgData
        }
        chunks.append(fourCC.data(using: .ascii)!)
        appendUInt32BE(UInt32(8 + imgData.count), to: &chunks)
        chunks.append(imgData)
    }

    var icns = Data()
    icns.append("icns".data(using: .ascii)!)
    appendUInt32BE(UInt32(8 + chunks.count), to: &icns)
    icns.append(chunks)

    try! icns.write(to: URL(fileURLWithPath: icnsPath))
}

print("Generated AppIcon.png and AppIcon.icns successfully.")
