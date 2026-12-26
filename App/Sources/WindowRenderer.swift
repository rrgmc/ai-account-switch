import AccountSwitchCore
import AppKit
import CopyIcons
import SwiftUI
import UpdateCheck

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
        /// Those of Claude.
        let apps: InventedDefaultApps
        let receiver: LinkReceiver
        let links: LinksOverview
        let runtime: any AccountRuntime
        let copies = InventedCopies()
        let manager: AccountManager
        let login = InventedLoginItem()

        @MainActor
        init(_ name: String, catalog: AppCatalog, empty: Bool = false) throws {
            let data = URL.temporaryDirectory.appending(path: "AI Account Switch Render/\(name)")
            try? FileManager.default.removeItem(at: data)
            if !empty { try DemoData.write(to: data, catalog: catalog) }
            runtime = empty ? NoAccounts() : InventedRuntime(catalog: catalog)
            directory = AccountDirectory(catalog: catalog, runtime: runtime, folder: data)
            directory.refresh()
            manager = AccountManager(
                directory: directory, runtime: runtime, copies: copies,
                opener: AccountOpener(directory: directory, runtime: runtime))
            let systems = catalog.apps.map { _ in InventedDefaultApps() }, settings = directory.settings
            apps = systems[0]
            links = LinksOverview(directory: directory, receivers: zip(catalog.apps, systems).map {
                LinkReceiver(app: $0, catalog: catalog, system: $1, settings: settings)
            })
            receiver = links.receivers[0]
        }

        /// What macOS says about controlling the accounts.
        @MainActor
        var permission: ControlPermission {
            get { (runtime as? InventedRuntime)?.permission ?? .denied }
            nonmutating set { (runtime as? InventedRuntime)?.permission = newValue }
        }

        @MainActor
        func quitAll() {
            for process in directory.openAccounts.values { runtime.quit(process) }
            directory.refresh()
        }

        @MainActor
        func general(_ check: Updates.Check? = nil) -> GeneralSettings {
            GeneralSettings(
                login: StartAtLogin(item: login),
                controls: directory.catalog.apps.map { ControlAccess(app: $0, directory: directory, runtime: runtime) },
                terminals: Terminals(system: InventedTerminals(), settings: directory.settings),
                updates: Updates(currentVersion: "1.1.0", settings: directory.settings, log: { _ in }, check: check))
        }
    }

    private let catalog = AppCatalog(
        apps: AppCatalog(home: "").apps.map { app in
            var app = app
            app.originalPaths = [DemoData.appPath(app.name)]
            return app
        }, home: "/Invented/home")
    /// For somebody who uses only Claude.
    private var claudeOnly: AppCatalog { AppCatalog(apps: [catalog.apps[0]], home: catalog.home) }

    func renderAll() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, view) in try await panels() + choosers() + pages() + accountPages() + generalPages() + setupSteps() {
            for dark in [false, true] { try render(view, name: name, dark: dark) }
        }
        let sample = try Sample("window", catalog: catalog)
        await sample.receiver.turnOn()
        let general = sample.general()
        await general.checkAll()
        for page in SettingsWindowController.Page.allCases {
            for dark in [false, true] {
                let settings = SettingsWindowController(
                    directory: sample.directory, links: sample.links, manager: sample.manager,
                    general: general, isDemo: true)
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
        func panel(_ sample: Sample, _ lastResult: String?, uncorrected: Set<AccountID> = [], isSetupUnfinished: Bool = false, update: String? = nil) -> AnyView {
            AnyView(PanelView(
                directory: sample.directory, receivers: sample.links.shown, uncorrected: uncorrected,
                lastResult: lastResult, isSetupUnfinished: isSetupUnfinished, availableUpdate: update, isDemo: true, actions: .init()))
        }
        func icon(_ needsUser: Bool, hasUpdate: Bool = false) -> AnyView {
            let image = StatusItemController.icon(needsUser: needsUser, hasUpdate: hasUpdate) ?? NSImage()
            return AnyView(Image(nsImage: image).foregroundStyle(.primary).padding(6))
        }
        let off = try Sample("off", catalog: catalog), on = try Sample("on", catalog: catalog)
        await on.receiver.turnOn()
        let taken = try Sample("taken", catalog: catalog)
        await taken.receiver.turnOn()
        taken.apps.current = InventedDefaultApps.otherTool
        taken.receiver.check()

        let messages = MessageList()
        messages.put(LinkMessage(id: .link(1), title: "Sent to Work", lifetime: .brief))
        messages.put(LinkMessage(
            id: .link(2), title: "Sent to Work", detail: "Saved for chats and projects. You can change this in Settings.",
            lifetime: .brief))
        messages.put(LinkMessage(id: .link(3), title: "Opening Client…", lifetime: .untilReplaced))
        messages.put(LinkMessage(
            id: .link(4), title: "Client didn't get the link", detail: "Claude took too long to start.",
            lifetime: .untilClosed))
        let account = off.directory.accounts[1]
        let corrections = MessageList()
        for (index, (title, detail)) in [
            ("Opening Work with its own folders…", nil), ("Work is open with its own folders", nil),
            ("Work shows another account",
             "It was started without its folders. Click Work in the menu bar to open it correctly."),
            ("Work keeps opening with the wrong account",
             "AI Account Switch has stopped correcting it. Click Work in the menu bar to try again."),
            ("Work didn't open", DeliveryFailure.didNotQuit.explanation(app: "Claude")),
            ("The app of Work wasn't updated", CopyProblem.notAllowed.explanation(app: "Claude", account: "Work")),
        ].enumerated() {
            corrections.put(LinkMessage(
                id: .link(index), title: title, detail: detail,
                lifetime: detail != nil ? .untilClosed : index == 0 ? .untilReplaced : .brief))
        }
        let appIcon = HStack {
            ForEach([AccountIcon.Mark.none, .copy, .badge, .circle], id: \.self) { mark in
                AccountIcon(
                    account: account, color: .green, appPath: "/System/Applications/Calculator.app", mark: mark,
                    isDemo: false)
            }
        }
        return [
            ("account-icon", AnyView(appIcon)), ("icon", icon(false)), ("icon-attention", icon(true)),
            ("icon-update", icon(false, hasUpdate: true)), ("panel-update", panel(off, "chat, sent to Work", update: "1.2.0")),
            ("panel-setup", panel(off, nil, isSetupUnfinished: true)),
            ("panel-off", panel(off, "chat, sent to Work")), ("panel-receiving", panel(on, "connector sign-in, sent to Work")),
            ("panel-taken", panel(taken, nil)),
            ("panel-claude-only", panel(try Sample("claude", catalog: claudeOnly), nil)),
            ("panel-uncorrected", panel(off, nil, uncorrected: [account.id])),
            ("messages-corrections", AnyView(MessagesView(list: corrections) { _ in })),
            ("copy-icons", copyIcons()),
            ("panel-empty", panel(try Sample("empty", catalog: catalog, empty: true), nil)),
            ("messages", AnyView(MessagesView(list: messages) { _ in })),
        ]
    }

    private func choosers() throws -> [(String, AnyView)] {
        let sample = try Sample("chooser", catalog: catalog)
        let accounts = sample.directory.accounts
        func question(
            _ link: String?, _ account: Int? = nil, _ reason: PreselectionReason = .usedLast,
            notice: Question.Notice? = nil, canRemember: Bool = false, terminal: TerminalUse = .none
        ) -> Question {
            let app = link.flatMap { catalog.app(for: RawLink($0)) }
            let ids = app.map(sample.directory.accounts(of:)).map { $0.map(\.id) } ?? accounts.map(\.id)
            return Question(
                kind: link.flatMap { app?.kind(of: RawLink($0)) }, accounts: ids,
                preselection: account.map { Preselection(account: ids[$0], reason: reason) }, notice: notice,
                canRemember: canRemember, terminal: terminal)
        }
        func chooser(_ question: Question, waiting: Int = 0, remembers: Bool = false) -> AnyView {
            let model = ChooserModel(
                question: question, accounts: accounts, open: Set(sample.directory.openAccounts.keys), catalog: catalog,
                terminal: "Ghostty") { _ in }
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
            ("chooser-terminal", chooser(question("claude://code/new", 1, canRemember: true, terminal: .offered))),
            ("chooser-terminal-remembers", chooser(
                question("codex://new", 0, canRemember: true, terminal: .offered), remembers: true)),
            ("chooser-terminal-only", chooser(question("claude://code/new", 1, .namedByLink, terminal: .only))),
            ("chooser-cowork", chooser(question("claude://cowork", 1, notice: .ruleWithoutAccount, canRemember: true))),
            ("chooser-chatgpt-chat", chooser(question("codex://threads/1", 1, canRemember: true))),
            ("chooser-chatgpt-connector", chooser(question("codex://connector/oauth_callback", 0, .beforeBrowser))),
            ("chooser-unknown-link", chooser(question("claude://x", 0, notice: .unrecognizedApp))),
            ("chooser-unknown-account", chooser(question(chat, notice: .unknownAccount))),
            ("chooser-other-app", chooser(question(chat, notice: .otherApp(named: accounts[3].id)))),
            ("chooser-open-account", chooser(question(nil, notice: .unknownAccount))),
        ]
    }

    private func pages() async throws -> [(String, AnyView)] {
        func links(_ sample: Sample, _ app: String? = nil) -> AnyView {
            AnyView(LinksPage(directory: sample.directory, links: sample.links, picked: app))
        }
        let sample = try Sample("pages", catalog: catalog)
        var views = [
            ("settings-links-off", links(sample)), ("settings-links-chatgpt", links(sample, "chatgpt")),
            ("settings-links-claude-only", links(try Sample("pages-claude", catalog: claudeOnly))),
        ]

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

        return onBackground(views)
    }

    private func onBackground(_ views: [(String, AnyView)]) -> [(String, AnyView)] {
        views.map { ($0, AnyView($1.background(Color(nsColor: .windowBackgroundColor)))) }
    }

    /// The icon of each color at the sizes of the Dock and of Finder.
    private func copyIcons() -> AnyView {
        let original = NSWorkspace.shared.icon(forFile: "/System/Applications/Calculator.app")
        return AnyView(VStack(alignment: .leading) {
            ForEach([128, 48, 16], id: \.self) { size in
                HStack {
                    ForEach(Array(zip(AccountColor.allCases, ["W", "Q", "É", "8", "🚀", "SS", "I", "м"])), id: \.1) { color, letter in
                        Image(nsImage: IconPainter.image(CopyIcon(color: color, letter: letter), on: original))
                            .resizable()
                            .frame(width: CGFloat(size), height: CGFloat(size))
                    }
                }
            }
        })
    }

    private func accountPages() async throws -> [(String, AnyView)] {
        func page(
            _ sample: Sample, _ index: Int = 0, newID: String? = nil, removes: Bool = false, created: Bool = false,
            app: Int = 0, draft: ((AccountDraft) -> Void)? = nil, problem: AccountManager.CreateProblem? = nil
        ) -> AnyView {
            let selection = AccountSelection(), accounts = sample.directory.accounts
            selection.id = accounts.indices.contains(index) ? accounts[index].id : nil
            if created { selection.created = selection.id }
            if let draft {
                let new = AccountDraft(app: catalog.apps[app], directory: sample.directory)
                draft(new)
                selection.draft = new
            }
            return AnyView(AccountsPage(
                directory: sample.directory, manager: sample.manager, selection: selection, isDemo: true, newID: newID,
                asksToRemove: removes, createProblem: problem, showsWholePage: true))
        }
        let sample = try Sample("accounts", catalog: catalog), client = sample.directory.accounts[2].id
        let work = sample.directory.accounts[1].id
        let blocked = try Sample("accounts-default-blocked", catalog: catalog)
        blocked.directory.changeID(of: blocked.directory.accounts[0].id, to: "default")
        var views = [
            ("accounts-default", page(sample)), ("accounts-own-copy", page(sample, 1)),
            ("accounts-other-tool", page(sample, 2)), ("accounts-change-id", page(sample, 1, newID: "office")),
            ("accounts-invalid-id", page(sample, 1, newID: "My Office")),
            ("accounts-taken-id", page(sample, 1, newID: "client")),
            ("accounts-reserved-id", page(sample, 1, newID: "default")), ("accounts-default-blocked", page(blocked, 1)),
            ("accounts-empty", page(try Sample("accounts-empty", catalog: catalog, empty: true))),
            ("accounts-remove-open", page(sample, 1, removes: true)),
            ("accounts-remove-other-tool", page(sample, 2, removes: true)),
            ("accounts-new-empty", page(sample, draft: { _ in })),
            ("accounts-new", page(sample, draft: { $0[.name] = "Studio" })),
            ("accounts-new-chatgpt", page(sample, app: 1, draft: { $0[.name] = "Client" })),
            ("accounts-chatgpt-copy", page(sample, 4)),
            ("accounts-claude-only", page(try Sample("accounts-claude", catalog: claudeOnly), 1)),
            ("accounts-new-problems", page(sample, draft: {
                $0[.name] = "Studio"
                $0[.id] = "work"
                $0[.appFolder] = "/Invented/home/library/Application Support/claude-WORK"
                $0[.codeFolder] = "somewhere"
            })),
            ("accounts-new-disk", page(sample, draft: { $0[.name] = "Studio" }, problem: .copy(.diskCannotClone))),
            ("accounts-new-existing-folder", page(sample, draft: {
                $0[.name] = "Studio"
                $0[.appFolder] = "/System/Library/Fonts"
            })),
        ]

        let later = try Sample("accounts-later", catalog: catalog)
        later.copies.isOriginalNewer = true
        views.append(("accounts-newer-version", page(later, 1)))

        let refused = try Sample("accounts-refused", catalog: catalog)
        refused.quitAll()
        refused.copies.prepareProblem = .notAllowed
        refused.copies.isOriginalNewer = true
        await refused.manager.tryAgain(work)
        views += [("accounts-not-allowed", page(refused, 1)), ("accounts-remove", page(refused, 1, removes: true))]

        let missing = try Sample("accounts-missing", catalog: catalog)
        missing.quitAll()
        missing.copies.paths = []
        views.append(("accounts-missing-copy", page(missing, 1)))

        // These two don't finish while the pictures are taken.
        let busy = try Sample("accounts-busy", catalog: catalog)
        busy.copies.copyTime = .seconds(600)
        Task { await busy.manager.giveCopy(to: client) }
        try await Task.sleep(for: .milliseconds(200))
        views.append(("accounts-copying", page(busy, 2)))

        let creating = try Sample("accounts-creating", catalog: catalog)
        creating.copies.copyTime = .seconds(600)
        let draft = AccountDraft(app: catalog.apps[0], directory: creating.directory)
        draft[.name] = "Another"
        Task { await creating.manager.create(draft) }
        try await Task.sleep(for: .milliseconds(200))
        views.append(("accounts-creating", page(creating, draft: { $0[.name] = "Studio" })))

        let created = try Sample("accounts-created", catalog: catalog)
        created.quitAll()
        let long = AccountDraft(app: catalog.apps[0], directory: created.directory)
        long[.name] = "A very long name for one account 💼"
        _ = await created.manager.create(long)
        views.append(("accounts-created", page(created, created.directory.accounts.count - 1, created: true)))
        return onBackground(views)
    }

    private func generalPages() async throws -> [(String, AnyView)] {
        func page(_ settings: GeneralSettings) -> AnyView { AnyView(GeneralPage(settings: settings, isDemo: true)) }
        let sample = try Sample("general", catalog: catalog)
        let off = sample.general()
        await off.checkAll()
        sample.login.status = .on
        let on = sample.general { state, _ in .init(outcome: .upToDate, state: state) }
        await on.checkAll()
        await on.updates.check()
        let newer = try Sample("general-newer", catalog: catalog)
        newer.login.status = .on
        let manifest = """
            {"schema": 1, "version": "1.2.0", "url": "https://example.com/1.2.0",
             "notes": "### Added\\n\\n- **Invented accounts** can be sorted.\\n\\n### Fixed\\n\\n- The `demo` keeps its window."}
            """
        let found = newer.general { state, _ in .init(outcome: .upToDate, state: state, manifest: manifest) }
        await found.checkAll()
        await found.updates.check()
        let offline = sample.general { state, _ in .init(outcome: .failed(.noAnswer), state: state) }
        await offline.checkAll()
        await offline.updates.check()

        let empty = try Sample("general-empty", catalog: catalog, empty: true)
        empty.login.status = .needsApproval
        let approval = empty.general()

        let denied = try Sample("general-denied", catalog: catalog)
        denied.permission = .denied
        let refused = denied.general()
        await refused.checkAll()
        denied.permission = .notAsked
        let notAsked = denied.general()
        await notAsked.checkAll()
        return onBackground([
            ("general-off", page(off)), ("general-newest", page(on)), ("general-newer-version", page(found)),
            ("general-check-failed", page(offline)), ("general-needs-approval", page(approval)),
            ("general-control-denied", page(refused)), ("general-control-not-asked", page(notAsked)),
        ])
    }

    private func setupSteps() async throws -> [(String, AnyView)] {
        let sample = try Sample("setup", catalog: catalog), empty = try Sample("setup-empty", catalog: catalog, empty: true)
        func step(_ step: SetupModel.Step, _ sample: Sample, _ permission: ControlPermission = .notAsked) async -> AnyView {
            let general = sample.general()
            sample.permission = permission
            await general.checkAll()
            return AnyView(SetupView(
                model: SetupModel(step: step) {}, directory: sample.directory, links: sample.links,
                general: general, isDemo: true))
        }
        var views: [(String, AnyView)] = []
        for each in SetupModel.Step.allCases { views.append(("setup-\(each)", await step(each, sample))) }
        let done = try Sample("setup-done", catalog: catalog)
        done.login.status = .on
        await done.receiver.turnOn()
        views += [
            ("setup-accounts-empty", await step(.accounts, empty)),
            ("setup-startAtLogin-done", await step(.startAtLogin, done)),
            ("setup-control-done", await step(.control, done, .granted)),
            ("setup-control-denied", await step(.control, done, .denied)),
            ("setup-control-no-account", await step(.control, empty)), ("setup-links-done", await step(.links, done)),
        ]
        return onBackground(views)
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
        func stop(_ process: ProcessIdentity) async -> Bool { true }
    }
}
