import AccountSwitchCore
import AppKit

/// The menu bar icon, and the panel under it.
@MainActor
final class StatusItemController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let directory: AccountDirectory
    private let coordinator: LinkCoordinator
    private let receiver: LinkReceiver
    private let corrector: StartCorrector
    private let settings: SettingsWindowController
    private let setup: SetupWindowController
    private let updates: Updates
    private let isDemo: Bool
    private var panel: FloatingPanel?
    private var clickMonitor: Any?

    /// The symbols of the app icon, or a system symbol when there is something to do.
    static func icon(needsUser: Bool, hasUpdate: Bool = false) -> NSImage? {
        func symbol(_ name: String) -> NSImage? { NSImage(systemSymbolName: name, accessibilityDescription: nil) }
        let (image, description) = needsUser ? (symbol("exclamationmark.triangle"), "AI Account Switch needs attention")
            : hasUpdate ? (symbol("arrow.down.circle"), "AI Account Switch has an update")
            : (NSImage(named: "MenuBarIcon"), "AI Account Switch")
        image?.accessibilityDescription = description
        image?.isTemplate = true
        return image
    }

    init(
        directory: AccountDirectory, coordinator: LinkCoordinator, receiver: LinkReceiver,
        corrector: StartCorrector, settings: SettingsWindowController, setup: SetupWindowController,
        updates: Updates, isDemo: Bool
    ) {
        self.directory = directory
        self.coordinator = coordinator
        self.receiver = receiver
        self.corrector = corrector
        self.settings = settings
        self.setup = setup
        self.updates = updates
        self.isDemo = isDemo
        super.init()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        updateIcon()
    }

    /// Runs again after each change of the values that it reads.
    private func updateIcon() {
        withObservationTracking {
            item.button?.image = Self.icon(
                needsUser: receiver.needsUser || directory.problem != nil || !corrector.uncorrected.isEmpty,
                hasUpdate: updates.announced != nil)
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateIcon() }
        }
    }

    @objc private func toggle() {
        if panel == nil { open() } else { close() }
    }

    private func open() {
        directory.refresh()
        receiver.check()
        let view = PanelView(
            directory: directory, receiver: receiver, uncorrected: corrector.uncorrected, lastResult: coordinator.lastResult,
            isSetupUnfinished: setup.isUnfinished, availableUpdate: updates.announced?.version, isDemo: isDemo, actions: PanelView.Actions(
                show: { [weak self] id in
                    self?.close()
                    self?.coordinator.show(id)
                },
                copyLink: { [weak self] account in
                    self?.close()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(account.link, forType: .string)
                },
                settings: { [weak self] account in
                    self?.close()
                    self?.settings.show(account: account)
                },
                setup: { [weak self] in
                    self?.close()
                    self?.setup.show()
                },
                update: { [weak self] in
                    self?.close()
                    self?.settings.show(page: .general)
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
