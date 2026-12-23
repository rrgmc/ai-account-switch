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
}

/// Draws an account's color and letter on the icon of the original app, and sets the result as a
/// Finder custom icon. macOS stores it beside `Contents`, so the signature stays valid.
@MainActor
public enum IconPainter {
    /// The sizes in pixels that a Mac icon has.
    private static let sizes = [16, 32, 64, 128, 256, 512, 1024]

    /// False when macOS refuses.
    public static func set(_ icon: CopyIcon, original: String, copy: String) -> Bool {
        NSWorkspace.shared.setIcon(
            image(icon, on: NSWorkspace.shared.icon(forFile: original)), forFile: copy, options: [])
    }

    public static func image(_ icon: CopyIcon, on original: NSImage) -> NSImage {
        let result = NSImage(size: NSSize(width: 512, height: 512))
        for size in sizes {
            guard let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: bitmap)
            else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            // The colors must not depend on whether the Mac is in dark mode now.
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                draw(icon, on: original, size: CGFloat(size))
            }
            NSGraphicsContext.restoreGraphicsState()
            result.addRepresentation(bitmap)
        }
        return result
    }

    private static func draw(_ icon: CopyIcon, on original: NSImage, size: CGFloat) {
        original.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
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
