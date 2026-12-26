import Foundation

/// A file that is always replaced as a whole, and that only the user can read.
struct PrivateFile {
    let url: URL

    struct WriteError: Error, Equatable {
        let code: Int32
    }

    /// Nil when the file doesn't exist.
    func read() throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func replace(with data: Data, permissions: mode_t = 0o600) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        // The temporary file gets its permissions when it is created, so the content is never
        // readable by others. It is in the same folder because a rename is atomic only within a disk.
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        let file = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, permissions)
        guard file >= 0 else { throw WriteError(code: errno) }
        do {
            let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
            defer { close(file) }
            guard fchmod(file, permissions) == 0 else { throw WriteError(code: errno) }
            try handle.write(contentsOf: data)
            guard fsync(file) == 0 else { throw WriteError(code: errno) }
            guard rename(temporary.path, url.path) == 0 else { throw WriteError(code: errno) }
        } catch {
            unlink(temporary.path)
            throw error
        }
    }
}
