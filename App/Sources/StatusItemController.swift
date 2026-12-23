import AccountSwitchCore
import AppKit

/// The menu bar icon, and the panel under it.
@MainActor
final class StatusItemController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let directory: AccountDirectory
    private let coordinator: LinkCoordinator
    private let isDemo: Bool
    private var panel: FloatingPanel?
    private var clickMonitor: Any?

    static var icon: NSImage? {
        let image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "AI Account Switch")
        image?.isTemplate = true
        return image
    }

    init(directory: AccountDirectory, coordinator: LinkCoordinator, isDemo: Bool) {
        self.directory = directory
        self.coordinator = coordinator
        self.isDemo = isDemo
        super.init()
        item.button?.image = Self.icon
        item.button?.target = self
        item.button?.action = #selector(toggle)
    }

    @objc private func toggle() {
        if panel == nil { open() } else { close() }
    }

    private func open() {
        directory.refresh()
        let view = PanelView(
            directory: directory, lastResult: coordinator.lastResult, isDemo: isDemo,
            actions: PanelView.Actions(
                show: { [weak self] id in
                    self?.close()
                    self?.coordinator.show(id)
                },
                copyLink: { [weak self] account in
                    self?.close()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(account.link, forType: .string)
                },
                quit: { [weak self] id in
                    self?.close()
                    self?.coordinator.quit(id)
                },
                quitApp: { NSApp.terminate(nil) }))
        let panel = FloatingPanel(content: view, level: .popUpMenu, takesKeyboard: true)
        panel.onKey = { [weak self] event in
            guard event.keyCode == 53 else { return false }
            self?.close()
            return true
        }
        panel.onResignKey = { [weak self] in self?.close() }
        if let button = item.button?.window?.frame, let screen = item.button?.window?.screen?.visibleFrame {
            let x = min(max(button.midX - panel.frame.width / 2, screen.minX + 8), screen.maxX - panel.frame.width - 8)
            panel.setFrameTopLeftPoint(NSPoint(x: x, y: button.minY - 4))
        }
        self.panel = panel
        panel.orderFrontRegardless()
        panel.makeKey()
        // Clicks in other apps don't always take the keyboard from a window of an app that isn't active.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.close()
        }
    }

    private func close() {
        guard let panel else { return }
        self.panel = nil
        panel.onResignKey = nil
        panel.orderOut(nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }
}
