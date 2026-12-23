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

    func renderAll() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for dark in [false, true] {
            for (name, view) in try samples() { try render(view, name: name, dark: dark) }
        }
    }

    private func samples() throws -> [(String, AnyView)] {
        var app = SupportedApp.claude
        app.originalPaths = [DemoData.appPath("Claude")]
        let catalog = AppCatalog(apps: [app], home: "/Invented/home")
        func directory(_ name: String, empty: Bool) throws -> AccountDirectory {
            let data = URL.temporaryDirectory.appending(path: "AI Account Switch Render/\(name)")
            if !empty { try DemoData.write(to: data, catalog: catalog, target: nil) }
            let directory = AccountDirectory(
                catalog: catalog, runtime: empty ? NoAccounts() : InventedRuntime(catalog: catalog), folder: data)
            directory.refresh()
            return directory
        }
        let accounts = DemoData.accounts(catalog)
        let ids = accounts.map(\.id)
        func chooser(_ question: Question, waiting: Int = 0) -> AnyView {
            let model = ChooserModel(question: question, accounts: accounts, open: Set(ids.prefix(2))) { _ in }
            model.waiting = waiting
            return AnyView(ChooserView(model: model, isDemo: true))
        }
        func kind(_ link: String) -> LinkKind { app.kind(of: RawLink(link)) }

        let messages = MessageList()
        messages.put(LinkMessage(id: 1, title: "Sent to Work", lifetime: .brief))
        messages.put(LinkMessage(id: 2, title: "Opening Client…", lifetime: .untilReplaced))
        messages.put(LinkMessage(
            id: 3, title: "Client didn't get the link", detail: "Claude took too long to start.",
            lifetime: .untilClosed))

        return [
            ("icon", AnyView(Image(nsImage: StatusItemController.icon ?? NSImage()).foregroundStyle(.primary).padding(6))),
            ("panel", AnyView(PanelView(
                directory: try directory("panel", empty: false), lastResult: "chat, sent to Work", isDemo: true,
                actions: .init()))),
            ("panel-empty", AnyView(PanelView(
                directory: try directory("empty", empty: true), lastResult: nil, isDemo: true, actions: .init()))),
            ("chooser-sign-in", chooser(
                Question(
                    kind: kind("claude://claude.ai/mcp-auth-callback"), accounts: ids,
                    preselection: Preselection(account: ids[1], reason: .namedByLink)),
                waiting: 2)),
            ("chooser-unknown-account", chooser(
                Question(kind: kind("claude://claude.ai/chat/1"), accounts: ids, notice: .unknownAccount))),
            ("chooser-open-account", chooser(Question(kind: nil, accounts: ids, notice: .unknownAccount))),
            ("messages", AnyView(MessagesView(list: messages) { _ in })),
        ]
    }

    private func render(_ view: AnyView, name: String, dark: Bool) throws {
        let host = NSHostingView(rootView: view.padding(16))
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Problem.noImage(name) }
        host.cacheDisplay(in: host.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else { throw Problem.noImage(name) }
        try png.write(to: folder.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
    }

    private final class NoAccounts: AccountRuntime {
        var onChange: (() -> Void)?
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
