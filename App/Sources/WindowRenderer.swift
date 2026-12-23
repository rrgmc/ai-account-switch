import AccountSwitchCore
import AppKit
import SwiftUI

/// Writes each window with invented content to a PNG. The views draw themselves, so macOS doesn't
/// ask for the screen recording permission.
@MainActor
struct WindowRenderer {
    let folder: URL

    enum Problem: Error {
        case noImage(String)
    }

    /// The invented accounts, with their receiver of links.
    private struct Sample {
        let directory: AccountDirectory
        let apps: InventedDefaultApps
        let receiver: LinkReceiver

        @MainActor
        init(_ name: String, catalog: AppCatalog, empty: Bool = false) throws {
            let data = URL.temporaryDirectory.appending(path: "AI Account Switch Render/\(name)")
            try? FileManager.default.removeItem(at: data)
            if !empty { try DemoData.write(to: data, catalog: catalog, target: nil) }
            directory = AccountDirectory(
                catalog: catalog, runtime: empty ? NoAccounts() : InventedRuntime(catalog: catalog), folder: data)
            directory.refresh()
            apps = InventedDefaultApps()
            receiver = LinkReceiver(
                app: catalog.apps[0], catalog: catalog, system: apps, settings: directory.settings)
        }
    }

    private let catalog: AppCatalog = {
        var app = SupportedApp.claude
        app.originalPaths = [DemoData.appPath("Claude")]
        return AppCatalog(apps: [app], home: "/Invented/home")
    }()

    func renderAll() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, view) in try await panels() + choosers() + pages() {
            for dark in [false, true] { try render(view, name: name, dark: dark) }
        }
        let sample = try Sample("window", catalog: catalog)
        await sample.receiver.turnOn()
        for page in SettingsWindowController.Page.allCases {
            for dark in [false, true] {
                let settings = SettingsWindowController(
                    directory: sample.directory, receiver: sample.receiver, isDemo: true)
                let window = settings.prepareWindow(page: page)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                // The window takes its size from the page a moment later.
                try await Task.sleep(for: .milliseconds(400))
                guard let frame = window.contentView?.superview else { throw Problem.noImage(page.title) }
                try write(frame, name: "settings-window-\(page)", dark: dark)
            }
        }
    }

    private func panels() async throws -> [(String, AnyView)] {
        func panel(_ sample: Sample, _ lastResult: String?) -> AnyView {
            AnyView(PanelView(
                directory: sample.directory, receiver: sample.receiver, lastResult: lastResult, isDemo: true,
                actions: .init()))
        }
        func icon(_ needsUser: Bool) -> AnyView {
            let image = StatusItemController.icon(needsUser: needsUser) ?? NSImage()
            return AnyView(Image(nsImage: image).foregroundStyle(.primary).padding(6))
        }
        let off = try Sample("off", catalog: catalog), on = try Sample("on", catalog: catalog)
        await on.receiver.turnOn()
        let taken = try Sample("taken", catalog: catalog)
        await taken.receiver.turnOn()
        taken.apps.current = InventedDefaultApps.otherTool
        taken.receiver.check()

        let messages = MessageList()
        messages.put(LinkMessage(id: 1, title: "Sent to Work", lifetime: .brief))
        messages.put(LinkMessage(
            id: 2, title: "Sent to Work", detail: "Saved for chats and projects. You can change this in Settings.",
            lifetime: .brief))
        messages.put(LinkMessage(id: 3, title: "Opening Client…", lifetime: .untilReplaced))
        messages.put(LinkMessage(
            id: 4, title: "Client didn't get the link", detail: "Claude took too long to start.",
            lifetime: .untilClosed))
        let account = off.directory.accounts[1]
        let appIcon = AccountIcon(
            account: account, color: .green, appPath: "/System/Applications/Calculator.app", isDemo: false)
        return [
            ("account-icon", AnyView(appIcon)), ("icon", icon(false)), ("icon-attention", icon(true)),
            ("panel-off", panel(off, "chat, sent to Work")), ("panel-receiving", panel(on, "connector sign-in, sent to Work")),
            ("panel-taken", panel(taken, nil)),
            ("panel-empty", panel(try Sample("empty", catalog: catalog, empty: true), nil)),
            ("messages", AnyView(MessagesView(list: messages) { _ in })),
        ]
    }

    private func choosers() throws -> [(String, AnyView)] {
        let sample = try Sample("chooser", catalog: catalog)
        let accounts = sample.directory.accounts, ids = accounts.map(\.id)
        func question(
            _ link: String?, _ account: Int? = nil, _ reason: PreselectionReason = .usedLast,
            notice: Question.Notice? = nil, canRemember: Bool = false
        ) -> Question {
            Question(
                kind: link.map { catalog.apps[0].kind(of: RawLink($0)) }, accounts: ids,
                preselection: account.map { Preselection(account: ids[$0], reason: reason) }, notice: notice,
                canRemember: canRemember)
        }
        func chooser(_ question: Question, waiting: Int = 0, remembers: Bool = false) -> AnyView {
            let model = ChooserModel(question: question, accounts: accounts, open: Set(ids.prefix(2))) { _ in }
            model.waiting = waiting
            model.remembers = remembers
            return AnyView(ChooserView(model: model, directory: sample.directory, isDemo: true))
        }
        let chat = "claude://claude.ai/chat/1"
        return [
            ("chooser-connector", chooser(question("claude://claude.ai/mcp-auth-callback", 1, .beforeBrowser), waiting: 2)),
            ("chooser-sign-in", chooser(question("claude://claude.ai/magic-link"))),
            ("chooser-named", chooser(question("claude://claude.ai/magic-link", 2, .namedByLink))),
            ("chooser-chat", chooser(question(chat, 0, canRemember: true), waiting: 1, remembers: true)),
            ("chooser-session", chooser(question("claude://code", 1, canRemember: true))),
            ("chooser-cowork", chooser(question("claude://cowork", 1, notice: .ruleWithoutAccount, canRemember: true))),
            ("chooser-unknown-link", chooser(question("claude://x", 0, notice: .unrecognizedApp))),
            ("chooser-unknown-account", chooser(question(chat, notice: .unknownAccount))),
            ("chooser-other-app", chooser(question(chat, notice: .otherApp(named: ids[1])))),
            ("chooser-open-account", chooser(question(nil, notice: .unknownAccount))),
        ]
    }

    private func pages() async throws -> [(String, AnyView)] {
        func links(_ sample: Sample) -> AnyView {
            AnyView(LinksPage(directory: sample.directory, receiver: sample.receiver))
        }
        func page(_ sample: Sample, _ index: Int = 0, isDemo: Bool = true, newID: String? = nil) -> AnyView {
            let selection = AccountSelection()
            selection.id = sample.directory.accounts.indices.contains(index) ? sample.directory.accounts[index].id : nil
            return AnyView(AccountsPage(
                directory: sample.directory, selection: selection, isDemo: isDemo, newID: newID))
        }
        let sample = try Sample("pages", catalog: catalog)
        var views = [("settings-links-off", links(sample))]

        let rules = try Sample("rules", catalog: catalog)
        await rules.receiver.turnOn()
        rules.directory.setRule(.account(rules.directory.accounts[1].id), for: .chats, app: "claude")
        rules.directory.setRule(.ask, for: .sessions, app: "claude")
        rules.directory.setRule(.account(AccountID("old-client")!), for: .cowork, app: "claude")
        views.append(("settings-links-rules", links(rules)))

        let taken = try Sample("links-taken", catalog: catalog)
        await taken.receiver.turnOn()
        taken.apps.current = InventedDefaultApps.otherTool
        taken.receiver.check()
        views.append(("settings-links-taken", links(taken)))

        let refused = try Sample("links-refused", catalog: catalog)
        refused.apps.refuses = true
        await refused.receiver.turnOn()
        views.append(("settings-links-refused", links(refused)))

        let kept = try Sample("links-kept", catalog: catalog)
        await kept.receiver.turnOn()
        kept.apps.refuses = true
        await kept.receiver.turnOff()
        views.append(("settings-links-not-returned", links(kept)))

        let unavailable = try Sample("links-unavailable", catalog: catalog)
        unavailable.apps.isDeclared = false
        unavailable.receiver.check()
        views.append(("settings-links-unavailable", links(unavailable)))

        let empty = try Sample("links-empty", catalog: catalog, empty: true)
        views += [
            ("settings-accounts", page(sample)), ("settings-accounts-change-id", page(sample, 1, newID: "office")),
            ("settings-accounts-invalid-id", page(sample, 1, newID: "My Office")),
            ("settings-accounts-taken-id", page(sample, 1, newID: "client")),
            ("settings-accounts-empty", page(empty)),
        ]
        return views.map { ($0, AnyView($1.background(Color(nsColor: .windowBackgroundColor)))) }
    }

    private func render(_ view: AnyView, name: String, dark: Bool) throws {
        let host = NSHostingView(rootView: view.padding(16))
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        try write(host, name: name, dark: dark)
    }

    private func write(_ view: NSView, name: String, dark: Bool) throws {
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Problem.noImage(name) }
        view.cacheDisplay(in: view.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else { throw Problem.noImage(name) }
        try png.write(to: folder.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
    }

    private final class NoAccounts: AccountRuntime {
        var onChange: (() -> Void)?
        var onBrowserForward: ((Int32) -> Void)?
        var frontProcess: Int32? { nil }
        func processes() -> [ObservedProcess] { [] }
        func open(_ appPath: String, app: SupportedApp, settings: LaunchSettings) async throws(DeliveryFailure) {}
        func waitUntilReady(_ process: ProcessIdentity) async throws(DeliveryFailure) {}
        func permission(for process: ProcessIdentity, ask: Bool) async -> ControlPermission { .denied }
        func send(_ link: RawLink, to process: ProcessIdentity) throws(DeliveryFailure) {}
        func bringForward(_ process: ProcessIdentity) {}
        func quit(_ process: ProcessIdentity) {}
    }
}
