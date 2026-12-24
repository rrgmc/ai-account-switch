import AccountSwitchCore
import AppKit

extension AccountColor {
    public var nsColor: NSColor {
        switch self {
        case .blue: .systemBlue
        case .green: .systemGreen
        case .orange: .systemOrange
        case .purple: .systemPurple
        case .pink: .systemPink
        case .teal: .systemTeal
        case .indigo: .systemIndigo
        case .brown: .systemBrown
        }
    }

    /// A darker color, so that white text on it is readable.
    public var badgeColor: NSColor {
        let color = nsColor.usingColorSpace(.sRGB) ?? nsColor
        return color.blended(withFraction: 0.25, of: .black) ?? color
    }

    /// The background of a whole icon. Orange is more yellow here, because Claude's own icon is orange.
    var iconColor: NSColor {
        let color = self == .orange ? NSColor(srgbRed: 0.93, green: 0.62, blue: 0, alpha: 1) : nsColor
        let exact = color.usingColorSpace(.sRGB) ?? color
        return exact.blended(withFraction: 0.12, of: .black) ?? exact
    }
}

/// Draws the icon of the original app in an account's color, with a badge that has the account's
/// letter, and sets the result as a Finder custom icon. macOS stores it beside `Contents`, so the signature stays valid.
@MainActor
public enum IconPainter {
    /// The sizes in pixels that a Mac icon has.
    private static let sizes = [16, 32, 64, 128, 256, 512, 1024]

    /// False when macOS refuses.
    public static func set(_ icon: CopyIcon, original: String, copy: String) -> Bool {
        NSWorkspace.shared.setIcon(
            image(icon, on: NSWorkspace.shared.icon(forFile: original)), forFile: copy, options: [])
    }

    /// The icon of an account's own copy.
    public static func image(_ icon: CopyIcon, on original: NSImage) -> NSImage {
        image(size: 512, pixels: sizes, draw: drawing(icon, on: original))
    }

    /// The same icon for one size in our own windows, which takes much less time.
    public static func preview(_ icon: CopyIcon, on original: NSImage, size: CGFloat) -> NSImage {
        screenImage(size: size, draw: drawing(icon, on: original))
    }

    private static func drawing(
        _ icon: CopyIcon, on original: NSImage
    ) -> (_ bitmap: NSBitmapImageRep, _ size: CGFloat) -> Void {
        let background = Background(of: original)
        return { bitmap, size in
            original.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
            background?.replace(with: icon.color.iconColor, in: bitmap)
            drawBadge(icon, size: size)
        }
    }

    /// An app's icon in its own colors with the badge, for our own windows. The Dock doesn't show it.
    public static func badged(_ icon: CopyIcon, on original: NSImage, size: CGFloat) -> NSImage {
        screenImage(size: size) { _, size in
            original.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
            drawBadge(icon, size: size)
        }
    }

    private static func screenImage(
        size: CGFloat, draw: (_ bitmap: NSBitmapImageRep, _ size: CGFloat) -> Void
    ) -> NSImage {
        let result = image(size: size, pixels: [Int(size), Int(size * 2)], draw: draw)
        // The larger one is for Retina screens.
        for bitmap in result.representations { bitmap.size = result.size }
        return result
    }

    private static func image(
        size: CGFloat, pixels: [Int], draw: (_ bitmap: NSBitmapImageRep, _ size: CGFloat) -> Void
    ) -> NSImage {
        let result = NSImage(size: NSSize(width: size, height: size))
        for count in pixels {
            guard let bitmap = bitmap(count, draw: draw) else { continue }
            result.addRepresentation(bitmap)
        }
        return result
    }

    fileprivate static func bitmap(
        _ pixels: Int, draw: (_ bitmap: NSBitmapImageRep, _ size: CGFloat) -> Void
    ) -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        // The colors must not depend on whether the Mac is in dark mode now.
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            draw(bitmap, CGFloat(pixels))
        }
        return bitmap
    }

    private static func drawBadge(_ icon: CopyIcon, size: CGFloat) {
        let diameter = size * 0.46
        let badge = NSRect(x: size - diameter - size * 0.03, y: size * 0.03, width: diameter, height: diameter)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: badge).fill()
        icon.color.badgeColor.setFill()
        let ring = max(size * 0.02, 0.75)
        NSBezierPath(ovalIn: badge.insetBy(dx: ring, dy: ring)).fill()

        let text = NSAttributedString(string: icon.letter, attributes: [
            .font: NSFont.systemFont(ofSize: diameter * 0.62, weight: .bold), .foregroundColor: NSColor.white,
        ])
        // "ß" becomes "SS", which must fit too.
        let bounds = text.boundingRect(with: .zero, options: [.usesLineFragmentOrigin])
        let scale = min(1, diameter * 0.74 / max(bounds.width, 1))
        let transform = NSAffineTransform()
        transform.translateX(by: badge.midX, yBy: badge.midY)
        transform.scale(by: scale)
        transform.concat()
        text.draw(at: NSPoint(x: -bounds.width / 2, y: -bounds.height / 2))
        transform.invert()
        transform.concat()
    }
}

/// The main color of an icon. It can be replaced, and the symbol on it then becomes white.
///
/// The loops use plain numbers and pointers. SIMD types and a closure for each pixel took seconds for
/// one icon in a Debug build.
@MainActor
private struct Background {
    private let red, green, blue: Double

    /// Nil when the icon has no opaque pixels.
    init?(of icon: NSImage) {
        guard let bitmap = IconPainter.bitmap(64, draw: { _, size in
            icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        }), let data = bitmap.bitmapData else { return nil }
        // Similar colors count together, because a background is often a gradient.
        var groups: [Int: (count: Int, red: Int, green: Int, blue: Int)] = [:]
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let pixel = data + y * bitmap.bytesPerRow + x * 4
                guard pixel[3] == 255 else { continue }
                let red = Int(pixel[0]), green = Int(pixel[1]), blue = Int(pixel[2])
                let old = groups[red / 64 * 16 + green / 64 * 4 + blue / 64] ?? (0, 0, 0, 0)
                groups[red / 64 * 16 + green / 64 * 4 + blue / 64] =
                    (old.count + 1, old.red + red, old.green + green, old.blue + blue)
            }
        }
        guard let largest = groups.values.max(by: { $0.count < $1.count }) else { return nil }
        let total = Double(largest.count) * 255
        red = Double(largest.red) / total
        green = Double(largest.green) / total
        blue = Double(largest.blue) / total
    }

    func replace(with new: NSColor, in bitmap: NSBitmapImageRep) {
        guard let data = bitmap.bitmapData else { return }
        let newRed = Double(new.redComponent), newGreen = Double(new.greenComponent), newBlue = Double(new.blueComponent)
        // A symbol on a light background is dark, and the other way around.
        let symbolColor: Double = 0.3 * red + 0.59 * green + 0.11 * blue > 0.65 ? 0 : 1
        // From the background to the color of the symbol: 0 is the background, 1 is the symbol.
        let toRed = symbolColor - red, toGreen = symbolColor - green, toBlue = symbolColor - blue
        let length = toRed * toRed + toGreen * toGreen + toBlue * toBlue
        let brightness = max(red, green, blue, 0.01)
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh, rowLength = bitmap.bytesPerRow
        var y = 0
        while y < height {
            var pixel = data + y * rowLength
            let end = pixel + width * 4
            while pixel < end {
                defer { pixel += 4 }
                let alpha = pixel[3]
                if alpha == 0 { continue }
                // The colors in a bitmap are already multiplied by the alpha.
                let scale = Double(alpha)
                let oldRed = Double(pixel[0]) / scale, oldGreen = Double(pixel[1]) / scale, oldBlue = Double(pixel[2]) / scale
                var symbol = 0.0, light = 1.0
                if alpha == 255 {
                    let position = ((oldRed - red) * toRed + (oldGreen - green) * toGreen + (oldBlue - blue) * toBlue) / length
                    // The limits make a gradient in the background flat, and a gray symbol white.
                    symbol = min(1, max(0, (position - 0.06) / 0.6))
                } else {
                    // The edge gets the color, and the black shadow stays black.
                    light = min(1, max(oldRed, max(oldGreen, oldBlue)) / brightness)
                }
                let base = (1 - symbol) * light
                pixel[0] = UInt8((newRed * base + symbol) * scale + 0.5)
                pixel[1] = UInt8((newGreen * base + symbol) * scale + 0.5)
                pixel[2] = UInt8((newBlue * base + symbol) * scale + 0.5)
            }
            y += 1
        }
    }
}
