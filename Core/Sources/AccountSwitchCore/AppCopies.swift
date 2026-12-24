import Foundation
import Security

/// Makes and changes the copies in one folder. It never changes anything outside that folder, and it
/// never changes anything in the `Contents` of a copy, because that would break the signature.
@MainActor
public final class AppCopies: CopyStore {
    /// Draws the icon on the app at `copy`, from the icon of the app at `original`.
    public typealias IconSetter = @MainActor (_ icon: CopyIcon, _ original: String, _ copy: String) -> Bool

    /// Where the copies are, below the home folder.
    public nonisolated static let folderName = "Applications/AI Account Switch"
    private nonisolated static let temporaryPrefix = ".new-"
    /// Makes the copies one at a time, and not in a task. Checking the signature of a large app takes a
    /// moment, and waits for other threads. In tasks, a few checks at once can take all the threads
    /// that Swift has for tasks, and then none of them ever finishes.
    private nonisolated static let queue = DispatchQueue(label: "com.rrgmc.ai-account-switch.copies", qos: .userInitiated)

    public let folder: String
    private let catalog: AppCatalog
    private let setIcon: IconSetter
    private let trash: @MainActor (URL) throws -> Void

    public init(
        catalog: AppCatalog, setIcon: @escaping IconSetter,
        trash: @escaping @MainActor (URL) throws -> Void = {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    ) {
        folder = catalog.copiesFolder
        self.catalog = catalog
        self.setIcon = setIcon
        self.trash = trash
    }

    // MARK: Questions

    public func isOurs(_ path: String) -> Bool { catalog.isOwnCopy(path) }

    public func exists(_ path: String) -> Bool { AppInfo(path) != nil }
    public func hasIcon(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path + "/Icon\r") }

    public func isOriginalNewer(than path: String, app: SupportedApp) -> Bool {
        guard let original = original(of: app).flatMap(AppInfo.init), let copy = AppInfo(path) else { return false }
        return original.version > copy.version
    }

    public func freePath(for name: String, app: SupportedApp) -> String {
        let base = "\(app.name) \(Self.fileName(name))"
        var candidate = "\(folder)/\(base).app"
        var number = 2
        while Self.somethingIsAt(candidate) {
            candidate = "\(folder)/\(base) \(number).app"
            number += 1
        }
        return candidate
    }

    /// The first of the possible places that has the app.
    private func original(of app: SupportedApp) -> String? {
        catalog.originalPaths(of: app).first { AppInfo($0)?.bundleID == app.bundleID }
    }

    // MARK: Changes

    public func prepare(_ app: SupportedApp, icon: CopyIcon) async throws(CopyProblem) -> PreparedCopy {
        guard let original = original(of: app) else { throw .originalMissing }
        let folder = folder
        let temporary = "\(folder)/\(Self.temporaryPrefix)\(UUID().uuidString)"
        let result: Result<Void, CopyProblem> = await withCheckedContinuation { done in
            Self.queue.async {
                done.resume(returning: Result { () throws(CopyProblem) in
                    try Self.clone(original, to: temporary, in: folder)
                })
            }
        }
        try result.get()
        return PreparedCopy(path: temporary, hasIcon: setIcon(icon, original, temporary))
    }

    public func install(_ copy: PreparedCopy, at path: String) throws(CopyProblem) {
        guard isOurs(path) else { throw .notOurs }
        if Self.somethingIsAt(path) {
            // Something else than a copy isn't ours to delete.
            guard let old = AppInfo(path), old.bundleID == AppInfo(copy.path)?.bundleID else { throw .nameTaken }
            // Both apps change places in one step, so there is a working app at every moment.
            guard renamex_np(copy.path, path, UInt32(RENAME_SWAP)) == 0 else { throw Self.problem(errno) }
            // The old copy now has the temporary name. The next start deletes it when this fails.
            try? FileManager.default.removeItem(atPath: copy.path)
        } else {
            guard renamex_np(copy.path, path, UInt32(RENAME_EXCL)) == 0 else { throw Self.problem(errno) }
        }
    }

    public func discard(_ copy: PreparedCopy) { Self.removeTemporary(copy.path) }

    public func setIcon(_ icon: CopyIcon, of path: String, app: SupportedApp) -> Bool {
        guard isOurs(path), exists(path), let original = original(of: app) else { return false }
        return setIcon(icon, original, path)
    }

    public func moveToTrash(_ path: String) throws(CopyProblem) {
        guard isOurs(path) else { throw .notOurs }
        guard Self.somethingIsAt(path) else { return }
        do {
            try trash(URL(fileURLWithPath: path))
        } catch {
            throw Self.problem(error)
        }
    }

    public func removeLeftovers() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        where name.hasPrefix(Self.temporaryPrefix) {
            Self.removeTemporary("\(folder)/\(name)")
        }
    }

    // MARK: Steps

    private nonisolated static func clone(
        _ original: String, to temporary: String, in folder: String
    ) throws(CopyProblem) {
        let newFolders = try createFolder(folder)
        do throws(CopyProblem) {
            // Claude can replace itself while we copy it.
            for _ in 0..<3 {
                guard let before = AppInfo(original) else { throw .originalMissing }
                guard clonefile(before.path, temporary, UInt32(CLONE_NOFOLLOW)) == 0 else {
                    let code = errno
                    guard code == ENOENT, AppInfo(original) == nil else { throw problem(code) }
                    throw .originalMissing
                }
                if AppInfo(original) == before, let copy = AppInfo(temporary), copy.version == before.version {
                    guard hasValidSignature(temporary) else { throw .originalDamaged }
                    return
                }
                removeTemporary(temporary)
            }
            throw .originalChanging
        } catch {
            removeTemporary(temporary)
            for folder in newFolders.reversed() { rmdir(folder) }
            throw error
        }
    }

    /// Returns the folders that didn't exist before.
    private nonisolated static func createFolder(_ folder: String) throws(CopyProblem) -> [String] {
        var missing: [String] = []
        var path = folder
        while !somethingIsAt(path), path != "/" {
            missing.insert(path, at: 0)
            path = (path as NSString).deletingLastPathComponent
        }
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        } catch {
            throw problem(error)
        }
        return missing
    }

    private nonisolated static func removeTemporary(_ path: String) {
        guard (path as NSString).lastPathComponent.hasPrefix(temporaryPrefix) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    /// The same check as `codesign --verify`.
    private nonisolated static func hasValidSignature(_ path: String) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code
        else { return false }
        return SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess
    }

    private nonisolated static func somethingIsAt(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    private nonisolated static func problem(_ error: any Error) -> CopyProblem {
        var next: NSError? = error as NSError
        while let current = next {
            if current.domain == NSPOSIXErrorDomain { return problem(Int32(current.code)) }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return (error as NSError).code == NSFileWriteNoPermissionError
            ? .notAllowed : .failed(Int32(truncatingIfNeeded: (error as NSError).code))
    }

    private nonisolated static func problem(_ code: Int32) -> CopyProblem {
        switch code {
        case ENOTSUP, EXDEV: .diskCannotClone
        case ENOSPC, EDQUOT: .diskFull
        case EPERM: .notAllowed
        case EACCES, EROFS: .folderNotWritable
        case EEXIST: .nameTaken
        default: .failed(code)
        }
    }

    /// The account's name without the characters that a file name can't have.
    static func fileName(_ name: String) -> String {
        let plain = name.map { character in
            character == "/" || character == ":" || character.unicodeScalars.contains { $0.properties.generalCategory == .control }
                ? "-" : character
        }
        var result = ""
        // A file name has at most 255 bytes, and one emoji can need more than 20.
        for character in plain where result.utf8.count + character.utf8.count <= 120 { result.append(character) }
        let trimmed = result.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Account" : trimmed
    }
}

extension AppCatalog {
    var copiesFolder: String { home + "/" + AppCopies.folderName }

    /// Whether the path is an app in our own folder of copies. A copy of another tool is somewhere else.
    func isOwnCopy(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        // The last part isn't resolved, so a link in our folder to an app elsewhere isn't ours.
        var info = stat()
        let isLink = lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
        return url.pathExtension == "app" && !url.lastPathComponent.hasPrefix(".") && !isLink
            && FolderKey(url.deletingLastPathComponent().path) == FolderKey(copiesFolder)
    }
}

/// What an app's Info.plist says, read again each time. `Bundle` keeps old values.
struct AppInfo: Equatable, Sendable {
    let path: String
    let bundleID: String
    let version: AppVersion
    private let file: UInt64

    init?(_ path: String) {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        self.path = String(cString: resolved)
        var info = stat()
        let plist = self.path + "/Contents/Info.plist"
        guard lstat(self.path, &info) == 0, let data = FileManager.default.contents(atPath: plist),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = values["CFBundleIdentifier"] as? String
        else { return nil }
        file = UInt64(info.st_ino)
        self.bundleID = bundleID
        version = AppVersion(
            short: values["CFBundleShortVersionString"] as? String ?? "", build: values["CFBundleVersion"] as? String ?? "")
    }
}

/// Compares the numbers in a version, so that 1.10 is newer than 1.9.
struct AppVersion: Comparable, Sendable {
    let short: String
    let build: String

    static func < (left: AppVersion, right: AppVersion) -> Bool {
        switch left.short.compare(right.short, options: .numeric) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: left.build.compare(right.build, options: .numeric) == .orderedAscending
        }
    }
}
