import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import Updates

func run(_ tool: String, _ arguments: [String]) async throws -> (status: Int32, output: String) {
    let file = FileManager.default.temporaryDirectory.appending(path: "presto-update-run-\(UUID().uuidString)")
    try Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let handle = try FileHandle(forWritingTo: file), process = Process()
    (process.executableURL, process.arguments) = (URL(filePath: tool), arguments)
    (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, handle, handle)
    let status: Int32 = try await withCheckedThrowingContinuation { continuation in
        process.terminationHandler = { continuation.resume(returning: $0.terminationReason == .uncaughtSignal ? -$0.terminationStatus : $0.terminationStatus) }
        do { try process.run() } catch {
            process.terminationHandler = nil
            return continuation.resume(throwing: error)
        }
        // Nothing here takes even seconds. Whatever gets stuck ends as a failure, and not as a run that never ends.
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(120)) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    }
    return (status, String(decoding: try Data(contentsOf: file), as: UTF8.self))
}

/// Next to the test bundle, where SwiftPM leaves every program of the package.
func builtProgram(_ name: String) -> URL {
    final class Here {}
    return Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appending(path: name)
}

#if !PRESTO_PUBLICA
/// The installed app, open and doing nothing until it is told to close.
///
/// Without `waitUntilExit`: it waits for the run loop of the thread that calls it, and after an `await` that is not always the one that opened
/// the process. Now and then it did not hear that it had ended, and waited for ever.
final class OpenCopy: Sendable {
    private let process = Process(), hasEnded = Mutex(false)

    init(of workshop: Workshop) async throws {
        (process.executableURL, process.arguments) = (workshop.installed.appending(path: "Contents/MacOS/Presto"), [String(workshop.server.port), workshop.root.path, "wait"])
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        process.terminationHandler = { [weak self] _ in self?.hasEnded.withLock { $0 = true } }
        try process.run()
        guard await eventually({ workshop.log.contains("waiting") }) else {
            kill()
            throw CocoaError(.executableLoad)
        }
    }

    /// For a `defer`: it cannot be ignored, and there is nobody to wait for it.
    func kill() { if !hasEnded.withLock({ $0 }) { Darwin.kill(process.processIdentifier, SIGKILL) } }

    /// - Returns: whether it has ended, which is what the limit of `eventually` leaves in doubt.
    func close() async -> Bool {
        kill()
        return await eventually { hasEnded.withLock { $0 } }
    }
}

/// A folder with an installed app that updates itself, its data, and a server that publishes versions of it.
final class Workshop: Sendable {
    static let identifier = "app.presto.update-test"

    let root: URL
    let server: LocalServer
    /// Made for each test and gone with it.
    let key = Curve25519.Signing.PrivateKey()
    var installed: URL { root.appending(path: "Applications/Presto.app") }
    var data: URL { root.appending(path: "Data") }

    init(version: String = "0.1.0") async throws {
        // Without links in the path: the running app sees itself in `/private/var`.
        root = URL(filePath: FileManager.default.temporaryDirectory.path.replacing(/^\/var/, with: "/private/var")).appending(path: "presto-update-\(UUID().uuidString)")
        server = try await LocalServer()
        for folder in ["Applications", "Data"] { try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true) }
        try Data().write(to: root.appending(path: "log.txt"))
        try Data((0..<50_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: data.appending(path: "Presto.sqlite"))
        try Data("a setting".utf8).write(to: data.appending(path: "settings.plist"))
        try await makeApp(version, at: installed)
    }

    func close() {
        server.stop()
        _ = chmod(installed.deletingLastPathComponent().path, 0o755)
        try? FileManager.default.removeItem(at: root)
    }

    func makeApp(_ version: String, at app: URL, identifier: String = identifier, key: String? = nil, program: URL = builtProgram("UpdateTestApp")) async throws {
        let files = FileManager.default, binary = app.appending(path: "Contents/MacOS/Presto"), resources = app.appending(path: "Contents/Resources")
        for folder in [binary.deletingLastPathComponent(), resources] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        try files.copyItem(at: program, to: binary)
        let info: [String: Any] = [
            "CFBundleIdentifier": identifier, "CFBundleExecutable": "Presto", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version, "LSMinimumSystemVersion": "26.0",
            // No window, no Dock icon and never in front.
            "LSBackgroundOnly": true,
            "NSAppTransportSecurity": ["NSAllowsLocalNetworking": true],
            UpdateKey.infoKey: key ?? self.key.publicKey.rawRepresentation.base64EncodedString(), "TestFolder": root.path,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        // Something different in each version besides the number.
        try Data("resources of \(version)".utf8).write(to: resources.appending(path: "version.txt"))
        let signed = try await run("/usr/bin/codesign", ["--force", "--options", "runtime", "--sign", "-", "--identifier", identifier, app.path])
        try #require(signed.status == 0, "\(signed.output)")
    }

    /// What a release would have. Each test spoils one thing.
    struct Release {
        var zip: Data
        var manifest: UpdateManifest
        var signer: Curve25519.Signing.PrivateKey
        var tag: String
        var version: String
    }

    func release(_ version: String, appVersion: String? = nil, identifier: String = identifier, program: URL = builtProgram("UpdateTestApp")) async throws -> Release {
        let folder = root.appending(path: "Build-\(UUID().uuidString)"), app = folder.appending(path: "Presto.app"), zip = folder.appending(path: "Presto-\(version).zip")
        try await makeApp(appVersion ?? version, at: app, identifier: identifier, program: program)
        let zipped = try await run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--keepParent", app.path, zip.path])
        try #require(zipped.status == 0, "\(zipped.output)")
        let digest = try FileDigest.sha256(of: zip)
        let manifest = UpdateManifest(
            bundleIdentifier: Self.identifier, version: version, minimumSystemVersion: "26.0", archive: zip.lastPathComponent,
            length: digest.length, sha256: digest.hex, notes: "### Added\n\n- Something made up."
        )
        return Release(zip: try Data(contentsOf: zip), manifest: manifest, signer: key, tag: "v\(version)", version: version)
    }

    func publish(_ releases: Release...) throws {
        var list: [[String: Any]] = []
        for release in releases {
            let signedFile = SignedManifest.fileName(version: release.version)
            server["/download/\(release.tag)/\(signedFile)"] = .init(body: try JSONEncoder().encode(SignedManifest(release.manifest, privateKey: release.signer)))
            server["/download/\(release.tag)/\(release.manifest.archive)"] = .init(body: release.zip)
            list.append(["tag_name": release.tag, "draft": false, "prerelease": true, "assets": [["name": release.manifest.archive], ["name": signedFile]]])
        }
        server["/releases"] = .init(body: try JSONSerialization.data(withJSONObject: list))
    }

    /// Runs the installed app and returns what it wrote.
    @discardableResult
    func runApp(until: String = "quit") async throws -> (status: Int32, log: [String]) {
        try Data().write(to: root.appending(path: "log.txt"))
        let result = try await run(installed.appending(path: "Contents/MacOS/Presto").path, [String(server.port), root.path, until])
        return (result.status, log)
    }

    var log: [String] { (try? String(contentsOf: root.appending(path: "log.txt"), encoding: .utf8))?.split(separator: "\n").map(String.init) ?? [] }

    var installedVersion: String? { UpdateInstaller.version(of: installed)?.description }

    /// The app on disk is whole: every file is the one that was signed, and all are of the same version.
    func isInstalledAppWhole() async throws -> Bool {
        guard let version = installedVersion, try String(contentsOf: installed.appending(path: "Contents/Resources/version.txt"), encoding: .utf8) == "resources of \(version)" else { return false }
        return try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", installed.path]).status == 0
    }

    /// Path, content and date of every file with the user's things.
    func dataPrint() throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil).map {
            let date = try FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
            return "\($0.lastPathComponent) \(try FileDigest.sha256(of: $0).hex) \(date?.timeIntervalSince1970 ?? 0)"
        }.sorted()
    }
}

#endif

func eventually(_ condition: () -> Bool) async -> Bool {
    // Generous on purpose: it ends as soon as it is true, and the limit only keeps a broken test from hanging.
    for _ in 0..<1200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}
