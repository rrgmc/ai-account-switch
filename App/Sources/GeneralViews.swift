import AccountSwitchCore
import ServiceManagement
import SwiftUI

extension Bundle {
    fileprivate var version: String { object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
}

/// The settings that don't belong to one account or to the links.
struct GeneralPage: View {
    let settings: GeneralSettings
    let isDemo: Bool
    var showSetup: () -> Void = {}

    var body: some View {
        Form {
            Section { LoginSetting(login: settings.login, isDemo: isDemo) }
            Section { ControlSetting(control: settings.control) }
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
            case .notAsked: Button("Allow…") { Task { await control.ask() } }.disabled(control.isAsking)
            case .noOpenAccount: Button("Check") { Task { await control.check() } }
            }
        } label: {
            Text("Control Claude")
            Text(explanation).fixedSize(horizontal: false, vertical: true)
        }
        if control.status == .denied {
            WarningLabel(
                "Links can't reach your accounts. Open System Settings, Privacy & Security, Automation, and turn on "
                    + "Claude under AI Account Switch.")
        }
    }

    private var explanation: String {
        switch control.status {
        case .granted: "AI Account Switch can give your accounts their links."
        case .denied: "AI Account Switch needs this to give your accounts their links."
        case .notAsked:
            "AI Account Switch needs this to give your accounts their links. It uses it for nothing else. "
                + "When you click Allow, macOS asks you."
        case .noOpenAccount: "Open an account first. macOS answers only while Claude is running."
        }
    }
}

private struct UpdateSetting: View {
    @Bindable var updates: Updates

    var body: some View {
        LabeledContent("Version", value: Bundle.main.version)
        switch updates.source {
        case .feed:
            Toggle("Check for updates automatically", isOn: $updates.checksAutomatically)
            HStack {
                Spacer()
                Button("Check now", action: updates.check)
            }
        case .notConfigured, .testBuild:
            Explanation("This build has no updates. To get a newer version, install it yourself.")
        }
    }
}
