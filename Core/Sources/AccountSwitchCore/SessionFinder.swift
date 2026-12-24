import Foundation
import os

/// How the code folder of an account shows which sessions it has.
public enum SessionStore: Hashable, Sendable {
    /// Claude Code lists its running sessions in `<folder>/<pid>.json`.
    case runningProcesses(folder: String)
    /// Codex keeps each chat, also a closed one, in a file whose name ends with the ID, such as
    /// `sessions/2026/12/24/rollout-2026-12-24T10-00-00-<ID>.jsonl`. The files can be compressed.
    case fileNames(folders: [String], prefix: String)
}

/// How a link names a session, and where the session's file has the same ID.
public struct SessionPattern: Hashable, Sendable {
    public enum Place: Hashable, Sendable {
        /// The only path part after `path`.
        case path
        case query(String)
    }

    public enum Form: Hashable, Sendable {
        case plain
        /// Letter case doesn't matter in a UUID.
        case uuid
    }

    public let host: String
    public let path: String
    public let place: Place
    /// The field in the session's file. Empty when the file's name has the ID.
    public let field: String
    /// The same ID can have different prefixes in the link and in the file. Empty when it can't.
    public let prefixes: [String]
    public let form: Form

    public init(
        host: String, path: String = "", place: Place, field: String = "", prefixes: [String] = [], form: Form = .plain
    ) {
        self.host = host
        self.path = path
        self.place = place
        self.field = field
        self.prefixes = prefixes
        self.form = form
    }

    /// The ID without its prefix. Nil when it isn't a plain ID.
    func normalized(_ id: String) -> String? {
        var id = id
        if !prefixes.isEmpty {
            guard let prefix = prefixes.first(where: id.hasPrefix) else { return nil }
            id = String(id.dropFirst(prefix.count))
        }
        if form == .uuid { return id.utf8.count == 36 ? UUID(uuidString: id)?.uuidString.lowercased() : nil }
        let isPlain = id.utf8.allSatisfy { $0.isASCIILetter || $0.isASCIIDigit || "-_".utf8.contains($0) }
        return isPlain && (1...128).contains(id.utf8.count) ? id : nil
    }
}

/// The session that a link names. Printing it doesn't show the ID.
public struct SessionReference: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    let id: String
    let pattern: SessionPattern
    /// Where the account's code folder has the session files.
    let store: SessionStore

    public var description: String { "a session" }
    public var customMirror: Mirror { Mirror(self, children: ["redacted": description]) }
}

extension SupportedApp {
    /// Nil when the link doesn't plainly name one session.
    func session(in link: RawLink) -> SessionReference? {
        guard kind(of: link).group == .sessions else { return nil }
        let parts = link.parts
        for pattern in sessionPatterns where parts.authority == pattern.host {
            let id: String
            switch pattern.place {
            case .path:
                guard parts.path.hasPrefix(pattern.path + "/") else { continue }
                id = String(parts.path.dropFirst(pattern.path.count + 1))
            case .query(let name):
                guard parts.path == pattern.path || parts.path == pattern.path + "/" else { continue }
                let entries = parts.query.split(separator: "&")
                let values = entries.filter { $0.hasPrefix(name + "=") }
                // An encoded name could be a second entry for the session.
                guard values.count == 1, !entries.contains(where: { $0.prefix { $0 != "=" }.contains("%") })
                else { return nil }
                id = String(values[0].dropFirst(name.count + 1))
            }
            return pattern.normalized(id).map { SessionReference(id: $0, pattern: pattern, store: sessionStore) }
        }
        return nil
    }
}

/// Finds the accounts that have a session.
public protocol SessionFinding: Sendable {
    /// Empty when no account has it, and also when we can't be sure.
    func accounts(with session: SessionReference, among accounts: [Account]) async -> Set<AccountID>
}

/// Looks for the session's file in each code folder. The formats aren't documented, so every file is
/// treated as untrusted.
public struct SessionFolders: SessionFinding {
    static let maximumFileSize = 64 * 1024
    static let maximumEntries = 4096
    /// For the chats of Codex, which are never cleaned up. Only their names are read.
    static let maximumNames = 200_000
    /// The folders of the year, the month and the day.
    static let maximumDepth = 3

    /// When a running process started, in microseconds since 1970. Nil when it isn't running.
    let startTime: @Sendable (Int32) -> Int64?
    let limit: Duration

    public init(
        limit: Duration = .seconds(1),
        startTime: @escaping @Sendable (Int32) -> Int64? = { ProcessDetails.startTime(of: $0) }
    ) {
        self.limit = limit
        self.startTime = startTime
    }

    public func accounts(with session: SessionReference, among accounts: [Account]) async -> Set<AccountID> {
        await withCheckedContinuation { continuation in
            let waiting = OSAllocatedUnfairLock<CheckedContinuation<Set<AccountID>, Never>?>(initialState: continuation)
            @Sendable func finish(_ result: Set<AccountID>) {
                let continuation = waiting.withLock { waiting in
                    defer { waiting = nil }
                    return waiting
                }
                continuation?.resume(returning: result)
            }
            let end = ContinuousClock.now + limit
            // A folder on a disk that doesn't answer can block the search, so the time limit runs
            // beside it.
            DispatchQueue.global(qos: .userInitiated).async { finish(search(session, accounts, until: end)) }
            let seconds = Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds) { finish([]) }
        }
    }

    private func search(
        _ session: SessionReference, _ accounts: [Account], until end: ContinuousClock.Instant
    ) -> Set<AccountID> {
        var found = Set<AccountID>()
        for account in accounts {
            func path(_ folder: String) -> String {
                URL(fileURLWithPath: account.codeFolder, isDirectory: true)
                    .appendingPathComponent(folder, isDirectory: true).path
            }
            let answer: Bool?
            switch session.store {
            case .runningProcesses(let folder):
                answer = contains(session, folder: path(folder), until: end)
            case .fileNames(let folders, let prefix):
                answer = containsFile(of: session, prefix: prefix, folders: folders.map(path), until: end)
            }
            // Without a complete answer from every account, one match doesn't prove anything.
            guard let has = answer else { return [] }
            if has { found.insert(account.id) }
        }
        return found
    }

    /// Nil when the folders can't be searched completely. Reads no file.
    private func containsFile(
        of session: SessionReference, prefix: String, folders: [String], until end: ContinuousClock.Instant
    ) -> Bool? {
        let endings = [".jsonl", ".jsonl.zst"].map { "-\(session.id)\($0)" }
        var waiting = folders.map { (path: $0, depth: 0) }
        var entries = 0
        while let (path, depth) = waiting.popLast() {
            // A folder that is a symbolic link could lead anywhere, also into another account.
            let file = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard file >= 0, let directory = fdopendir(file) else {
                if file >= 0 { close(file) } else if errno == ENOENT { continue }
                return nil
            }
            defer { closedir(directory) }
            while let entry = readdir(directory) {
                entries += 1
                guard entries <= Self.maximumNames, ContinuousClock.now < end else { return nil }
                let name = Self.name(of: entry)
                guard name != ".", name != ".." else { continue }
                switch Int32(entry.pointee.d_type) {
                case DT_DIR where depth < Self.maximumDepth: waiting.append((path + "/" + name, depth + 1))
                case DT_REG where name.hasPrefix(prefix) && endings.contains(where: name.hasSuffix): return true
                default: continue
                }
            }
        }
        return false
    }

    private static func name(of entry: UnsafeMutablePointer<dirent>) -> String {
        withUnsafePointer(to: entry.pointee.d_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
        }
    }

    /// Nil when the folder can't be searched completely.
    private func contains(_ session: SessionReference, folder: String, until end: ContinuousClock.Instant) -> Bool? {
        guard let directory = opendir(folder) else { return errno == ENOENT ? false : nil }
        defer { closedir(directory) }
        var entries = 0
        while let entry = readdir(directory) {
            entries += 1
            guard entries <= Self.maximumEntries, ContinuousClock.now < end else { return nil }
            let name = Self.name(of: entry)
            guard let pid = Self.processID(fileName: name),
                  let file = Self.read(folder + "/" + name),
                  let id = Self.value(of: session.pattern.field, in: file.content),
                  let plain = session.pattern.normalized(id), plain == session.id,
                  let started = startTime(pid),
                  // A process that started after the last change has reused the process ID.
                  started <= file.changed + 1_000_000
            else { continue }
            return true
        }
        return false
    }

    static func processID(fileName: String) -> Int32? {
        let suffix = ".json"
        guard fileName.hasSuffix(suffix) else { return nil }
        let digits = fileName.dropLast(suffix.count)
        guard let pid = Int32(digits), pid > 0, String(pid) == digits else { return nil }
        return pid
    }

    /// Nil for anything but a small regular file. `changed` is in microseconds since 1970.
    private static func read(_ path: String) -> (content: Data, changed: Int64)? {
        // Without `O_NONBLOCK`, opening a pipe would wait for a writer.
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (1...off_t(maximumFileSize)).contains(info.st_size)
        else { return nil }
        // The file can grow while we read it.
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        guard let content = try? handle.read(upToCount: maximumFileSize + 1), content.count <= maximumFileSize
        else { return nil }
        let time = info.st_mtimespec
        return (content, Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_nsec) / 1000)
    }

    private static func value(of field: String, in data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?[field] as? String
    }
}
