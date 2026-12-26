import AccountSwitchCore
import AppKit

/// Shows the chooser and the messages.
@MainActor
final class WindowPresenter: LinkPresenter {
    private let directory: AccountDirectory
    private let isDemo: Bool
    /// In the demo, a test can choose the account without a person at the keyboard.
    private let automaticChoice: AccountID?
    private let messages = MessageList()
    private var chooserPanel: FloatingPanel?
    private var messagePanel: FloatingPanel?

    static let messageTime: Duration = .seconds(4)

    init(directory: AccountDirectory, isDemo: Bool, automaticChoice: AccountID?) {
        self.directory = directory
        self.isDemo = isDemo
        self.automaticChoice = isDemo ? automaticChoice : nil
    }

    func show(chooser: ChooserModel?) {
        chooserPanel?.onKey = nil
        chooserPanel?.orderOut(nil)
        chooserPanel = nil
        guard let chooser else { return }

        let panel = FloatingPanel(
            content: ChooserView(model: chooser, directory: directory, isDemo: isDemo), takesKeyboard: true)
        panel.isMovableByWindowBackground = true
        panel.onKey = { event in Self.handle(event, chooser) }
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        panel.setFrameOrigin(NSPoint(
            x: screen.midX - panel.frame.width / 2, y: screen.midY - panel.frame.height / 2 + screen.height / 8))
        chooserPanel = panel
        panel.orderFrontRegardless()
        panel.makeKey()
        chooser.shown()
        if let automaticChoice, let index = chooser.rows.firstIndex(where: { $0.id == automaticChoice }) {
            Task { await Self.type(number: index + 1, in: panel) }
        }
    }

    /// Types an early Return, which the chooser must ignore, and then the number of an account.
    private static func type(number: Int, in panel: FloatingPanel) async {
        func press(_ characters: String, _ keyCode: UInt16) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                keyCode: keyCode)
            else { return }
            panel.sendEvent(event)
        }
        press("\r", 36)
        try? await Task.sleep(for: ChooserModel.quietTime + .milliseconds(400))
        Log.write("The chooser \(panel.isKeyWindow ? "has" : "doesn't have") the keyboard")
        press("\(number)", .max)
    }

    private static func handle(_ event: NSEvent, _ chooser: ChooserModel) -> Bool {
        // This also stops keys that the window's controls would use, such as Space.
        guard chooser.acceptsKeys() else { return true }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let key: ChooserModel.Key
        switch event.keyCode {
        case 126: key = .up
        case 125: key = .down
        case 36, 76: key = .accept
        case 53: key = .cancel
        default:
            let characters = event.charactersIgnoringModifiers
            if characters?.lowercased() == "t", chooser.terminalName != nil {
                key = .terminal
            } else {
                guard let number = characters.flatMap(Int.init) else { return false }
                key = .number(number)
            }
        }
        // A key that is held down since before the window appeared must not answer.
        if event.isARepeat, key != .up, key != .down { return true }
        chooser.press(key)
        return true
    }

    func show(message: LinkMessage) {
        messages.put(message)
        updateMessages()
        guard message.lifetime == .brief else { return }
        Task {
            try? await Task.sleep(for: Self.messageTime)
            if messages.items.contains(message) { removeMessage(message.id) }
        }
    }

    func removeMessage(_ id: LinkMessage.ID) {
        messages.remove(id)
        updateMessages()
    }

    private func updateMessages() {
        guard !messages.items.isEmpty else {
            messagePanel?.orderOut(nil)
            messagePanel = nil
            return
        }
        let panel = messagePanel ?? FloatingPanel(
            content: MessagesView(list: messages) { [weak self] in self?.removeMessage($0) }, takesKeyboard: false)
        messagePanel = panel
        panel.fitContent()
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - panel.frame.width - 12, y: screen.maxY - 12))
        panel.orderFrontRegardless()
    }
}
