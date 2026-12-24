import AccountSwitchCore
import AppKit
import SwiftUI

/// The first-run setup, in a normal window. A link never brings it forward.
@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate {
    private let directory: AccountDirectory
    private let receiver: LinkReceiver
    private let general: GeneralSettings
    private let isDemo: Bool
    private var window: NSWindow?

    /// The user hasn't finished or closed the setup.
    var isUnfinished: Bool { !directory.settings.value.isSetUp }

    init(directory: AccountDirectory, receiver: LinkReceiver, general: GeneralSettings, isDemo: Bool) {
        self.directory = directory
        self.receiver = receiver
        self.general = general
        self.isDemo = isDemo
    }

    func show() {
        general.check()
        let window = window ?? makeWindow()
        self.window = window
        window.showInFront()
    }

    private func makeWindow() -> NSWindow {
        let model = SetupModel { [weak self] in self?.window?.close() }
        let view = SetupView(model: model, directory: directory, receiver: receiver, general: general, isDemo: isDemo)
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable]
        window.title = "Set up AI Account Switch"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        window.delegate = self
        window.center()
        return window
    }

    /// Closing the window skips the other steps. All of them are in the settings too.
    func windowWillClose(_ notification: Notification) {
        window = nil
        directory.finishSetup()
    }
}

struct SetupView: View {
    let model: SetupModel
    let directory: AccountDirectory
    let receiver: LinkReceiver
    let general: GeneralSettings
    let isDemo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Step \(model.step.rawValue + 1) of \(SetupModel.Step.allCases.count)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isDemo { DemoMark() }
                }
                Text(title).font(.title2.weight(.semibold))
                Explanation(explanation)
            }
            .padding([.horizontal, .top], 20)

            Form { content }
                .formStyle(.grouped)
                .frame(height: 230)

            HStack {
                if model.step.rawValue > 0 { Button("Back", action: model.back) }
                Spacer()
                Button(next, action: model.next).keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 500)
        .onChange(of: model.step) { general.check() }
    }

    /// Whether the step has something that the user hasn't done.
    private var isOpen: Bool {
        switch model.step {
        case .accounts: false
        case .startAtLogin: general.login.status == .off
        case .control: general.control.status != .granted
        case .links: !receiver.isOn
        }
    }

    private var next: String {
        if model.isLast { return isOpen ? "Skip and finish" : "Finish" }
        return isOpen ? "Skip" : "Continue"
    }

    private var title: String {
        switch model.step {
        case .accounts: "Your accounts"
        case .startAtLogin: "Start at login"
        case .control: "Allow links to reach Claude"
        case .links: "Receive Claude links"
        }
    }

    private var explanation: String {
        switch model.step {
        case .accounts:
            directory.accounts.isEmpty
                ? "No account was found. Open Claude, and its account appears here. You can also add accounts in Settings."
                : "These accounts were found on this Mac. You can rename them and add more in Settings."
        case .startAtLogin: "AI Account Switch works best when it always runs."
        case .control: "macOS protects each app from the others, so it asks you once."
        case .links: "This is optional. Links that name an account work without it."
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .accounts:
            if directory.accounts.isEmpty {
                Text("No accounts yet").foregroundStyle(.secondary)
            }
            ForEach(directory.accounts) { account in
                HStack(spacing: 10) {
                    AccountIcon(account, in: directory, isDemo: isDemo)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.name).lineLimit(1)
                        Text((account.appFolder as NSString).abbreviatingWithTildeInPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        case .startAtLogin: LoginSetting(login: general.login, isDemo: isDemo)
        case .control: ControlSetting(control: general.control)
        case .links: LinksSetting(receiver: receiver)
        }
    }
}
