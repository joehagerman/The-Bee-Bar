#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_app_icon.swift <output_icns_path> [preview_png_path]\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let previewPngPath = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : nil

func renderAppIcon(pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )
    guard let bitmap = rep else { return nil }
    bitmap.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

    let rect = NSRect(origin: .zero, size: NSSize(width: size, height: size))
    let inset = size * 0.04
    let iconRect = rect.insetBy(dx: inset, dy: inset)
    let cornerRadius = iconRect.width * 0.225
    let path = NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius)

    let gradient = NSGradient(colors: [
        NSColor(red: 28 / 255, green: 25 / 255, blue: 23 / 255, alpha: 1.0),
        NSColor(red: 69 / 255, green: 45 / 255, blue: 14 / 255, alpha: 1.0),
        NSColor(red: 180 / 255, green: 105 / 255, blue: 14 / 255, alpha: 1.0)
    ])
    gradient?.draw(in: path, angle: -55)

    NSColor(white: 1.0, alpha: 0.22).setStroke()
    path.lineWidth = max(1.0, size * 0.008)
    path.stroke()

    let fontSize = size * 0.56
    let font = NSFont(name: "Apple Color Emoji", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
    let str = NSAttributedString(string: "\u{1F41D}", attributes: [.font: font])
    let strSize = str.size()
    let drawPoint = NSPoint(
        x: (size - strSize.width) / 2.0,
        y: (size - strSize.height) / 2.0 - size * 0.02
    )
    str.draw(at: drawPoint)

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])
}

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon_\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    guard let data = renderAppIcon(pixelSize: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: tempDir.appendingPathComponent(filename))
    if filename == "icon_512x512.png", let previewPath = previewPngPath {
        try? data.write(to: URL(fileURLWithPath: previewPath))
    }
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tempDir.path, "-o", outputIcnsPath]
try proc.run()
proc.waitUntilExit()

if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
