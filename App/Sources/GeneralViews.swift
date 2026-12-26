import AccountSwitchCore
import ServiceManagement
import SwiftUI
import UpdateCheck

extension Bundle {
    var version: String { object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
}

/// The settings that don't belong to one account or to the links.
struct GeneralPage: View {
    let settings: GeneralSettings
    let isDemo: Bool
    var showSetup: () -> Void = {}

    var body: some View {
        Form {
            Section { LoginSetting(login: settings.login, isDemo: isDemo) }
            Section {
                ForEach(settings.usedControls, id: \.app.id) { ControlSetting(control: $0) }
            }
            Section { TerminalSetting(terminals: settings.terminals) }
            Section { UpdateSetting(updates: settings.updates) }
            Section {
                LabeledContent("First-run setup") { Button("Show again", action: showSetup) }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 540)
    }
}

struct LoginSetting: View {
    let login: StartAtLogin
    let isDemo: Bool

    var body: some View {
        Toggle(isOn: Binding(get: { login.status != .off }, set: login.set)) {
            Text("Start at login")
            Text("The Dock can open an account's app with the wrong account. AI Account Switch corrects this while it runs.")
                .fixedSize(horizontal: false, vertical: true)
        }
        switch login.status {
        case .on: EmptyView()
        case .off:
            WarningLabel("While AI Account Switch isn't running, Dock icons may open the wrong account.")
        case .needsApproval:
            HStack(alignment: .firstTextBaseline) {
                WarningLabel("macOS doesn't start it yet. Turn on AI Account Switch in System Settings, General, Login Items.")
                Spacer()
                Button("Open settings") { SMAppService.openSystemSettingsLoginItems() }.disabled(isDemo)
            }
        }
        if login.hasFailed { WarningLabel("macOS didn't accept the change. Try again.") }
    }
}

struct ControlSetting: View {
    let control: ControlAccess

    var body: some View {
        LabeledContent {
            switch control.status {
            case .granted: Label("Allowed", systemImage: "checkmark.circle")
            case .denied: Label("Not allowed", systemImage: "xmark.circle")
            case .notAsked: Button("Allow…", action: ask).disabled(control.isAsking)
            case .noOpenAccount: Button("Check") { Task { await control.check() } }
            }
        } label: {
            Text("Control \(control.app.name)")
            Text(explanation).fixedSize(horizontal: false, vertical: true)
        }
        if control.status == .denied {
            WarningLabel(
                "Links can't reach your accounts. Open System Settings, Privacy & Security, Automation, and turn on "
                    + "\(control.app.name) under AI Account Switch.")
        }
    }

    /// The question of macOS takes the focus. Afterwards macOS gives it to the last app with a Dock icon,
    /// so our window would end up behind the others.
    private func ask() {
        let window = NSApp.keyWindow
        Task {
            await control.ask()
            if let window, window.isVisible { window.showInFront() }
        }
    }

    private var explanation: String {
        switch control.status {
        case .granted: "AI Account Switch can give your accounts their links."
        case .denied: "AI Account Switch needs this to give your accounts their links."
        case .notAsked:
            "AI Account Switch needs this to give your accounts their links. It uses it for nothing else. "
                + "When you click Allow, macOS asks you."
        case .noOpenAccount: "Open an account first. macOS answers only while \(control.app.name) is running."
        }
    }
}

/// The terminal for links with a folder.
struct TerminalSetting: View {
    let terminals: Terminals

    var body: some View {
        Picker(selection: Binding(
            get: { terminals.chosen?.id },
            set: { id in terminals.choose(terminals.installed.first { $0.id == id }) })
        ) {
            Text("None").tag(String?.none)
            ForEach(terminals.installed) { Text($0.name).tag(String?.some($0.id)) }
        } label: {
            Text("Terminal for links with a folder")
            Text(
                "When you choose the account for such a link, you can also open its folder in this terminal, with "
                    + "claude or codex. Hold Option (⌥) while you open the link, and you can always choose.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct UpdateSetting: View {
    @Bindable var updates: Updates
    @Environment(\.openURL) private var openURL

    var body: some View {
        LabeledContent("Version", value: updates.currentVersion)
        if updates.canCheck {
            Toggle("Check for updates", isOn: $updates.checksAutomatically)
            if let newest = updates.newest {
                LabeledContent {
                    if updates.announced != nil { Button("Skip this version", action: updates.skip) }
                    Button("Download…") { openURL(newest.downloadURL) }
                } label: {
                    Text("Version \(newest.version) is available")
                    Text("Open the disk image, quit AI Account Switch, and drag the new version to Applications.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                let notes = plainNotes(newest.notes).replacing(/\n{2,}/, with: "\n")
                if !notes.isEmpty {
                    ScrollView {
                        Text(notes)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 90)
                }
            }
            HStack {
                switch updates.answer {
                case .none: EmptyView()
                case .checking: Explanation("Checking…")
                case .upToDate: Explanation("You have the newest version.")
                case .failed: WarningLabel("The check didn't work. Try again later.")
                }
                Spacer()
                Button("Check now") { Task { await updates.check() } }.disabled(updates.answer == .checking)
            }
        } else {
            Explanation("This build doesn't look for updates. To get a newer version, install it yourself.")
        }
    }
}
