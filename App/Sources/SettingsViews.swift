import AccountSwitchCore
import AppKit
import SwiftUI

extension LinkReceiver {
    private var links: String { "\(app.name) links" }

    /// Who receives the links, in one or two sentences.
    var summary: String {
        switch status {
        case .unavailable: "This build can't receive \(links)."
        case .off:
            currentApp.map { "\($0.name) receives the \(links)." } ?? "No app receives the \(links)."
        case .receiving: "AI Account Switch receives the \(links)."
        case .regaining: "\(app.name) took its links when it started. AI Account Switch takes them back in a moment."
        case .taken(let other):
            other.map { "\($0.name) took the \(links)." } ?? "No app receives the \(links)."
        case .refused: "macOS didn't let AI Account Switch receive the \(links)."
        case .notSaved: "AI Account Switch can't receive the \(links), because its settings can't be saved."
        case .notReturned: "AI Account Switch still receives the \(links), although this is turned off."
        }
    }

    /// What the user can do about it.
    fileprivate var advice: String? {
        switch status {
        case .taken(let other):
            other.map {
                "You can take the links back. If \($0.name) takes them again, turn off its own link setting first."
            }
        case .refused: "Try again, and allow the change if macOS asks."
        case .notSaved: "Check that your disk isn't full, and try again."
        case .notReturned: "Try again, or open \(app.name), which takes its links when it starts."
        case .unavailable, .off, .receiving, .regaining: nil
        }
    }
}

/// The receivers of the links of all apps.
@MainActor
struct LinksOverview {
    let directory: AccountDirectory
    let receivers: [LinkReceiver]

    /// Those of the apps that have accounts or whose links we receive, or the first one when there is
    /// none. Somebody who uses one app sees nothing of the others.
    var shown: [LinkReceiver] {
        let used = Set(directory.usedApps.map(\.id))
        let shown = receivers.filter { used.contains($0.app.id) || $0.isOn || $0.isHolding }
        return shown.isEmpty ? Array(receivers.prefix(1)) : shown
    }

    var needsUser: Bool { receivers.contains(where: \.needsUser) }

    func check() { for receiver in receivers { receiver.check() } }
}

/// Who receives the links, and which account opens each kind.
struct LinksPage: View {
    let directory: AccountDirectory
    let links: LinksOverview
    /// Nil until the user picks an app.
    @State private var picked: String?

    init(directory: AccountDirectory, links: LinksOverview, picked: String? = nil) {
        self.directory = directory
        self.links = links
        _picked = State(initialValue: picked)
    }

    /// First the one that needs the user.
    private var receiver: LinkReceiver {
        let shown = links.shown
        return shown.first { $0.app.id == picked } ?? shown.first(where: \.needsUser) ?? shown[0]
    }

    private var app: SupportedApp { receiver.app }
    private var accounts: [Account] { directory.accounts(of: app) }

    var body: some View {
        Form {
            if links.shown.count > 1 {
                Section {
                    Picker("App", selection: Binding(get: { app.id }, set: { picked = $0 })) {
                        ForEach(links.shown, id: \.app.id) { Text($0.app.name).tag($0.app.id) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            Section { LinksSetting(receiver: receiver) }
            Section {
                ForEach(app.changeableGroups, id: \.self) { group in
                    Picker(app.name(of: group).title, selection: rule(for: group)) { choices(for: group) }
                }
                ForEach([LinkGroup.signIn, .unknown], id: \.self) { group in
                    LabeledContent(app.name(of: group).title) { Label("Always asks", systemImage: "lock") }
                }
            } header: {
                Text("Which account opens a link")
            } footer: {
                Text(footer)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 540)
    }

    private var footer: String {
        let fixed = "Sign-in and unknown links always ask, because only you know which account they are for."
        guard accounts.count == 1 else { return fixed }
        return "You have one \(app.name) account, so it gets every \(app.name) link. These rules apply when you have more."
    }

    @ViewBuilder
    private func choices(for group: LinkGroup) -> some View {
        if group == .sessions {
            Text("The account that has the \(app.sessionNoun)").tag(LinkRule.automatic)
            Text("Ask").tag(LinkRule.ask)
        } else {
            Text("Ask").tag(LinkRule.automatic)
        }
        Divider()
        ForEach(accounts) { Text($0.name).tag(LinkRule.account($0.id)) }
        if case .account(let id) = rule(for: group).wrappedValue, !accounts.contains(where: { $0.id == id }) {
            Text("Ask, because “\(id.text)” doesn't exist").tag(LinkRule.account(id))
        }
    }

    private func rule(for group: LinkGroup) -> Binding<LinkRule> {
        Binding {
            let rule = directory.settings.value.rules[app.id, group]
            // For the other groups, both ask.
            return rule == .ask && group != .sessions ? .automatic : rule
        } set: {
            directory.setRule($0, for: group, app: app.id)
        }
    }
}

/// Who receives the links, and the switch for it.
struct LinksSetting: View {
    let receiver: LinkReceiver

    private var app: SupportedApp { receiver.app }

    var body: some View {
        LabeledContent("\(app.name) links go to", value: receiver.currentApp.map(name) ?? "No app")
        Toggle(isOn: Binding(get: { receiver.isOn }, set: turn)) {
            Text("Receive \(app.name) links")
            Text(explanation).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(receiver.status == .unavailable)
        if receiver.needsUser || receiver.status == .unavailable { warning }
    }

    private var warning: some View {
        HStack(alignment: .firstTextBaseline) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(receiver.summary)
                    if let advice = receiver.advice { Text(advice).font(.callout).foregroundStyle(.secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Spacer()
            switch receiver.status {
            case .taken: Button("Take the links back") { turn(on: true) }
            case .refused, .notSaved: Button("Try again") { turn(on: true) }
            case .notReturned: Button("Try again") { turn(on: false) }
            case .unavailable, .off, .receiving, .regaining: EmptyView()
            }
        }
    }

    private var explanation: String {
        let start = "AI Account Switch then finds the right account for each link, or asks you."
        guard let next = receiver.nextApp else { return start }
        return start + " When you turn this off or quit, the links go to \(next.name) again."
    }

    /// Our own app may have another name on disk.
    private func name(_ current: LinkApp) -> String {
        switch receiver.status {
        case .receiving, .notReturned: "AI Account Switch"
        default: current.name
        }
    }

    private func turn(on: Bool) {
        Task { if on { await receiver.turnOn() } else { await receiver.turnOff() } }
    }
}
