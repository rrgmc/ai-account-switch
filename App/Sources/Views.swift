import AccountSwitchCore
import AppKit
import CopyIcons
import SwiftUI

extension AccountColor {
    var color: Color { Color(nsColor: nsColor) }
}

/// The icon of the account's app, or a letter when there is no such app.
struct AccountIcon: View {
    enum Mark {
        /// Leaves the icon as it is.
        case none
        /// Draws the icon of our copy from the original's. The copy itself keeps its old icon while it
        /// runs, and a new color or name must show at once.
        case copy
        /// The original app has no mark in the Dock, so we add the badge of our copies to it here.
        case badge
        /// Tells apart the copies of other tools, which can all look like the original, or have a badge.
        case circle
    }

    private static let size: CGFloat = 26

    let account: Account
    let color: AccountColor
    let appPath: String?
    var mark = Mark.circle
    let isDemo: Bool

    var body: some View {
        if !isDemo, let appPath, FileManager.default.fileExists(atPath: appPath) {
            Image(nsImage: image(NSWorkspace.shared.icon(forFile: appPath)))
                .resizable()
                .frame(width: Self.size, height: Self.size)
                .overlay(alignment: .bottomTrailing) {
                    if mark == .circle {
                        Circle()
                            .fill(color.color)
                            .strokeBorder(.white, lineWidth: 1.5)
                            .frame(width: 11, height: 11)
                            .offset(x: 2, y: 1)
                    }
                }
        } else {
            Text(account.name.prefix(1).uppercased())
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Self.size, height: Self.size)
                .background(Color(nsColor: color.badgeColor), in: .rect(cornerRadius: 7))
        }
    }

    private func image(_ original: NSImage) -> NSImage {
        let icon = CopyIcon(color: color, name: account.name)
        return switch mark {
        case .none, .circle: original
        case .copy: IconPainter.preview(icon, on: original, size: Self.size)
        case .badge: IconPainter.badged(icon, on: original, size: Self.size)
        }
    }
}

extension AccountIcon {
    @MainActor
    init(_ account: Account, in directory: AccountDirectory, isDemo: Bool) {
        var appPath = directory.appPath(of: account.id), mark = Mark.circle
        if directory.usesOriginalApp(account) {
            mark = .badge
        } else if let copy = directory.ownCopy(of: account.id) {
            if let original = directory.installedOriginal(of: account) {
                appPath = original
                mark = .copy
            } else if copy.icon != nil {
                mark = .none
            }
        }
        self.init(account: account, color: directory.color(of: account.id), appPath: appPath, mark: mark, isDemo: isDemo)
    }
}

extension AccountDirectory {
    /// Where the original of the account's app is, when it is installed.
    func installedOriginal(of account: Account) -> String? {
        catalog.app(id: account.app).map(catalog.originalPaths(of:))?
            .first(where: FileManager.default.fileExists(atPath:))
    }
}

/// Stands above the accounts of one app, when there are accounts of several.
struct AppHeading: View {
    let app: SupportedApp

    var body: some View {
        Text(app.name)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

struct DemoMark: View {
    var body: some View {
        Text("Demo")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: .capsule)
    }
}

/// The panel under the menu bar icon.
struct PanelView: View {
    struct Actions {
        var show: (AccountID) -> Void = { _ in }
        var copyLink: (Account) -> Void = { _ in }
        /// Opens the settings, with this account when there is one.
        var settings: (AccountID?) -> Void = { _ in }
        var setup: () -> Void = {}
        var update: () -> Void = {}
        var quit: (AccountID) -> Void = { _ in }
        var quitApp: () -> Void = {}
    }

    let directory: AccountDirectory
    let receivers: [LinkReceiver]
    /// Accounts whose copy runs with the wrong folders.
    var uncorrected: Set<AccountID> = []
    let lastResult: String?
    var isSetupUnfinished = false
    /// The version that a check found.
    var availableUpdate: String?
    let isDemo: Bool
    let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Accounts").font(.headline)
                Spacer()
                if isDemo { DemoMark() }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            if directory.accounts.isEmpty {
                Text("Open \(directory.catalog.appNames), and its account appears here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
            ForEach(directory.usedApps, id: \.id) { app in
                if directory.usedApps.count > 1 { AppHeading(app: app).padding(.leading, 14) }
                ForEach(directory.accounts(of: app)) { account in
                    PanelRow(
                        account: account, icon: AccountIcon(account, in: directory, isDemo: isDemo),
                        state: state(of: account), isOpen: directory.openAccounts[account.id] != nil, actions: actions)
                }
                .padding(.horizontal, 6)
            }
            ForEach(directory.accounts.filter { uncorrected.contains($0.id) }) { account in
                Label(
                    "\(account.name) was opened without its folders. Click it to open it correctly.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.top, 4)
            }

            Divider().padding(.vertical, 6)

            VStack(alignment: .leading, spacing: 4) {
                if let problem = directory.problem {
                    Label(problem.text, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.primary)
                }
                ForEach(receivers, id: \.app.id) { receiver in
                    if receiver.needsUser {
                        Label(receiver.summary, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.primary)
                    } else {
                        Text(receiver.summary)
                    }
                }
                Text("Last link: \(lastResult ?? "none yet")")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)

            if let availableUpdate {
                HStack {
                    Label("Version \(availableUpdate) is available.", systemImage: "arrow.down.circle")
                    Spacer()
                    Button("Show update…", action: actions.update).buttonStyle(.borderless)
                }
                .font(.caption)
                .padding(.horizontal, 14)
                .padding(.top, 6)
            }

            HStack {
                Button("Settings…") { actions.settings(nil) }
                if isSetupUnfinished { Button("Finish setup…", action: actions.setup) }
                Spacer()
                Button("Quit AI Account Switch", action: actions.quitApp)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
        .frame(width: 290)
        .modifier(WindowBackground())
    }

    private func state(of account: Account) -> String {
        if uncorrected.contains(account.id) { return "Wrong account" }
        if directory.front == account.id { return "In front" }
        return directory.openAccounts[account.id] == nil ? "Closed" : "Open"
    }
}

extension AccountDirectory.StorageProblem {
    var text: String {
        switch self {
        case .unreadable: "The saved accounts can't be read. Changes aren't saved."
        case .notSaved: "The last change can't be saved."
        }
    }
}

private struct PanelRow: View {
    let account: Account
    let icon: AccountIcon
    let state: String
    let isOpen: Bool
    let actions: PanelView.Actions
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Button { actions.show(account.id) } label: {
                HStack(spacing: 10) {
                    icon
                    Text(account.name).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(state)
                        .font(.caption)
                        .foregroundStyle(isOpen ? .primary : .secondary)
                }
                .padding(.leading, 8)
                .padding(.vertical, 5)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // The system's ring covers the state. The background shows the focus of the keyboard too.
            .focused($isFocused)
            .focusEffectDisabled()

            Menu {
                Button("Copy account link") { actions.copyLink(account) }
                Button("Settings") { actions.settings(account.id) }
                Divider()
                Button("Quit") { actions.quit(account.id) }.disabled(!isOpen)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 26)
            .accessibilityLabel("More for \(account.name)")
        }
        .background(isHovered || isFocused ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .onHover { isHovered = $0 }
    }
}

/// The link chooser.
struct ChooserView: View {
    @Bindable var model: ChooserModel
    let directory: AccountDirectory
    let isDemo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(model.title).font(.title3.weight(.semibold))
                    Spacer()
                    if isDemo { DemoMark() }
                }
                if let notice = model.notice {
                    Label(notice, systemImage: "info.circle").font(.callout)
                }
                Text("Choose an account.").font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 2) {
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    HStack(spacing: 4) {
                        ChooserRow(
                            model: model, row: row, number: index + 1,
                            icon: AccountIcon(row.account, in: directory, isDemo: isDemo))
                        if let terminal = model.terminalName {
                            TerminalButton(model: model, row: row, terminal: terminal)
                        }
                    }
                }
            }

            if let terminal = model.terminalName {
                Text("\(Image(systemName: "apple.terminal")) or T opens the folder in \(terminal).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let label = model.rememberLabel {
                Toggle(label, isOn: $model.remembers).toggleStyle(.checkbox)
            }

            HStack {
                if model.waiting > 0 {
                    Text(model.waiting == 1 ? "1 more link is waiting" : "\(model.waiting) more links are waiting")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { model.answer(.cancel) }
            }
        }
        .padding(16)
        .frame(width: 360)
        .modifier(WindowBackground())
    }
}

private struct ChooserRow: View {
    let model: ChooserModel
    let row: ChooserModel.Row
    let number: Int
    let icon: AccountIcon
    @State private var isHovered = false

    private var isHighlighted: Bool { model.highlighted == row.id }

    var body: some View {
        Button { model.answer(.account(row.id)) } label: {
            HStack(spacing: 10) {
                Text(number < 10 ? "\(number)" : "")
                    .font(.caption.monospacedDigit())
                    .frame(width: 12)
                    .opacity(0.7)
                icon
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.account.name).fontWeight(.medium).lineLimit(1)
                    if let app = model.appName(of: row) { Text(app).font(.caption).opacity(0.85) }
                    if let reason = model.reason(for: row) { Text(reason).font(.caption).opacity(0.85) }
                }
                Spacer(minLength: 8)
                Text(model.state(of: row)).font(.caption).opacity(0.85)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .foregroundStyle(isHighlighted ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .background(background, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    private var background: AnyShapeStyle {
        if isHighlighted { return AnyShapeStyle(Color(nsColor: .selectedContentBackgroundColor)) }
        return isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear)
    }
}

/// Opens the folder of the link in the terminal, with the account beside it.
private struct TerminalButton: View {
    let model: ChooserModel
    let row: ChooserModel.Row
    let terminal: String
    @State private var isHovered = false

    var body: some View {
        Button { model.openTerminal(row) } label: {
            Image(systemName: "apple.terminal")
                .frame(width: 34)
                .frame(maxHeight: .infinity)
                .background(
                    isHovered && model.canOpenTerminal ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                    in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!model.canOpenTerminal)
        .onHover { isHovered = $0 }
        .help(model.canOpenTerminal ? "Open in \(terminal)" : "A saved answer always opens the app.")
        .accessibilityLabel("Open \(row.account.name) in \(terminal)")
    }
}

@MainActor @Observable
final class MessageList {
    private(set) var items: [LinkMessage] = []

    /// Replaces an earlier message about the same link.
    func put(_ message: LinkMessage) {
        if let index = items.firstIndex(where: { $0.id == message.id }) {
            items[index] = message
        } else {
            items.append(message)
        }
    }

    func remove(_ id: LinkMessage.ID) { items.removeAll { $0.id == id } }
}

/// The small messages in the corner of the screen.
struct MessagesView: View {
    let list: MessageList
    let close: (LinkMessage.ID) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(list.items) { message in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol(message))
                        .foregroundStyle(message.lifetime == .untilClosed ? .orange : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.title).fontWeight(.medium)
                        if let detail = message.detail {
                            Text(detail).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if message.lifetime == .untilClosed {
                        Button { close(message.id) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Close")
                    }
                }
                .padding(12)
                .frame(width: message.detail == nil ? 220 : 320, alignment: .leading)
                .modifier(WindowBackground())
            }
        }
    }

    private func symbol(_ message: LinkMessage) -> String {
        switch message.lifetime {
        case .brief: "checkmark.circle"
        case .untilReplaced: "hourglass"
        case .untilClosed: "exclamationmark.triangle"
        }
    }
}
