import AccountSwitchCore
import AppKit
import SwiftUI

/// The settings window. Only the panel opens it, never a link.
@MainActor
final class SettingsWindowController {
    /// The pages, in the order of their tabs. A page for the general settings can follow.
    enum Page: Int, CaseIterable {
        case links, accounts

        var title: String {
            switch self {
            case .links: "Links"
            case .accounts: "Accounts"
            }
        }

        var symbol: String {
            switch self {
            case .links: "link"
            case .accounts: "person.2"
            }
        }
    }

    private let receiver: LinkReceiver
    private let selection = AccountSelection()
    private let tabs = NSTabViewController()
    private lazy var window: NSWindow = {
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        window.center()
        return window
    }()

    init(
        directory: AccountDirectory, receiver: LinkReceiver, isDemo: Bool, accountsChanged: @escaping () -> Void = {}
    ) {
        self.receiver = receiver
        tabs.tabStyle = .toolbar
        for page in Page.allCases {
            let view = switch page {
            case .links: AnyView(LinksPage(directory: directory, receiver: receiver))
            case .accounts:
                AnyView(AccountsPage(
                    directory: directory, selection: selection, isDemo: isDemo, accountsChanged: accountsChanged))
            }
            let controller = NSHostingController(rootView: view)
            controller.sizingOptions = .preferredContentSize
            controller.title = page.title
            let item = NSTabViewItem(viewController: controller)
            item.label = page.title
            item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
    }

    func show(account: AccountID?) {
        if let account { selection.id = account }
        show(page: account == nil ? nil : .accounts)
    }

    /// Without a page, the last one stays selected.
    func show(page: Page?) {
        receiver.check()
        if let page { tabs.selectedTabViewItemIndex = page.rawValue }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// For the pictures of the windows.
    func prepareWindow(page: Page) -> NSWindow {
        tabs.selectedTabViewItemIndex = page.rawValue
        return window
    }
}

/// The account that the Accounts page shows.
@MainActor @Observable
final class AccountSelection {
    var id: AccountID?
}

extension NSMenu {
    /// Our app shows no menu bar, but the keys for copying and closing come from the menu.
    static var forWindows: NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")

        let main = NSMenu()
        // macOS uses the first menu as the app's own.
        for menu in [NSMenu(), edit, window] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}
