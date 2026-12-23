import Foundation

/// A process, told apart from a later one that gets the same process ID.
public struct ProcessIdentity: Hashable, Sendable {
    public let pid: Int32
    /// Microseconds since 1970.
    public let started: Int64

    public init(pid: Int32, started: Int64) {
        self.pid = pid
        self.started = started
    }
}

/// How a process was started.
public struct ProcessDetails: Equatable, Sendable {
    public var identity: ProcessIdentity
    public var executable: String
    /// Without the program's own name.
    public var arguments: [String]
    /// Nil when macOS doesn't show it.
    public var environment: [String: String]?

    public init(
        identity: ProcessIdentity, executable: String, arguments: [String], environment: [String: String]?
    ) {
        self.identity = identity
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
    }
}

extension ProcessDetails {
    /// Reads a running process. Nil when it has stopped, or when macOS refuses.
    public static func read(pid: Int32) -> ProcessDetails? {
        guard let started = startTime(of: pid), let bytes = argumentBytes(of: pid),
              let content = parse(bytes),
              // The process ID could have been reused between the two calls.
              startTime(of: pid) == started
        else { return nil }
        return ProcessDetails(
            identity: ProcessIdentity(pid: pid, started: started), executable: content.executable,
            arguments: content.arguments, environment: content.environment)
    }

    struct Content: Equatable {
        var executable: String
        var arguments: [String]
        var environment: [String: String]?
    }

    /// Parses the answer of `KERN_PROCARGS2`: the number of arguments, the program's path, zeros,
    /// the arguments, the environment, an empty string, and strings that macOS adds.
    static func parse(_ bytes: [UInt8]) -> Content? {
        guard bytes.count > 4 else { return nil }
        let count = bytes[..<4].reversed().reduce(0) { $0 << 8 | Int($1) }
        var rest = bytes[4...]

        func next() -> String?? {
            guard let end = rest.firstIndex(of: 0) else { return .none }
            defer { rest = rest[(end + 1)...] }
            return .some(String(bytes: rest[..<end], encoding: .utf8))
        }

        guard count > 0, case .some(.some(let executable)) = next(), !executable.isEmpty else { return nil }
        rest = rest.drop { $0 == 0 }

        var arguments: [String] = []
        for _ in 0..<count {
            guard case .some(.some(let argument)) = next() else { return nil }
            arguments.append(argument)
        }

        // macOS leaves the environment out for its own programs. A process that really has none is
        // so unusual that we treat it the same way.
        var environment: [String: String]? = [:]
        while case .some(let entry) = next(), entry != "" {
            guard let entry, let equals = entry.firstIndex(of: "=") else {
                environment = nil
                break
            }
            let name = String(entry[..<equals])
            // `getenv` returns the first of several entries with the same name.
            if environment?[name] == nil { environment?[name] = String(entry[entry.index(after: equals)...]) }
        }
        if environment?.isEmpty == true { environment = nil }
        return Content(executable: executable, arguments: Array(arguments.dropFirst()), environment: environment)
    }

    /// Microseconds since 1970. Nil when no such process runs.
    public static func startTime(of pid: Int32) -> Int64? {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, UInt32(query.count), &info, &size, nil, 0) == 0, size > 0,
              info.kp_proc.p_pid == pid
        else { return nil }
        let start = info.kp_proc.p_starttime
        return Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec)
    }

    private static func argumentBytes(of pid: Int32) -> [UInt8]? {
        var limitQuery = [CTL_KERN, KERN_ARGMAX]
        var limit: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctl(&limitQuery, 2, &limit, &size, nil, 0) == 0, limit > 0 else { return nil }

        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var bytes = [UInt8](repeating: 0, count: Int(limit))
        size = bytes.count
        guard sysctl(&query, UInt32(query.count), &bytes, &size, nil, 0) == 0 else { return nil }
        return Array(bytes[..<min(size, bytes.count)])
    }
}
