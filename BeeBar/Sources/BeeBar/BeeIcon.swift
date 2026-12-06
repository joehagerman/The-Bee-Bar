//
//  BeeIcon.swift
//  BeeBar
//
//  Renders Retina-sharp U+1F41D (🐝) menu bar icons in 4 selectable styles
//  (White Monochrome, Emoji Colored, All Yellow, Dynamic Status), custom-hue
//  easter-egg variants, and the macOS squircle App Icon.
//

import AppKit

/// Visual state for the menu bar icon and status badge.
public enum BeeStatusIndicatorState: Sendable {
    case connected
    case syncing
    case summarizing
    case warning
    case offline
}

public enum BeeIcon {
    private static let iconPointSize = NSSize(width: 20, height: 20)
    private static let beeGlyph = "\u{1F41D}"

    /// Default icon helper for backward compatibility.
    @MainActor
    public static func createIcon() -> NSImage {
        createBeeMenuBarIcon(style: .emoji, state: .connected)
    }

    /// Renders the menu bar icon at 20x20pt (@2x) for the given style, status state, and shape.
    @MainActor
    public static func createBeeMenuBarIcon(
        style: BeeMenuBarIconStyle,
        state: BeeStatusIndicatorState,
        shape: BeeMenuBarIconShape = .emoji,
        appearance: NSAppearance? = nil
    ) -> NSImage {
        switch style {
        case .emoji:
            if shape == .classic,
               let url = Bundle.main.url(forResource: "trayTemplate@2x", withExtension: "png")
                ?? Bundle.main.url(forResource: "trayTemplate", withExtension: "png"),
               let img = NSImage(contentsOf: url) {
                img.size = iconPointSize
                img.isTemplate = true
                return img
            }
            return renderBaseShape(shape, size: iconPointSize)
        case .white:
            let isLight = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            return renderTintedShape(
                shape: shape,
                color: .white,
                size: iconPointSize,
                addOutlineForLightMode: isLight
            )
        case .yellow:
            let yellow = NSColor(red: 250 / 255, green: 204 / 255, blue: 21 / 255, alpha: 1.0)
            return renderTintedShape(shape: shape, color: yellow, size: iconPointSize, addOutlineForLightMode: false)
        case .statusDynamic:
            return renderTintedShape(shape: shape, color: color(for: state), size: iconPointSize, addOutlineForLightMode: false)
        }
    }

    /// Renders the menu bar icon tinted with a custom rainbow hue (used by Rainbow Hive easter egg).
    @MainActor
    public static func createBeeMenuBarIcon(customHue: CGFloat, shape: BeeMenuBarIconShape = .emoji) -> NSImage {
        let color = NSColor(hue: customHue, saturation: 0.9, brightness: 0.98, alpha: 1.0)
        return renderTintedShape(shape: shape, color: color, size: iconPointSize, addOutlineForLightMode: false)
    }

    /// Renders a polished macOS squircle App Icon with centered `U+1F41D` (`🐝`).
    @MainActor
    public static func createAppIconImage(size: CGFloat = 512) -> NSImage {
        let targetSize = NSSize(width: size, height: size)
        let image = NSImage(size: targetSize)
        image.lockFocus()

        let rect = NSRect(origin: .zero, size: targetSize)
        let inset = size * 0.04
        let iconRect = rect.insetBy(dx: inset, dy: inset)
        let cornerRadius = iconRect.width * 0.225
        let path = NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius)

        // Rich dark-slate-to-warm-amber honey gradient
        let gradient = NSGradient(colors: [
            NSColor(red: 28 / 255, green: 25 / 255, blue: 23 / 255, alpha: 1.0),
            NSColor(red: 69 / 255, green: 45 / 255, blue: 14 / 255, alpha: 1.0),
            NSColor(red: 180 / 255, green: 105 / 255, blue: 14 / 255, alpha: 1.0)
        ])
        gradient?.draw(in: path, angle: -55)

        // Subtle inner highlight border
        NSColor(white: 1.0, alpha: 0.22).setStroke()
        path.lineWidth = max(1.5, size * 0.008)
        path.stroke()

        // Centered high-res U+1F41D (🐝)
        let fontSize = size * 0.56
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Apple Color Emoji", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
        ]
        let str = NSAttributedString(string: beeGlyph, attributes: attrs)
        let strSize = str.size()
        let drawPoint = NSPoint(
            x: (size - strSize.width) / 2.0,
            y: (size - strSize.height) / 2.0 - size * 0.02
        )
        str.draw(at: drawPoint)

        image.unlockFocus()
        return image
    }

    // MARK: - Private Helpers

    private static func color(for state: BeeStatusIndicatorState) -> NSColor {
        switch state {
        case .connected:   return NSColor(red: 34 / 255, green: 197 / 255, blue: 94 / 255, alpha: 1.0)   // #22C55E
        case .syncing:     return NSColor(red: 59 / 255, green: 130 / 255, blue: 246 / 255, alpha: 1.0)  // #3B82F6
        case .summarizing: return NSColor(red: 168 / 255, green: 85 / 255, blue: 247 / 255, alpha: 1.0)  // #A855F7
        case .warning:     return NSColor(red: 249 / 255, green: 115 / 255, blue: 22 / 255, alpha: 1.0)  // #F97316
        case .offline:     return NSColor(red: 239 / 255, green: 68 / 255, blue: 68 / 255, alpha: 1.0)   // #EF4444
        }
    }

    private static func renderEmojiBee(size: NSSize) -> NSImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let bitmap = rep else { return NSImage(size: size) }
        bitmap.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let font = NSFont(name: "Apple Color Emoji", size: 15.5) ?? NSFont.systemFont(ofSize: 15.5)
        let attr = NSAttributedString(string: beeGlyph, attributes: [.font: font])
        let strSize = attr.size()
        attr.draw(at: NSPoint(x: (size.width - strSize.width) / 2, y: (size.height - strSize.height) / 2))
        NSGraphicsContext.restoreGraphicsState()

        let img = NSImage(size: size)
        img.addRepresentation(bitmap)
        img.isTemplate = false
        return img
    }

    private static func renderBaseShape(_ shape: BeeMenuBarIconShape, size: NSSize) -> NSImage {
        if shape == .classic,
           let url = Bundle.main.url(forResource: "trayTemplate@2x", withExtension: "png")
            ?? Bundle.main.url(forResource: "trayTemplate", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            img.size = size
            img.isTemplate = false
            return img
        }
        return renderEmojiBee(size: size)
    }

    private static func renderTintedShape(
        shape: BeeMenuBarIconShape,
        color: NSColor,
        size: NSSize,
        addOutlineForLightMode: Bool
    ) -> NSImage {
        let baseImage = renderBaseShape(shape, size: size)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let bitmap = rep else { return baseImage }
        bitmap.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let rect = NSRect(origin: .zero, size: size)
        baseImage.draw(in: rect)
        color.setFill()
        rect.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()

        let tinted = NSImage(size: size)
        tinted.addRepresentation(bitmap)
        tinted.isTemplate = false

        if !addOutlineForLightMode {
            return tinted
        }

        let outlineRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let finalBitmap = outlineRep else { return tinted }
        finalBitmap.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: finalBitmap)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0.0, alpha: 0.65)
        shadow.shadowBlurRadius = 1.4
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.set()
        tinted.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()

        let finalImg = NSImage(size: size)
        finalImg.addRepresentation(finalBitmap)
        finalImg.isTemplate = false
        return finalImg
    }
}
