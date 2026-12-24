import Foundation
import Observation

/// Why an account can't be created with these values.
public enum DraftProblem: Equatable, Sendable {
    case nameMissing
    case idInvalid
    case idTaken
    /// "default" belongs to the default account, and a new account isn't that one.
    case idReserved
    case notAPath
    case notAFolder
    /// An account uses this folder, or one inside or around it.
    case usedBy(name: String)
    /// The original app uses it by default.
    case usedByOriginal(app: String)
    /// It is, or contains, a folder that our own app needs.
    case reserved
    /// Both folders are the same, or one is inside the other.
    case sameFolder
}

/// The values for a new account. A value that the user hasn't edited follows the name.
@MainActor @Observable
public final class AccountDraft {
    public enum Field: Hashable, Sendable, CaseIterable {
        case name, id, appFolder, codeFolder
    }

    public private(set) var name = ""
    public private(set) var id = ""
    public private(set) var appFolder = ""
    public private(set) var codeFolder = ""
    public var color: AccountColor
    public let app: SupportedApp

    private let directory: AccountDirectory
    private var edited: Set<Field> = []

    public init(app: SupportedApp, directory: AccountDirectory) {
        self.app = app
        self.directory = directory
        let used = Set(directory.accounts.map { directory.color(of: $0.id) })
        // Orange comes last, because Claude's own icon is orange.
        let suggestions = AccountColor.allCases.filter { $0 != .orange } + [.orange]
        color = suggestions.first { !used.contains($0) } ?? .blue
    }

    public subscript(field: Field) -> String {
        get {
            switch field {
            case .name: name
            case .id: id
            case .appFolder: appFolder
            case .codeFolder: codeFolder
            }
        }
        set {
            guard newValue != self[field] else { return }
            // An emptied field follows the name again.
            if newValue.isEmpty { edited.remove(field) } else { edited.insert(field) }
            set(field, newValue)
            suggest()
        }
    }

    private func set(_ field: Field, _ value: String) {
        switch field {
        case .name: name = value
        case .id: id = value
        case .appFolder: appFolder = value
        case .codeFolder: codeFolder = value
        }
    }

    private func suggest() {
        let hasName = !AccountDirectory.cleanName(name).isEmpty
        if !edited.contains(.id) {
            id = hasName
                ? AccountID(name: name, app: app, accounts: directory.accounts, reservesDefault: true).text : ""
        }
        let folders = hasName ? suggestedFolders : ("", "")
        if !edited.contains(.appFolder) { appFolder = folders.0 }
        if !edited.contains(.codeFolder) { codeFolder = folders.1 }
    }

    /// Folders that no account uses and that don't exist. One that exists can belong to an account of
    /// another tool that we don't know.
    private var suggestedFolders: (String, String) {
        let app = app
        // The folder already names the app, so `Codex-Work` is enough for `work-chatgpt`.
        let base = edited.contains(.id) ? AccountID(id) ?? AccountID(name: name, taken: []) : AccountID(name: name, taken: [])
        var suffix = base.text
        var number = 2
        while true {
            let title = suffix.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "-")
            let folders = (
                "\(app.defaultAppFolder)-\(title)", "\(app.defaultCodeFolder)-\(suffix)")
            let isFree = [folders.0, folders.1].allSatisfy { folder in
                directory.problem(withFolder: folder) == nil
                    && !FileManager.default.fileExists(atPath: directory.catalog.expand(folder))
            }
            if isFree { return folders }
            suffix = "\(base.text)-\(number)"
            number += 1
        }
    }

    // MARK: Checks

    public func problem(_ field: Field) -> DraftProblem? {
        switch field {
        case .name:
            return AccountDirectory.cleanName(name).isEmpty ? .nameMissing : nil
        case .id:
            guard let id = AccountID(id) else { return .idInvalid }
            if directory.account(id) != nil { return .idTaken }
            return id == .default ? .idReserved : nil
        case .appFolder:
            return directory.problem(withFolder: appFolder)
        case .codeFolder:
            if let problem = directory.problem(withFolder: codeFolder) { return problem }
            guard let first = directory.path(fromUser: appFolder), let second = directory.path(fromUser: codeFolder)
            else { return nil }
            return FolderKey(first).overlaps(FolderKey(second)) ? .sameFolder : nil
        }
    }

    public var isValid: Bool { Field.allCases.allSatisfy { problem($0) == nil } }

    /// The folder exists, so the account will use what is in it.
    public func exists(_ field: Field) -> Bool {
        directory.path(fromUser: self[field]).map(FileManager.default.fileExists(atPath:)) ?? false
    }

    /// Nil while a value has a problem.
    var account: Account? {
        guard isValid, let id = AccountID(id), let appFolder = directory.path(fromUser: appFolder),
              let codeFolder = directory.path(fromUser: codeFolder)
        else { return nil }
        return Account(
            id: id, name: AccountDirectory.cleanName(name), app: app.id, appFolder: appFolder, codeFolder: codeFolder)
    }
}

extension AccountDirectory {
    static func cleanName(_ name: String) -> String {
        let words = name.split { $0.isWhitespace || $0.isNewline }
        return String(words.joined(separator: " ").prefix(maximumNameLength))
    }

    /// An absolute path without `~`, `.` or `..`. Nil when the text isn't one.
    func path(fromUser text: String) -> String? {
        let text = catalog.expand(text.trimmingCharacters(in: .whitespaces))
        guard text.hasPrefix("/"), text.utf8.count < 900,
              !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { return nil }
        return URL(fileURLWithPath: text).standardizedFileURL.path
    }

    /// Why a new account can't have this folder.
    func problem(withFolder text: String) -> DraftProblem? {
        guard let path = path(fromUser: text) else { return .notAPath }
        let key = FolderKey(path)
        for account in accounts where [account.appFolder, account.codeFolder].contains(where: { FolderKey($0).overlaps(key) }) {
            return .usedBy(name: account.name)
        }
        for app in catalog.apps {
            let defaults = [catalog.defaultAppFolder(of: app), catalog.defaultCodeFolder(of: app)]
            if defaults.contains(where: { FolderKey($0).overlaps(key) }) { return .usedByOriginal(app: app.name) }
        }
        let own = [settings.folder, catalog.copiesFolder]
        if own.contains(where: { FolderKey($0).overlaps(key) }) { return .reserved }
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue { return .notAFolder }
        return nil
    }
}
