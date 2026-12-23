import AppKit
import SwiftUI

/// A window that floats above other apps and doesn't activate our app.
final class FloatingPanel: NSPanel {
    /// Returns true when it used the key.
    var onKey: ((NSEvent) -> Bool)?
    var onResignKey: (() -> Void)?
    private let takesKeyboard: Bool

    init(content: some View, level: NSWindow.Level = .floating, takesKeyboard: Bool) {
        self.takesKeyboard = takesKeyboard
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: content)
        fitContent()
    }

    override var canBecomeKey: Bool { takesKeyboard }
    override var canBecomeMain: Bool { false }

    /// Keeps the top left corner in place.
    func fitContent() {
        guard let contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let size = contentView.fittingSize
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

/// The background that all our windows share.
struct WindowBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor))
            }
    }
}
