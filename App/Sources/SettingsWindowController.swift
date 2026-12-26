import AccountSwitchCore
import AppKit
import SwiftUI

/// The settings that don't belong to one account or to the links.
@MainActor
struct GeneralSettings {
    let login: StartAtLogin
    /// One for each app.
    let controls: [ControlAccess]
    let terminals: Terminals
    let updates: Updates

    /// Those of the apps that have accounts, or the first one when there is none.
    var usedControls: [ControlAccess] {
        let used = controls.filter(\.hasAccounts)
        return used.isEmpty ? Array(controls.prefix(1)) : used
    }

    func check() {
        login.check()
        terminals.check()
        Task { await checkAll() }
    }

    func checkAll() async { for control in controls { await control.check() } }
}

/// The settings window. Only the panel opens it, never a link.
@MainActor
final class SettingsWindowController {
    /// The pages, in the order of their tabs.
    enum Page: Int, CaseIterable {
        case accounts, links, general

        init(_ page: LaunchOptions.SettingsPage) {
            self = switch page {
            case .accounts: .accounts
            case .links: .links
            case .general: .general
            }
        }

        var title: String {
            switch self {
            case .links: "Links"
            case .accounts: "Accounts"
            case .general: "General"
            }
        }

        var symbol: String {
            switch self {
            case .links: "link"
            case .accounts: "person.2"
            case .general: "gearshape"
            }
        }
    }

    private let links: LinksOverview
    private let general: GeneralSettings
    private let selection = AccountSelection()
    private let tabs = NSTabViewController()
    private lazy var window: NSWindow = {
        let window = StandardWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        window.center()
        return window
    }()

    init(
        directory: AccountDirectory, links: LinksOverview, manager: AccountManager, general: GeneralSettings,
        isDemo: Bool, actions: AccountsPage.Actions = .init(), showSetup: @escaping () -> Void = {}
    ) {
        self.links = links
        self.general = general
        tabs.tabStyle = .toolbar
        for page in Page.allCases {
            let view = switch page {
            case .links: AnyView(LinksPage(directory: directory, links: links))
            case .accounts:
                AnyView(AccountsPage(
                    directory: directory, manager: manager, selection: selection, isDemo: isDemo, actions: actions))
            case .general: AnyView(GeneralPage(settings: general, isDemo: isDemo, showSetup: showSetup))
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
        if let account { selection.select(account) }
        show(page: account == nil ? nil : .accounts)
    }

    /// Without a page, the last one stays selected.
    func show(page: Page?) {
        links.check()
        general.check()
        if let page { tabs.selectedTabViewItemIndex = page.rawValue }
        window.showInFront()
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
    /// The values of a new account, while the page asks for them.
    var draft: AccountDraft?
    /// The account that was just created, until the user goes elsewhere.
    var created: AccountID?

    func select(_ account: AccountID?) {
        id = account
        draft = nil
        created = nil
    }
}

extension NSWindow {
    /// macOS can refuse to activate our app, for example when it starts in the background. The window
    /// would then open behind the active app, and without a Dock icon the user couldn't find it. So it
    /// floats until our app is active.
    func showInFront() {
        if !NSApp.isActive { level = .floating }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    /// Ends the floating of all windows that `showInFront` showed.
    static func stopFloating() {
        for window in NSApp.windows where window.styleMask.contains(.titled) && window.level == .floating {
            window.level = .normal
        }
    }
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
