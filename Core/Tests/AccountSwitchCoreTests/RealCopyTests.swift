import AppKit
import CopyIcons
import Foundation
import Testing
@testable import AccountSwitchCore

/// Copies with real files in a temporary home folder, from a small signed app.
@MainActor
struct RealCopyTests {
    let home: TemporaryFolder
    var app = SupportedApp.claude
    let original: String

    init() throws {
        home = try TemporaryFolder()
        original = home.url.path + "/Original/Claude.app"
        app.bundleID = "com.example.stand-in"
        app.originalPaths = [original]
        try Self.build(at: original, version: "1.9.0")
    }

    private var copies: AppCopies { copies() }

    private func copies(
        home: String? = nil, setIcon: @escaping AppCopies.IconSetter = IconPainter.set(_:original:copy:)
    ) -> AppCopies {
        let trash = self.home.url.appending(path: "Trash")
        return AppCopies(
            catalog: AppCatalog(apps: [app], home: home ?? self.home.url.path), setIcon: setIcon,
            trash: { try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: $0, to: trash.appending(path: $0.lastPathComponent)) })
    }

    /// A small program of macOS in an app of our own, signed ad hoc. It never runs.
    private static func build(at path: String, version: String, bundleID: String = "com.example.stand-in") throws {
        let files = FileManager.default
        try? files.removeItem(atPath: path)
        try files.createDirectory(atPath: path + "/Contents/MacOS", withIntermediateDirectories: true)
        try files.createDirectory(atPath: path + "/Contents/Resources", withIntermediateDirectories: true)
        try files.copyItem(atPath: "/usr/bin/true", toPath: path + "/Contents/MacOS/Claude")
        try Data("content".utf8).write(to: URL(filePath: path + "/Contents/Resources/file"))
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleID, "CFBundleExecutable": "Claude", "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version, "CFBundleVersion": version,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: URL(filePath: path + "/Contents/Info.plist"))
        try #require(run("/usr/bin/codesign", "--force", "--sign", "-", path) == 0)
    }

    @discardableResult
    private static func run(_ program: String, _ arguments: String...) -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func isSigned(_ path: String) -> Bool { Self.run("/usr/bin/codesign", "--verify", path) == 0 }
    private func names(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }

    /// Every file and its content, so that a change inside `Contents` is found.
    private func contents(_ path: String) -> [String: Data] {
        var result: [String: Data] = [:]
        for case let name as String in FileManager.default.enumerator(atPath: path + "/Contents") ?? .init() {
            result[name] = FileManager.default.contents(atPath: "\(path)/Contents/\(name)") ?? Data()
        }
        return result
    }

    private let icon = CopyIcon(color: .green, letter: "W")

    private func newCopy(_ name: String = "Work") async throws -> String {
        let copies = copies
        let path = copies.freePath(for: name, app: app)
        try copies.install(await copies.prepare(app, icon: icon), at: path)
        return path
    }

    @Test func copyIsSignedHasAnIconAndIsUnchangedInside() async throws {
        let path = try await newCopy()
        #expect(path == "\(home.url.path)/Applications/AI Account Switch/Claude Work.app")
        #expect(isSigned(path))
        #expect(contents(path) == contents(original))
        #expect(names(path) == ["Contents", "Icon\r"])
        #expect(names(copies.folder) == ["Claude Work.app"])
        #expect(copies.isOurs(path) && copies.exists(path) && copies.hasIcon(path))
        #expect(names(original) == ["Contents"])
        // Finder shows our icon, and not the one of the original.
        let shown = try #require(NSWorkspace.shared.icon(forFile: path).tiffRepresentation)
        #expect(shown != NSWorkspace.shared.icon(forFile: original).tiffRepresentation)
        // Another color later, on the finished copy.
        #expect(copies.setIcon(CopyIcon(color: .pink, letter: "🚀"), of: path, app: app))
        #expect(isSigned(path))
    }

    @Test func newerOriginalReplacesTheCopyInOneStep() async throws {
        let path = try await newCopy()
        #expect(!copies.isOriginalNewer(than: path, app: app))
        try Self.build(at: original, version: "1.10.0")
        #expect(copies.isOriginalNewer(than: path, app: app))
        let prepared = try await copies.prepare(app, icon: icon)
        #expect(AppInfo(path)?.version.short == "1.9.0")
        try copies.install(prepared, at: path)
        #expect(AppInfo(path)?.version.short == "1.10.0")
        #expect(isSigned(path) && copies.hasIcon(path))
        #expect(names(copies.folder) == ["Claude Work.app"])
        // A copy that updated itself is newer than the original.
        try Self.build(at: original, version: "1.2")
        #expect(!copies.isOriginalNewer(than: path, app: app))
    }

    @Test func failureLeavesTheOldCopy() async throws {
        let path = try await newCopy()
        try Self.build(at: original, version: "2")
        let prepared = try await copies.prepare(app, icon: icon)
        chmod(copies.folder, 0o500)
        #expect(throws: CopyProblem.folderNotWritable) { try copies.install(prepared, at: path) }
        chmod(copies.folder, 0o700)
        copies.discard(prepared)
        #expect(AppInfo(path)?.version.short == "1.9.0")
        #expect(isSigned(path))
        #expect(names(copies.folder) == ["Claude Work.app"])
    }

    @Test func missingOrDamagedOriginalLeavesNothing() async throws {
        try Data("changed".utf8).write(to: URL(filePath: original + "/Contents/Resources/file"))
        await #expect(throws: CopyProblem.originalDamaged) { _ = try await copies.prepare(app, icon: icon) }
        try Self.build(at: original, version: "1", bundleID: "com.example.another")
        await #expect(throws: CopyProblem.originalMissing) { _ = try await copies.prepare(app, icon: icon) }
        try FileManager.default.removeItem(atPath: original)
        await #expect(throws: CopyProblem.originalMissing) { _ = try await copies.prepare(app, icon: icon) }
        #expect(names(home.url.path) == ["Original"])
    }

    /// Somebody replaces the original all the time. The result is a complete copy or a clear failure.
    @Test func originalReplacedDuringTheCopy() async throws {
        let original = original
        let other = home.url.path + "/Original/Next.app"
        try Self.build(at: other, version: "3")
        let replacing = Task.detached {
            while !Task.isCancelled {
                renamex_np(other, original, UInt32(RENAME_SWAP))
                try? await Task.sleep(for: .microseconds(200))
            }
        }
        for _ in 0..<20 {
            do throws(CopyProblem) {
                let copy = try await copies.prepare(app, icon: icon)
                #expect(isSigned(copy.path))
                copies.discard(copy)
            } catch {
                #expect(error == .originalChanging)
            }
        }
        replacing.cancel()
        await replacing.value
        #expect(names(copies.folder).isEmpty)
    }

    /// Each check of a signature waits for other threads. When the checks held all the threads of
    /// Swift's tasks, none of them could finish.
    @Test func manyCopiesAtOnceAreAllMade() async throws {
        let copies = copies, app = app, icon = icon
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        try await withThrowingTaskGroup { group in
            for _ in 0..<count { group.addTask { try await copies.prepare(app, icon: icon) } }
            for try await copy in group { copies.discard(copy) }
        }
        #expect(names(copies.folder).isEmpty)
    }

    @Test func refusedIconStillGivesACopy() async throws {
        let copies = copies(setIcon: { _, _, _ in false })
        let prepared = try await copies.prepare(app, icon: icon)
        #expect(!prepared.hasIcon && isSigned(prepared.path))
        copies.discard(prepared)
        #expect(names(copies.folder).isEmpty)
    }

    @Test(arguments: ["a/b:c", "💼👩‍👩‍👧‍👦", String(repeating: "👩‍👩‍👧‍👦", count: 40), "..", " . ", "Ação"])
    func strangeNamesGiveFilesInOurFolder(_ name: String) async throws {
        let first = try await newCopy(name), second = try await newCopy(name)
        #expect(first != second)
        #expect(copies.isOurs(first) && copies.isOurs(second))
        #expect(names(copies.folder).count == 2)
    }

    @Test func onlyAppsInOurFolderAreOurs() async throws {
        let path = try await newCopy()
        let link = copies.folder + "/Claude Link.app"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: original)
        for other in [link, original, copies.folder, copies.folder + "/deeper/Claude.app", copies.folder + "/../Claude.app",
                      path + "/Contents/Other.app", copies.folder + "/.new-1.app", "", "/"] {
            #expect(!copies.isOurs(other), "\(other)")
            #expect(throws: CopyProblem.notOurs) { try copies.moveToTrash(other) }
            #expect(!copies.setIcon(icon, of: other, app: app))
        }
        #expect(names(original) == ["Contents"])
        // Something else took the name of a copy.
        let folder = copies.folder + "/Claude Mine.app"
        try FileManager.default.createDirectory(atPath: folder + "/keep", withIntermediateDirectories: true)
        let prepared = try await copies.prepare(app, icon: icon)
        #expect(throws: CopyProblem.nameTaken) { try copies.install(prepared, at: folder) }
        #expect(names(folder) == ["keep"])
        copies.discard(prepared)
    }

    @Test func trashGetsTheWholeCopy() async throws {
        let path = try await newCopy()
        try copies.moveToTrash(path)
        #expect(names(copies.folder).isEmpty)
        #expect(isSigned(home.url.path + "/Trash/Claude Work.app"))
        // It was deleted by hand.
        try copies.moveToTrash(path)
    }

    @Test func leftoversAreDeletedAtTheNextStart() async throws {
        _ = try await newCopy()
        _ = try await copies.prepare(app, icon: icon)
        #expect(names(copies.folder).count == 2)
        copies.removeLeftovers()
        #expect(names(copies.folder) == ["Claude Work.app"])
    }

    @Test func diskThatIsNotAPFSGivesAClearMessage() async throws {
        let image = home.url.path + "/disk.dmg", disk = home.url.path + "/Disk"
        try #require(Self.run("/usr/bin/hdiutil", "create", "-size", "24m", "-fs", "HFS+", "-volname", "Test", image) == 0)
        try #require(Self.run(
            "/usr/bin/hdiutil", "attach", image, "-nobrowse", "-noautoopen", "-mountpoint", disk) == 0)
        defer { Self.run("/usr/bin/hdiutil", "detach", "-force", disk) }

        // The home folder is on this disk, and the original isn't.
        let copies = copies(home: disk)
        await #expect(throws: CopyProblem.diskCannotClone) { _ = try await copies.prepare(app, icon: icon) }
        #expect(!names(disk).contains("Applications"))

        // Both are on this disk.
        var local = self
        local.app.originalPaths = [disk + "/Claude.app"]
        try Self.build(at: disk + "/Claude.app", version: "1")
        let localCopies = local.copies(home: disk)
        await #expect(throws: CopyProblem.diskCannotClone) { _ = try await localCopies.prepare(local.app, icon: icon) }
        #expect(!names(disk).contains("Applications"))

        // The Trash of this disk, so that the test doesn't fill the user's own.
        let system = AppCopies(catalog: AppCatalog(apps: [app], home: disk), setIcon: { _, _, _ in true })
        let path = system.folder + "/Claude Work.app"
        try Self.build(at: path, version: "1")
        try system.moveToTrash(path)
        #expect(names(system.folder).isEmpty)
        #expect(names("\(disk)/.Trashes/\(getuid())").contains("Claude Work.app"))
        #expect(CopyProblem.diskCannotClone.explanation(app: "Claude", account: "Work").contains("APFS"))
    }

    @Test func iconsAreDrawnInEachSize() throws {
        let original = NSWorkspace.shared.icon(for: .application)
        let first = IconPainter.image(icon, on: original), second = IconPainter.image(CopyIcon(color: .pink, letter: "W"), on: original)
        #expect(first.representations.map(\.pixelsWide) == [16, 32, 64, 128, 256, 512, 1024])
        #expect(first.tiffRepresentation != second.tiffRepresentation)
    }

    /// A dark or a light icon with a symbol in its middle gets the color, and its symbol becomes white.
    @Test(arguments: [(NSColor.orange, NSColor.white), (.white, .black)])
    func backgroundOfAnIconGetsTheColor(background: NSColor, symbol: NSColor) throws {
        let original = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { _ in
            background.setFill()
            NSRect(x: 50, y: 50, width: 412, height: 412).fill()
            symbol.setFill()
            NSRect(x: 206, y: 206, width: 100, height: 100).fill()
            return true
        }
        let image = IconPainter.image(CopyIcon(color: .blue, letter: "W"), on: original)
        for case let bitmap as NSBitmapImageRep in image.representations where bitmap.pixelsWide >= 64 {
            func color(_ x: Double, _ y: Double) throws -> NSColor {
                try #require(bitmap.colorAt(x: Int(x * Double(bitmap.pixelsWide)), y: Int(y * Double(bitmap.pixelsWide))))
            }
            let corner = try color(0.2, 0.2), middle = try color(0.45, 0.45)
            #expect(corner.blueComponent > 0.7 && corner.redComponent < 0.3)
            #expect(min(middle.redComponent, middle.greenComponent, middle.blueComponent) > 0.95)
            #expect(try color(0.02, 0.02).alphaComponent == 0)
        }
    }

    @Test func badgeKeepsTheColorsOfTheOriginal() throws {
        let original = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { area in
            NSColor.red.setFill()
            area.fill()
            return true
        }
        let image = IconPainter.badged(CopyIcon(color: .blue, letter: "W"), on: original, size: 26)
        #expect(image.representations.map(\.pixelsWide) == [26, 52])
        #expect(image.representations.allSatisfy { $0.size == NSSize(width: 26, height: 26) })
        let bitmap = try #require(image.representations.last as? NSBitmapImageRep)
        #expect(try #require(bitmap.colorAt(x: 5, y: 5)).redComponent > 0.9)
        #expect(try #require(bitmap.colorAt(x: 32, y: 39)).redComponent < 0.9)
    }
}
