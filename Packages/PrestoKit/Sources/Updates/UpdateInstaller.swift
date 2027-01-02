import Darwin
import Foundation
import Security

/// A new app, unzipped and checked, on the same disk as the installed one and ready to take its place.
public struct StagedUpdate: Sendable {
    let app: URL
    let folder: URL
    let version: AppVersion
}

/// Puts a new version where the old one is.
///
/// The order is what keeps the app safe: everything that can go wrong happens in a folder of its own, and the installed
/// app is only touched by one system call that exchanges both, which either happens whole or does not happen.
public struct UpdateInstaller: Sendable {
    private let app: InstalledApp

    public init(app: InstalledApp) { self.app = app }

    /// Whether the app can be replaced where it is. Better known before downloading anything.
    public func checkPlace() throws {
        // Not in Apple's headers as a question, but the folder name has been the same since macOS Sierra. If it changed, the
        // read-only disk below would still stop it.
        if app.bundle.pathComponents.contains("AppTranslocation") { throw UpdateError.translocated }
        let folder = app.bundle.deletingLastPathComponent()
        var volume = statfs()
        guard statfs(app.bundle.path, &volume) == 0, volume.f_flags & UInt32(MNT_RDONLY) == 0 else { throw UpdateError.notWritable }
        // To exchange two folders you need to be able to write in the one that holds them and in the folders themselves.
        guard access(folder.path, W_OK) == 0, access(app.bundle.path, W_OK) == 0 else { throw UpdateError.notWritable }
        guard (try? app.bundle.resourceValues(forKeys: [.volumeSupportsSwapRenamingKey]))?.volumeSupportsSwapRenaming == true else { throw UpdateError.swapFailed(code: ENOTSUP) }
        try checkNobodyElseHasItOpen()
    }

    /// Another process of this same app, in this session or in another user's, would go on reading from a folder that has been deleted.
    private func checkNobodyElseHasItOpen() throws {
        guard let folder = realpath(app.bundle.path, nil) else { throw UpdateError.notWritable }
        defer { free(folder) }
        let inside = String(cString: folder) + "/"
        // With room for the ones that start meanwhile.
        var processes = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = Int(proc_listallpids(&processes, Int32(processes.count * MemoryLayout<pid_t>.stride)))
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for process in processes.prefix(max(0, count)) where process != getpid() {
            guard proc_pidpath(process, &path, UInt32(path.count)) > 0 else { continue }
            if String(cString: path).hasPrefix(inside) { throw UpdateError.openElsewhere }
        }
    }

    /// Unzips and checks the new app. The installed one is not touched.
    @concurrent
    public func stage(_ archive: URL, _ update: AvailableUpdate) async throws -> StagedUpdate {
        try checkPlace()
        // Again, although it was checked when it was downloaded: days may have passed.
        guard UpdateClient.isWhole(archive, update.manifest) else { throw UpdateError.damagedDownload }
        let files = FileManager.default, folder: URL
        // On the same disk as the app, which the exchange needs, and out of sight. The system empties it if Presto cannot.
        do { folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app.bundle, create: true) } catch { throw Self.diskError(error) }
        do {
            let contents = folder.appending(component: "new", directoryHint: .isDirectory)
            try await Self.unzip(archive, into: contents)
            let new = try Self.onlyApp(in: contents)
            try Self.check(new, update.manifest, replacing: app)
            Self.flush(new)
            return StagedUpdate(app: new, folder: folder, version: update.version)
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    /// Exchanges the two apps. What was installed ends up in the folder of the new one.
    public func swap(_ staged: StagedUpdate) throws {
        // If the user has replaced the app by hand while it was open, theirs wins.
        guard Self.version(of: app.bundle) == app.version else { throw UpdateError.replacedMeanwhile }
        try checkNobodyElseHasItOpen()
        // With its old date, Launch Services can keep showing the previous version and icon.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: staged.app.path)
        try exchange(staged)
        guard Self.version(of: app.bundle) == staged.version else {
            try exchange(staged)
            throw UpdateError.badContents
        }
    }

    private func exchange(_ staged: StagedUpdate) throws {
        guard renamex_np(staged.app.path, app.bundle.path, UInt32(RENAME_SWAP)) == 0 else {
            let code = errno
            throw [EACCES, EPERM, EROFS].contains(code) ? UpdateError.notWritable : .swapFailed(code: code)
        }
    }

    /// Deletes what is left over: the new app if it was not installed, the old one if it was.
    public func discard(_ staged: StagedUpdate) { try? FileManager.default.removeItem(at: staged.folder) }

    /// Opens the app again as soon as this process is gone, and not before: two at once would share the database and the player.
    public func reopenAfterExit() throws {
        let waiter = Process()
        waiter.executableURL = URL(filePath: "/bin/sh")
        // The path goes as an argument, never inside the script.
        // With `-n`: Launch Services takes a moment to notice that an app has ended, and until then `open` would bring the dead one to the
        // front, and nothing would open.
        waiter.arguments = ["-c", #"while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open -n "$2""#, "presto-reopen", String(getpid()), app.bundle.path]
        waiter.environment = [:]
        (waiter.standardInput, waiter.standardOutput, waiter.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        do { try waiter.run() } catch { throw UpdateError.toolFailed("sh") }
    }

    // MARK: - Checks

    private static func unzip(_ archive: URL, into folder: URL) async throws {
        let tool = Process()
        tool.executableURL = URL(filePath: "/usr/bin/ditto")
        tool.arguments = ["-x", "-k", archive.path, folder.path]
        tool.environment = [:]
        (tool.standardInput, tool.standardOutput, tool.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                tool.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do { try tool.run() } catch {
                    tool.terminationHandler = nil
                    continuation.resume(throwing: UpdateError.toolFailed("ditto"))
                }
            }
        } onCancel: {
            if tool.isRunning { tool.terminate() }
        }
        try Task.checkCancellation()
        guard status == 0 else {
            throw isAlmostFull(folder.deletingLastPathComponent()) ? UpdateError.noSpace : .toolFailed("ditto")
        }
    }

    static func isAlmostFull(_ folder: URL) -> Bool {
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        return free.map { $0 < 50 << 20 } == true
    }

    private static func onlyApp(in folder: URL) throws -> URL {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? []
        guard found.count == 1, let app = found.first, app.pathExtension == "app",
              (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { throw UpdateError.badContents }
        return app
    }

    /// Read from the file each time: `Bundle` remembers what it read from a path, and here another app appears in it.
    private static func info(of app: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    static func version(of app: URL) -> AppVersion? { (info(of: app)?["CFBundleShortVersionString"] as? String).flatMap({ AppVersion($0) }) }

    /// Made for the processor this one is running on. The signature is just as good in one that macOS could not open.
    private static func runsHere(_ app: URL) -> Bool {
#if arch(arm64)
        let needed = NSBundleExecutableArchitectureARM64
#else
        let needed = NSBundleExecutableArchitectureX86_64
#endif
        return (CFBundleCopyExecutableArchitecturesForURL(app as CFURL) as? [Int])?.contains(needed) == true
    }

    /// The app is the one announced, newer than the installed one, able to run here and with its own signature intact.
    private static func check(_ new: URL, _ manifest: UpdateManifest, replacing app: InstalledApp) throws {
        guard let info = info(of: new), let version = version(of: new), info["CFBundleIdentifier"] as? String == app.identifier,
              version == AppVersion(manifest.version) else { throw UpdateError.badContents }
        guard version > app.version else { throw UpdateError.notNewer }
        guard runsHere(new) else { throw UpdateError.badContents }
        try UpdateClient.requireSystem(info["LSMinimumSystemVersion"] as? String ?? manifest.minimumSystemVersion)
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        // This signature, with a certificate that Apple does not know, does not say who made the app: the Ed25519 one does. It does say that no file is
        // missing or changed, and macOS does not open an app without it.
        guard SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { throw UpdateError.badContents }
        var details: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &details) == errSecSuccess,
              (details as? [CFString: Any])?[kSecCodeInfoIdentifier] as? String == app.identifier else { throw UpdateError.badContents }
    }

    /// Everything on the disk before the exchange. Otherwise, after a power cut the new app could be in its place with empty files.
    private static func flush(_ app: URL) {
        var last: Int32 = -1
        for case let file as URL in FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) ?? .init() {
            let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW)
            guard descriptor >= 0 else { continue }
            fsync(descriptor)
            if last >= 0 { close(last) }
            last = descriptor
        }
        guard last >= 0 else { return }
        // `fsync` hands it to the disk. This one waits for the disk to have written it, and once is enough for all.
        _ = fcntl(last, F_FULLFSYNC)
        close(last)
    }

    static func diskError(_ error: any Error) -> UpdateError {
        switch (error as? CocoaError)?.code {
        case .fileWriteOutOfSpace: .noSpace
        case .fileWriteNoPermission, .fileWriteVolumeReadOnly: .notWritable
        default: .toolFailed("disk")
        }
    }
}
