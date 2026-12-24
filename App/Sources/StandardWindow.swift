import AppKit

/// The settings and the setup. A link makes our app active, and must not bring these windows forward.
///
/// AppKit raises the window that had the keyboard when our app was last active, and also a window that gets
/// the keyboard because the chooser closed. The window would then flash in front of the app that the user
/// came from. So these windows give up the keyboard when our app stops being active, and get it back
/// when the user clicks or opens them.
final class StandardWindow: NSWindow {
    private var canTakeKeyboard = true

    override var canBecomeKey: Bool { canTakeKeyboard && super.canBecomeKey }
    override var canBecomeMain: Bool { canTakeKeyboard && super.canBecomeMain }

    private static var all: [StandardWindow] { NSApp.windows.compactMap { $0 as? StandardWindow } }

    /// Takes the keyboard from these windows. AppKit raises it in their place, and nobody can see it.
    private static let placeholder: NSWindow = {
        let window = Placeholder(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary]
        return window
    }()

    private final class Placeholder: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    /// Call this from `applicationWillResignActive`.
    static func giveUpKeyboard() {
        let windows = all.filter(\.isVisible)
        guard !windows.isEmpty else { return }
        for window in windows { window.canTakeKeyboard = false }
        placeholder.orderFront(nil)
        placeholder.makeMain()
        // The chooser keeps the keyboard, because it can wait for an answer while another app is active.
        if !(NSApp.keyWindow is FloatingPanel) { placeholder.makeKey() }
    }

    /// Call this from `applicationDidBecomeActive`. A window that is in front now was put there by the user,
    /// for example with Mission Control.
    static func returnKeyboard() {
        guard let first = all.first(where: { $0.isVisible && $0.isInFront }) else { return }
        first.makeKeyAndOrderFront(nil)
    }

    static func bringAllForward() {
        for window in NSApp.orderedWindows.reversed() where window is StandardWindow && window.isVisible {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private var isInFront: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let front = (list as? [[String: Any]])?.first {
            $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowNumber as String] as? Int != Self.placeholder.windowNumber
        }
        return front?[kCGWindowNumber as String] as? Int == windowNumber
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        canTakeKeyboard = true
        super.makeKeyAndOrderFront(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { canTakeKeyboard = true }
        super.sendEvent(event)
    }
}
