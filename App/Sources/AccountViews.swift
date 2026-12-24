import AccountSwitchCore
import AppKit
import CopyIcons
import SwiftUI

/// The accounts, and the details of one or the values of a new one.
struct AccountsPage: View {
    struct Actions {
        /// A name, a color or an ID changed.
        var changed: () -> Void = {}
        var open: (AccountID) -> Void = { _ in }
    }

    let directory: AccountDirectory
    let manager: AccountManager
    @Bindable var selection: AccountSelection
    let isDemo: Bool
    var actions = Actions()
    /// For the pictures of the windows.
    var newID: String?
    var asksToRemove = false
    var createProblem: AccountManager.CreateProblem?
    /// The page is then as high as the details, without scrolling.
    var showsWholePage = false

    /// The window resizes too late when the page grows, and its top then goes under the toolbar. So the
    /// height is constant, and the details scroll.
    private static let height: CGFloat = 540

    private var selected: Account? {
        directory.accounts.first { $0.id == selection.id }
            ?? directory.usedApps.first.flatMap { directory.accounts(of: $0).first }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            list
            Divider()
            details
                .scrollDisabled(showsWholePage)
                .fixedSize(horizontal: false, vertical: showsWholePage)
        }
        .frame(width: 680, height: showsWholePage ? nil : Self.height)
    }

    @ViewBuilder
    private var details: some View {
        if let draft = selection.draft {
            NewAccountForm(
                draft: draft, directory: directory, manager: manager, selection: selection, problem: createProblem)
        } else if let selected {
            AccountDetails(
                account: selected, directory: directory, manager: manager, selection: selection, isDemo: isDemo,
                actions: actions, newID: newID, asksToRemove: asksToRemove
            )
            // The fields keep what is typed, so another account needs new ones.
            .id(selected.appFolder)
        } else {
            Text("Open \(directory.catalog.appNames), and its account appears here. You can also add an account.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(40)
                .frame(maxWidth: .infinity, minHeight: 380)
        }
    }

    /// The apps that can have a new account: those on this Mac, and those with accounts.
    private var newAccountApps: [SupportedApp] {
        let used = Set(directory.usedApps.map(\.id))
        let apps = directory.catalog.apps.filter { app in
            used.contains(app.id)
                || directory.catalog.originalPaths(of: app).contains(where: FileManager.default.fileExists(atPath:))
        }
        return apps.isEmpty ? Array(directory.catalog.apps.prefix(1)) : apps
    }

    @ViewBuilder
    private var addButton: some View {
        if newAccountApps.count == 1 {
            Button("Add account…", systemImage: "plus") { add(newAccountApps[0]) }
        } else {
            Menu("Add account", systemImage: "plus") {
                ForEach(newAccountApps, id: \.id) { app in Button("\(app.name)…") { add(app) } }
            }
            .fixedSize()
        }
    }

    private func add(_ app: SupportedApp) {
        selection.created = nil
        selection.draft = AccountDraft(app: app, directory: directory)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(directory.usedApps, id: \.id) { app in
                        if directory.usedApps.count > 1 { AppHeading(app: app).padding(.leading, 6) }
                        ForEach(directory.accounts(of: app)) { account in
                            AccountRow(
                                name: account.name, icon: AccountIcon(account, in: directory, isDemo: isDemo),
                                isDefault: directory.isDefaultForLinks(account),
                                isSelected: selection.draft == nil && account.id == selected?.id
                            ) { selection.select(account.id) }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            addButton.disabled(selection.draft != nil)
        }
        .padding(10)
        .frame(width: 180, alignment: .leading)
    }
}

private struct AccountRow: View {
    let name: String
    let icon: AccountIcon
    let isDefault: Bool
    let isSelected: Bool
    let select: () -> Void
    @FocusState private var isFocused: Bool

    private var background: AnyShapeStyle {
        if isSelected { return AnyShapeStyle(Color(nsColor: .selectedContentBackgroundColor)) }
        return isFocused ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear)
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                icon
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
                if isDefault { Text("Default").font(.caption).opacity(0.7).fixedSize() }
            }
            .padding(6)
            .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .background(background, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // With keyboard navigation, a click leaves the system's ring around the row. The background shows
        // the focus instead.
        .focused($isFocused)
        .focusEffectDisabled()
        // A click doesn't move the focus, so another row would keep that background.
        .onChange(of: isSelected, initial: true) { if isSelected { isFocused = true } }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ColorPicker: View {
    let selected: AccountColor
    let pick: (AccountColor) -> Void

    var body: some View {
        HStack(spacing: 7) {
            ForEach(AccountColor.allCases, id: \.self) { color in
                Button { pick(color) } label: {
                    Circle()
                        .fill(color.color)
                        .frame(width: 16, height: 16)
                        .padding(3)
                        .overlay { Circle().strokeBorder(color == selected ? .primary : Color.clear, lineWidth: 2) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.name)
                .accessibilityAddTraits(color == selected ? .isSelected : [])
                .help(color.name)
            }
        }
    }
}

/// Something that the user has to know, with what can be done about it.
struct WarningLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }
}

/// Small text under a setting.
struct Explanation: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Asks for the values of a new account.
private struct NewAccountForm: View {
    @Bindable var draft: AccountDraft
    let directory: AccountDirectory
    let manager: AccountManager
    let selection: AccountSelection
    @State private var problem: AccountManager.CreateProblem?
    @FocusState private var isNameFocused: Bool

    init(
        draft: AccountDraft, directory: AccountDirectory, manager: AccountManager, selection: AccountSelection,
        problem: AccountManager.CreateProblem?
    ) {
        self.draft = draft
        self.directory = directory
        self.manager = manager
        self.selection = selection
        _problem = State(initialValue: problem)
    }

    var body: some View {
        Form {
            Section("New \(draft.app.name) account") {
                field("Name", .name).focused($isNameFocused)
                LabeledContent("Color") { ColorPicker(selected: draft.color) { draft.color = $0 } }
                field("ID", .id)
            }
            .disabled(manager.isCreating)
            Section {
                folder("App folder", .appFolder)
                folder("Code folder", .codeFolder)
            } footer: {
                Explanation(draft.app.folderContents)
            }
            .disabled(manager.isCreating)
            Section {
                Explanation(
                    "The account gets its own copy of \(draft.app.name), with its own Dock icon. When you open it for the "
                        + "first time, \(draft.app.name) asks you to sign in.")
                if let problem { WarningLabel(text(problem)) }
                HStack {
                    if manager.isCreating {
                        ProgressView().controlSize(.small)
                        Text("Making the copy…").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cancel") { selection.draft = nil }
                    Button("Create account", action: create).disabled(!draft.isValid)
                }
                .disabled(manager.isCreating)
            }
        }
        .formStyle(.grouped)
        // Without a border, an empty field can't be seen, and neither can the focus.
        .textFieldStyle(.roundedBorder)
        .onAppear { isNameFocused = true }
    }

    private func create() {
        problem = nil
        Task {
            switch await manager.create(draft) {
            case .success(let id):
                selection.select(id)
                selection.created = id
            case .failure(let failure):
                problem = failure
            }
        }
    }

    private func field(_ title: String, _ field: AccountDraft.Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(title, text: $draft[field], prompt: field == .name ? Text("Such as Work") : nil)
            warning(field)
        }
    }

    @ViewBuilder
    private func warning(_ field: AccountDraft.Field) -> some View {
        // An empty form isn't a mistake yet.
        if !draft[field].isEmpty || (field != .name && !draft.name.isEmpty), let problem = draft.problem(field) {
            WarningLabel(text(problem)).font(.callout)
        }
    }

    /// The path has a line of its own, because it is long.
    private func folder(_ title: String, _ field: AccountDraft.Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) { Button("Choose…") { choose(field) } }
            TextField(title, text: $draft[field], prompt: Text("A folder that no other account uses"))
                .labelsHidden()
                .multilineTextAlignment(.leading)
            warning(field)
            if draft.problem(field) == nil, draft.exists(field) {
                Explanation("This folder exists already. The account uses what is in it.")
            }
        }
    }

    private func choose(_ field: AccountDraft.Field) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        // The code folder starts with a dot.
        panel.showsHiddenFiles = true
        panel.begin { answer in
            if answer == .OK, let url = panel.url { draft[field] = url.path }
        }
    }

    private func text(_ problem: AccountManager.CreateProblem) -> String {
        switch problem {
        case .values: "Something changed in the meantime. Check the values above."
        case .copy(let problem): problem.explanation(app: draft.app.name, account: draft.name)
        case .notSaved: "The account can't be saved. Check that your disk isn't full, and then try again."
        case .busy: "Another account is being created. Try again in a moment."
        }
    }

    private func text(_ problem: DraftProblem) -> String {
        switch problem {
        case .nameMissing: "The account needs a name."
        case .idInvalid: AccountDetails.idRule
        case .idTaken: "Another account has this ID."
        case .idReserved: "“default” always means the default account. Choose another ID."
        case .notAPath: "Write a full path, such as \(draft.app.defaultAppFolder)-Work."
        case .notAFolder: "This is a file."
        case .usedBy(let name): "“\(name)” uses this folder. Each account needs its own."
        case .usedByOriginal(let app): "The original \(app) uses this folder."
        case .reserved: "AI Account Switch uses this folder."
        case .sameFolder: "The two folders must be different, and one can't be inside the other."
        }
    }
}

private struct AccountDetails: View {
    let account: Account
    let directory: AccountDirectory
    let manager: AccountManager
    let selection: AccountSelection
    let isDemo: Bool
    let actions: AccountsPage.Actions
    @State private var name: String
    /// Nil while the ID isn't being changed.
    @State private var newID: String?
    @State private var asksToRemove: Bool
    @State private var hasCopied = false
    @FocusState private var isNameFocused: Bool

    init(
        account: Account, directory: AccountDirectory, manager: AccountManager, selection: AccountSelection,
        isDemo: Bool, actions: AccountsPage.Actions, newID: String?, asksToRemove: Bool
    ) {
        self.account = account
        self.directory = directory
        self.manager = manager
        self.selection = selection
        self.isDemo = isDemo
        self.actions = actions
        _name = State(initialValue: account.name)
        _newID = State(initialValue: newID)
        _asksToRemove = State(initialValue: asksToRemove)
    }

    private static let removalButtons = "removal buttons"
    static let idRule = "An ID has 1 to 32 lowercase letters, digits and hyphens. It starts with a letter or a digit."

    private var appName: String { directory.catalog.app(id: account.app)?.name ?? account.app }
    private var isOpen: Bool { directory.openAccounts[account.id] != nil }
    private var isBusy: Bool { manager.activities[account.id] != nil }

    var body: some View {
        ScrollViewReader { scroll in
            form
                // The question is longer than the buttons that it replaces, and would end below the window.
                .onChange(of: asksToRemove) { if asksToRemove { scroll.scrollTo(Self.removalButtons, anchor: .bottom) } }
        }
    }

    private var form: some View {
        Form {
            if selection.created == account.id {
                Section {
                    LabeledContent {
                        Button("Open \(account.name)") { actions.open(account.id) }.disabled(isOpen)
                    } label: {
                        Text("\(account.name) is ready")
                        Text("\(appName) asks you to sign in when it opens for the first time.")
                    }
                }
            }
            Section {
                TextField("Name", text: $name)
                    .focused($isNameFocused)
                    .onSubmit(saveName)
                    .onChange(of: isNameFocused) { if !isNameFocused { saveName() } }
                    .onDisappear(perform: saveName)
                LabeledContent("Color") {
                    ColorPicker(selected: directory.color(of: account.id)) {
                        directory.setColor($0, of: account.id)
                        actions.changed()
                    }
                }
                LabeledContent("ID") {
                    Text(account.id.text).textSelection(.enabled)
                    if newID == nil { Button("Change…") { newID = account.id.text } }
                }
                if let newID { idEditor(newID) }
                defaultMark
            }
            Section { accountLink }
            Section("Dock icon") { dockIcon }
            Section {
                folder("App folder", account.appFolder)
                folder("Code folder", account.codeFolder)
            }
            if let problem = directory.problem {
                Label(problem.text, systemImage: "exclamationmark.triangle")
            }
            if asksToRemove {
                Section("Remove \(account.name)?") { removal }
            } else {
                HStack {
                    Button("Show folders", action: showFolders).disabled(existingFolders.isEmpty)
                    Spacer()
                    // The original app would bring this account back at once.
                    if !directory.usesOriginalApp(account) { Button("Remove…") { asksToRemove = true } }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Default account

    @ViewBuilder
    private var defaultMark: some View {
        let blocking = directory.accountBlockingDefault(account)
        LabeledContent {
            if directory.isDefaultForLinks(account) {
                Text("Yes")
            } else {
                Button("Make default") {
                    directory.makeDefault(account.id)
                    actions.changed()
                }
                .disabled(blocking != nil)
            }
        } label: {
            Text("Default account")
            if let blocking {
                Text("\(blocking.name) has the ID “default”. Change that ID first.")
            } else {
                Text(defaultExplanation)
            }
        }
    }

    private var defaultExplanation: String {
        let apps = directory.usedApps
        guard apps.count > 1, let app = directory.catalog.app(id: account.app) else {
            return "Account links with “default” go to the default account."
        }
        let alone = app.id == apps[0].id ? ", and “default” without a link," : ""
        return "\(app.name) links for “default”\(alone) go to the default \(app.name) account."
    }

    private var reservedExplanation: String {
        guard let app = directory.catalog.app(id: account.app), !directory.catalog.canHaveIDDefault(app) else {
            return "“default” always means the default account. Make this account the default first, or choose another ID."
        }
        return "“default” always means the default account. A \(app.name) account can't have this ID."
    }

    // MARK: Account link

    private var accountLink: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Account link") { Button(hasCopied ? "Copied" : "Copy", action: copyLink) }
            // It has a line of its own, because an ID can be long.
            Text(account.link)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Explanation("Opens \(account.name). To open a \(appName) link in this account, add “/” and that link at the end.")
        }
    }

    // MARK: Dock icon

    @ViewBuilder
    private var dockIcon: some View {
        let state = manager.copyState(of: account)
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: preview(state)).resizable().frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(title(state))
                Explanation(explanation(state))
            }
        }
        if let problem = manager.problems[account.id] {
            WarningLabel(problem.explanation(app: appName, account: account.name))
        }
        if isBusy {
            HStack {
                ProgressView().controlSize(.small)
                Text(manager.activities[account.id] == .removing ? "Removing…" : "Working on the copy…")
                    .foregroundStyle(.secondary)
            }
        } else {
            switch state {
            case .original: EmptyView()
            case .otherApp:
                HStack {
                    if isOpen { Text("Quit \(account.name) first.").foregroundStyle(.secondary) }
                    Spacer()
                    Button("Give it its own app") { Task { await manager.giveCopy(to: account.id) } }.disabled(isOpen)
                }
            case .ours, .oursChangesLater, .missing:
                HStack {
                    Spacer()
                    if manager.problems[account.id] != nil || state == .missing {
                        Button(state == .missing ? "Make it now" : "Try again") {
                            Task { await manager.tryAgain(account.id) }
                        }
                        .disabled(isOpen)
                    }
                    if state != .missing { Button("Show in Finder", action: showCopy).disabled(isDemo) }
                }
            }
        }
    }

    private func title(_ state: AccountManager.CopyState) -> String {
        switch state {
        case .original: "The original \(appName)"
        case .otherApp: "An app that AI Account Switch didn't make"
        case .ours, .oursChangesLater: "Its own copy of \(appName)"
        case .missing: "Its copy of \(appName) is gone"
        }
    }

    private func explanation(_ state: AccountManager.CopyState) -> String {
        switch state {
        case .original: "This account doesn't need a copy."
        case .otherApp:
            "AI Account Switch doesn't change that app, or correct its starts. It can make an app of its own for "
                + "\(account.name), with the same folders and sign-in. The other app stays where it is. Don't open "
                + "\(account.name) from it any more, because two apps must not use one account at the same time."
        case .ours: "To keep it in the Dock, open \(account.name), and then choose Options, Keep in Dock from its icon."
        case .oursChangesLater:
            isOpen ? "It gets its new version or icon after you quit \(account.name)."
                : "It gets its new version or icon in a moment, or when you open \(account.name)."
        case .missing: "AI Account Switch makes it again when you open \(account.name) from the menu bar."
        }
    }

    private func preview(_ state: AccountManager.CopyState) -> NSImage {
        let original = directory.catalog.app(id: account.app)
            .map(directory.catalog.originalPaths(of:))?.first(where: FileManager.default.fileExists(atPath:))
        let image = original.map(NSWorkspace.shared.icon(forFile:)) ?? NSWorkspace.shared.icon(for: .application)
        guard state != .original else { return image }
        return IconPainter.preview(
            CopyIcon(color: directory.color(of: account.id), name: account.name), on: image, size: 48)
    }

    private func showCopy() {
        guard let path = directory.ownCopy(of: account.id)?.path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
    }

    // MARK: Removing

    @ViewBuilder
    private var removal: some View {
        let copy = switch manager.copyState(of: account) {
        case .ours, .oursChangesLater: "Its copy of \(appName) goes to the Trash. "
        case .otherApp: "The app that it was opened from stays where it is. If you open it, the account appears here again. "
        case .original, .missing: ""
        }
        Explanation(
            copy + "The two folders above stay on your Mac, with the sign-in and the sessions. "
                + "To delete them too, use Show folders before you remove the account.")
        HStack {
            if isOpen { Text("Quit \(account.name) first.").foregroundStyle(.secondary) }
            Spacer()
            Button("Show folders", action: showFolders).disabled(existingFolders.isEmpty)
            Button("Cancel") { asksToRemove = false }
            Button("Remove", role: .destructive, action: remove).disabled(isOpen || isBusy)
        }
        .id(Self.removalButtons)
    }

    private func remove() {
        Task {
            if await manager.remove(account.id) == nil {
                selection.select(nil)
                actions.changed()
            } else {
                asksToRemove = false
            }
        }
    }

    // MARK: Values

    @ViewBuilder
    private func idEditor(_ text: String) -> some View {
        let problem = directory.problem(withID: text, for: account.id)
        VStack(alignment: .leading, spacing: 8) {
            TextField("New ID", text: Binding(get: { text }, set: { newID = $0 }))
                .onSubmit { if problem == nil { changeID(text) } }
            Group {
                switch problem {
                case .invalid:
                    Text(Self.idRule)
                case .taken:
                    Text("Another account has this ID.")
                case .reserved:
                    Text(reservedExplanation)
                case nil where account.id == .default:
                    Text("Account links with “default” will still go to this account.")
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
        actions.changed()
    }

    private func changeID(_ text: String) {
        directory.changeID(of: account.id, to: text)
        selection.select(AccountID(text))
        newID = nil
        actions.changed()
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
