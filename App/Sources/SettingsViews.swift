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

/// Who receives the links, and which account opens each kind.
struct LinksPage: View {
    let directory: AccountDirectory
    let receiver: LinkReceiver

    private var app: SupportedApp { receiver.app }
    private var accounts: [Account] { directory.accounts.filter { $0.app == app.id } }

    var body: some View {
        Form {
            Section {
                LabeledContent("\(app.name) links go to", value: receiver.currentApp.map(name) ?? "No app")
                Toggle(isOn: Binding(get: { receiver.isOn }, set: turn)) {
                    Text("Receive \(app.name) links")
                    Text(explanation).fixedSize(horizontal: false, vertical: true)
                }
                .disabled(receiver.status == .unavailable)
                if receiver.needsUser || receiver.status == .unavailable { warning }
            }
            Section {
                ForEach([LinkGroup.chats, .sessions, .cowork], id: \.self) { group in
                    Picker(group.name, selection: rule(for: group)) { choices(for: group) }
                }
                ForEach([LinkGroup.signIn, .unknown], id: \.self) { group in
                    LabeledContent(group.name) { Label("Always asks", systemImage: "lock") }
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

    private var footer: String {
        let fixed = "Sign-in and unknown links always ask, because only you know which account they are for."
        guard accounts.count == 1 else { return fixed }
        return "You have one \(app.name) account, so it gets every \(app.name) link. These rules apply when you have more."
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

    @ViewBuilder
    private func choices(for group: LinkGroup) -> some View {
        if group == .sessions {
            Text("The account that has the session").tag(LinkRule.automatic)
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

/// The accounts, and the details of one.
struct AccountsPage: View {
    let directory: AccountDirectory
    @Bindable var selection: AccountSelection
    let isDemo: Bool
    var accountsChanged: () -> Void = {}
    var newID: String?

    private var selected: Account? {
        directory.accounts.first { $0.id == selection.id } ?? directory.accounts.first
    }

    var body: some View {
        Group {
            if let selected {
                HStack(alignment: .top, spacing: 0) {
                    list(selected)
                    Divider()
                    AccountDetails(
                        account: selected, directory: directory, selection: selection,
                        accountsChanged: accountsChanged, newID: newID
                    )
                    // The fields keep what is typed, so another account needs new ones.
                    .id(selected.appFolder)
                }
            } else {
                Text("Open Claude, and its account appears here.").foregroundStyle(.secondary)
            }
        }
        .frame(width: 640)
        .frame(minHeight: 380)
    }

    private func list(_ selected: Account) -> some View {
        VStack(spacing: 2) {
            ForEach(directory.accounts) { account in
                let isSelected = account.id == selected.id
                Button { selection.id = account.id } label: {
                    HStack(spacing: 8) {
                        AccountIcon(account, in: directory, isDemo: isDemo)
                        Text(account.name).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                    .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
                    .background(
                        isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 7))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 180)
    }
}

private struct AccountDetails: View {
    let account: Account
    let directory: AccountDirectory
    let selection: AccountSelection
    let accountsChanged: () -> Void
    @State private var name: String
    /// Nil while the ID isn't being changed.
    @State private var newID: String?
    @State private var hasCopied = false
    @FocusState private var isNameFocused: Bool

    init(
        account: Account, directory: AccountDirectory, selection: AccountSelection,
        accountsChanged: @escaping () -> Void, newID: String?
    ) {
        self.account = account
        self.directory = directory
        self.selection = selection
        self.accountsChanged = accountsChanged
        _name = State(initialValue: account.name)
        _newID = State(initialValue: newID)
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .focused($isNameFocused)
                    .onSubmit(saveName)
                    .onChange(of: isNameFocused) { if !isNameFocused { saveName() } }
                    .onDisappear(perform: saveName)
                LabeledContent("Color") { colors }
                LabeledContent("ID") {
                    Text(account.id.text).textSelection(.enabled)
                    if newID == nil { Button("Change…") { newID = account.id.text } }
                }
                if let newID { idEditor(newID) }
            }
            Section {
                folder("App folder", account.appFolder)
                folder("Code folder", account.codeFolder)
            }
            if let problem = directory.problem {
                Label(problem.text, systemImage: "exclamationmark.triangle")
            }
            HStack {
                Button(hasCopied ? "Copied" : "Copy account link", action: copyLink)
                Button("Show folders", action: showFolders).disabled(existingFolders.isEmpty)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var colors: some View {
        HStack(spacing: 7) {
            ForEach(AccountColor.allCases, id: \.self) { color in
                let isSelected = directory.color(of: account.id) == color
                Button { directory.setColor(color, of: account.id) } label: {
                    Circle()
                        .fill(color.color)
                        .frame(width: 16, height: 16)
                        .padding(3)
                        .overlay { Circle().strokeBorder(isSelected ? .primary : Color.clear, lineWidth: 2) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(color.name)
            }
        }
    }

    @ViewBuilder
    private func idEditor(_ text: String) -> some View {
        let problem = directory.problem(withID: text, for: account.id)
        VStack(alignment: .leading, spacing: 8) {
            TextField("New ID", text: Binding(get: { text }, set: { newID = $0 }))
                .onSubmit { if problem == nil { changeID(text) } }
            Group {
                switch problem {
                case .invalid:
                    Text("An ID has 1 to 32 lowercase letters, digits and hyphens. It starts with a letter or a digit.")
                case .taken:
                    Text("Another account has this ID.")
                case nil:
                    Label("Account links with “\(account.id.text)” will stop working.", systemImage: "exclamationmark.triangle")
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { newID = nil }
                Button("Change ID") { changeID(text) }.disabled(problem != nil || text == account.id.text)
            }
        }
    }

    private func folder(_ title: String, _ path: String) -> some View {
        LabeledContent(title) {
            Text((path as NSString).abbreviatingWithTildeInPath)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(path)
        }
    }

    private func saveName() {
        directory.rename(account.id, to: name)
        // The saved name can be shorter, and an empty one isn't saved.
        name = directory.account(account.id)?.name ?? name
        accountsChanged()
    }

    private func changeID(_ text: String) {
        directory.changeID(of: account.id, to: text)
        selection.id = AccountID(text)
        newID = nil
        accountsChanged()
    }

    private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(account.link, forType: .string)
        hasCopied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            hasCopied = false
        }
    }

    private var existingFolders: [URL] {
        [account.appFolder, account.codeFolder]
            .filter(FileManager.default.fileExists(atPath:))
            .map { URL(filePath: $0) }
    }

    private func showFolders() { NSWorkspace.shared.activateFileViewerSelecting(existingFolders) }
}
