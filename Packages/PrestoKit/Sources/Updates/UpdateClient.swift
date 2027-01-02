import Foundation

/// A newer version, already checked against the key in the app.
public struct AvailableUpdate: Equatable, Sendable {
    public let manifest: UpdateManifest
    public let version: AppVersion
    let tag: String
}

/// Looks for updates and downloads them. Nothing here touches the installed app.
public struct UpdateClient: Sendable {
    private let app: InstalledApp
    private let source: UpdateSource

    public init(app: InstalledApp, source: UpdateSource = .presto) { (self.app, self.source) = (app, source) }

    /// One for each time, since there is one a day at most and a session keeps memory while it exists.
    private static func makeSession() -> URLSession {
        // No cookies and no cache on disk, and the same headers for everyone: GitHub does not learn the version of
        // Presto or of macOS, nor the languages of the Mac, which are what the system sends by default.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": "Presto", "Accept-Language": "en"]
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 15 * 60
        return URLSession(configuration: configuration)
    }

    private struct Release: Decodable {
        struct Asset: Decodable { var name: String }
        var tag_name: String
        var draft: Bool?
        var assets: [Asset]
    }

    /// As many as are asked for in the list. Whoever answers could send a longer one.
    private static let candidateLimit = 10

    /// The newest version that is newer than this one, signed with the key in this app and able to run on this Mac.
    ///
    /// The newest of all may not be: it can be signed with a later key, which only a version in between brings, or need another macOS.
    /// On most days it is a single request. A release counts only if it has the signed file, so leaving that file out is
    /// how to publish something without offering it to everyone.
    @concurrent
    public func check() async throws -> AvailableUpdate? {
        guard let key = app.key else { throw UpdateError.noKey }
        let session = Self.makeSession()
        defer { session.finishTasksAndInvalidate() }
        let answer = try await data(source.releases, limit: 4 << 20, in: session)
        guard let releases = try? JSONDecoder().decode([Release].self, from: answer) else { throw UpdateError.unexpectedAnswer }
        let candidates = releases.compactMap { release -> (version: AppVersion, tag: String)? in
            guard release.draft != true, let version = AppVersion(tag: release.tag_name), version > app.version,
                  release.assets.contains(where: { $0.name == SignedManifest.fileName(version: version.description) }) else { return nil }
            return (version, release.tag_name)
        }.sorted { $0.version > $1.version }.prefix(Self.candidateLimit)

        var reason: UpdateError?
        for candidate in candidates {
            do {
                let file = try await data(source.asset(SignedManifest.fileName(version: candidate.version.description), tag: candidate.tag), limit: Int64(SignedManifest.sizeLimit), in: session)
                let manifest = try SignedManifest.acceptedManifest(in: file, publicKey: key, identifier: app.identifier, version: candidate.version)
                try Self.requireSystem(manifest.minimumSystemVersion)
                return AvailableUpdate(manifest: manifest, version: candidate.version, tag: candidate.tag)
            } catch let error as UpdateError {
                switch error {
                // It is not about this version: the next one would say the same.
                case .unreachable, .rateLimited, .noSpace, .toolFailed: throw error
                default: reason = reason ?? error
                }
            }
        }
        if let reason { throw reason }
        return nil
    }

    /// Leaves the zip in a folder that is only for this, whole and checked. If it is already there, from an earlier attempt, nothing is downloaded.
    @concurrent
    public func download(_ update: AvailableUpdate, to folder: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let destination = folder.appending(component: update.manifest.archive), files = FileManager.default
        if Self.isWhole(destination, update.manifest) { return destination }

        let length = Int64(update.manifest.length), session = Self.makeSession()
        defer { session.finishTasksAndInvalidate() }
        let (temporary, response) = try await reach {
            try await session.download(for: URLRequest(url: source.asset(update.manifest.archive, tag: update.tag)), delegate: TransferGuard(source: source, limit: length) { progress(min(1, Double($0) / Double(length))) })
        }
        defer { try? files.removeItem(at: temporary) }
        try Self.requireSuccess(response)
        guard Self.isWhole(temporary, update.manifest) else { throw UpdateError.damagedDownload }
        do {
            // With whatever another version left there.
            if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.moveItem(at: temporary, to: destination)
        } catch { throw UpdateInstaller.diskError(error) }
        return destination
    }

    static func isWhole(_ file: URL, _ manifest: UpdateManifest) -> Bool {
        guard let digest = try? FileDigest.sha256(of: file) else { return false }
        return digest.length == manifest.length && digest.hex == manifest.sha256.lowercased()
    }

    static func requireSystem(_ minimum: String) throws {
        guard let needed = AppVersion(minimum) else { throw UpdateError.wrongUpdate }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        guard let current = AppVersion("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"), current >= needed else { throw UpdateError.needsNewerSystem(minimum) }
    }

    private func data(_ url: URL, limit: Int64, in session: URLSession) async throws -> Data {
        let (data, response) = try await reach { try await session.data(for: URLRequest(url: url), delegate: TransferGuard(source: source, limit: limit)) }
        try Self.requireSuccess(response)
        return data
    }

    private func reach<Answer>(_ request: () async throws -> Answer) async throws -> Answer {
        do { return try await request() } catch {
            if error is CancellationError { throw error }
            // Cancelled by `TransferGuard` for sending more than it should, and not by whoever was waiting.
            if (error as? URLError)?.code == .cancelled { throw Task.isCancelled ? CancellationError() : UpdateError.damagedDownload }
            throw Self.transferError(error, isDiskFull: UpdateInstaller.isAlmostFull(FileManager.default.temporaryDirectory))
        }
    }

    /// A download is written to the disk while it arrives, and a full one is not the network's fault. `URLSession` documents its own codes for
    /// that, but when a write fails halfway what arrives is the bare POSIX error. The network has POSIX errors too.
    static func transferError(_ error: any Error, isDiskFull: Bool) -> UpdateError {
        let code = (error as NSError).code
        if (error as NSError).domain == NSPOSIXErrorDomain {
            if [ENOSPC, EDQUOT].contains(Int32(code)) { return .noSpace }
            return [EIO, EFBIG, EROFS, EACCES, EPERM].contains(Int32(code)) ? .toolFailed("disk") : .unreachable
        }
        return switch (error as? URLError)?.code {
        case .cannotCreateFile, .cannotOpenFile, .cannotWriteToFile, .cannotCloseFile, .cannotMoveFile, .cannotRemoveFile: isDiskFull ? .noSpace : .toolFailed("disk")
        default: .unreachable
        }
    }

    private static func requireSuccess(_ response: URLResponse) throws {
        guard let answer = response as? HTTPURLResponse else { throw UpdateError.unexpectedAnswer }
        switch answer.statusCode {
        case 200: return
        case 403, 429:
            func seconds(_ header: String) -> Double? { answer.value(forHTTPHeaderField: header).flatMap(Double.init) }
            if let wait = seconds("Retry-After") { throw UpdateError.rateLimited(until: Date(timeIntervalSinceNow: wait)) }
            if answer.statusCode == 429 || seconds("X-RateLimit-Remaining") == 0 { throw UpdateError.rateLimited(until: seconds("X-RateLimit-Reset").map(Date.init(timeIntervalSince1970:))) }
            throw UpdateError.server(status: answer.statusCode)
        default: throw UpdateError.server(status: answer.statusCode)
        }
    }
}

/// Watches one transfer: where it is redirected and how much arrives.
private final class TransferGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // `@unchecked`: `watch` is written once, before the task starts, and the rest is constant.
    private let source: UpdateSource
    private let limit: Int64
    private let received: @Sendable (Int64) -> Void
    private var watch: NSKeyValueObservation?

    init(source: UpdateSource, limit: Int64, received: @escaping @Sendable (Int64) -> Void = { _ in }) {
        (self.source, self.limit, self.received) = (source, limit, received)
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watch = task.observe(\.countOfBytesReceived) { [limit, received] task, _ in
            // Whoever answers could send without end and fill the disk.
            if task.countOfBytesReceived > limit { task.cancel() } else { received(task.countOfBytesReceived) }
        }
    }

    /// Not followed, the answer is the redirect itself, which is not a 200.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        request.url.map(source.allows) == true ? request : nil
    }
}
