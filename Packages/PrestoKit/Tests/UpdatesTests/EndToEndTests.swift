// The published app cannot ask a server on this Mac, so there these tests do not exist.
#if !PRESTO_PUBLICA
import CryptoKit
import Foundation
import Testing
@testable import Updates

/// A real app, in a temporary folder, updates itself from a server on this Mac. Whatever happens, the app that is left works and the
/// user's files are the same.
@Suite("Updating, from end to end")
struct EndToEndTests {
    /// - Parameter prepare: what the server has, and what is wrong with it.
    private func attempt(
        until: String = "quit", expecting version: String, _ error: String? = nil, _ prepare: (Workshop) async throws -> Void
    ) async throws -> [String] {
        let workshop = try await Workshop()
        defer { workshop.close() }
        try await prepare(workshop)
        let before = try workshop.dataPrint()
        let (status, log) = try await workshop.runApp(until: until)
        #expect(log.first == "open 0.1.0")
        if let error {
            #expect(status == 1 && log.last == "error \(error)", "\(log)")
        } else {
            #expect(status == 0, "\(log)")
        }
        #expect(workshop.installedVersion == version)
        #expect(try await workshop.isInstalledAppWhole())
        #expect(try workshop.dataPrint() == before)
        // What is left opens, and is the version it says.
        try workshop.publish()
        #expect(try await workshop.runApp(until: "check").log == ["open \(version)", "up to date"])
        return log
    }

    @Test func aGoodUpdateIsInstalled() async throws {
        let log = try await attempt(expecting: "0.2.0") { try await $0.publish($0.release("0.2.0")) }
        #expect(log == ["open 0.1.0", "found 0.2.0", "downloaded", "staged", "installed"])
    }

    /// Several times, because it is a race with Launch Services: it used to fail once in a while, and the user would have been left without the app.
    @Test(arguments: 0..<8) func itOpensAgainByItselfInTheNewVersion(attempt: Int) async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        try await workshop.publish(workshop.release("0.2.0"))
        let before = try workshop.dataPrint()
        // As the user opens it, through Launch Services: a program started from a test is not closed in the same way.
        let opened = try await run("/usr/bin/open", ["-g", "-n", workshop.installed.path, "--args", String(workshop.server.port), workshop.root.path, "reopen"])
        #expect(opened.status == 0, "\(opened.output)")
        #expect(await eventually { workshop.log.last == "open 0.2.0" }, "\(workshop.log)")
        #expect(workshop.log == ["open 0.1.0", "found 0.2.0", "downloaded", "staged", "installed", "open 0.2.0"])
        #expect(try workshop.dataPrint() == before)
    }

    @Test func theNewestOfSeveralIsChosen() async throws {
        let log = try await attempt(expecting: "0.10.0") { workshop in
            var beta = try await workshop.release("0.10.0")
            beta.tag = "v0.10.0-beta"
            try await workshop.publish(workshop.release("0.9.0"), beta, workshop.release("0.1.0"))
        }
        #expect(log.contains("found 0.10.0"))
    }

    /// Signed with a later key, or for a later macOS, the newest one is not for this copy. The one before it is, and it may be what brings that key.
    @Test(arguments: [true, false]) func ifTheNewestCannotBeUsedTheNextOneIsOffered(withAnotherKey: Bool) async throws {
        let log = try await attempt(expecting: "0.2.0") { workshop in
            var newest = try await workshop.release("0.4.0"), next = try await workshop.release("0.3.0")
            if withAnotherKey { newest.signer = Curve25519.Signing.PrivateKey() } else { newest.manifest.minimumSystemVersion = "99.0" }
            next.signer = Curve25519.Signing.PrivateKey()
            try await workshop.publish(workshop.release("0.2.0"), newest, next, workshop.release("0.1.0"))
        }
        #expect(log == ["open 0.1.0", "found 0.2.0", "downloaded", "staged", "installed"])
    }

    /// Nothing older is looked at, and the reason is that of the newest.
    @Test func ifNoneCanBeUsedNothingIsOffered() async throws {
        let log = try await attempt(expecting: "0.1.0", #"needsNewerSystem("99.0")"#) { workshop in
            var newest = try await workshop.release("0.4.0"), next = try await workshop.release("0.3.0")
            newest.manifest.minimumSystemVersion = "99.0"
            next.signer = Curve25519.Signing.PrivateKey()
            try await workshop.publish(workshop.release("0.0.9"), workshop.release("0.1.0"), next, newest)
        }
        #expect(log.count == 2)
    }

    @Test func aLongListDoesNotMeanManyRequests() async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        let releases = (1...40).map { ["tag_name": "v1.\($0).0", "assets": [["name": "Presto-1.\($0).0.update.json"]]] as [String: Any] }
        workshop.server["/releases"] = .init(body: try JSONSerialization.data(withJSONObject: releases))
        #expect(try await workshop.runApp(until: "check").log.last == "error server(status: 404)")
        #expect(workshop.server.requests.count == 11)
        #expect(workshop.server.requests[1].contains("/v1.40.0/"))
    }

    /// Without network in the middle, an older one is not offered in its place: it is asked again later.
    @Test func aLimitInTheMiddleEndsTheSearch() async throws {
        _ = try await attempt(expecting: "0.1.0", "rateLimited(until: nil)") { workshop in
            try await workshop.publish(workshop.release("0.2.0"), workshop.release("0.3.0"))
            workshop.server["/download/v0.3.0/Presto-0.3.0.update.json"] = .init(status: 429)
        }
    }

    /// Well signed, and macOS could not open it on this Mac.
    @Test func anAppForAnotherProcessorIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "badContents") { workshop in
#if arch(arm64)
            let other = "x86_64"
#else
            let other = "arm64"
#endif
            let source = workshop.root.appending(path: "main.c"), binary = workshop.root.appending(path: "other")
            try Data("int main(void) { return 0; }".utf8).write(to: source)
            let compiled = try await run("/usr/bin/xcrun", ["clang", "-arch", other, source.path, "-o", binary.path])
            try #require(compiled.status == 0, "\(compiled.output)")
            try await workshop.publish(workshop.release("0.2.0", program: binary))
        }
    }

    /// Opened twice, or in the session of another user: the other one goes on reading from the app's folder.
    @Test func whileAnotherCopyIsOpenItIsNotReplaced() async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        try await workshop.publish(workshop.release("0.2.0"))
        let other = Process()
        (other.executableURL, other.arguments) = (workshop.installed.appending(path: "Contents/MacOS/Presto"), [String(workshop.server.port), workshop.root.path, "wait"])
        try other.run()
        defer { other.terminate() }
        #expect(await eventually { workshop.log.contains("waiting") })
        let (status, log) = try await workshop.runApp()
        #expect(status == 1 && log.last == "error openElsewhere", "\(log)")
        #expect(!workshop.server.requests.contains { $0.contains(".zip") }, "said before downloading")
        #expect(workshop.installedVersion == "0.1.0")

        other.terminate()
        other.waitUntilExit()
        #expect(try await workshop.runApp().status == 0)
        #expect(workshop.installedVersion == "0.2.0")
    }

    /// The other one is opened when everything was ready: the last moment counts too.
    @Test func aCopyOpenedAtTheLastMomentAlsoStopsIt() async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        let app = InstalledApp(bundle: workshop.installed, identifier: Workshop.identifier, version: AppVersion("0.1.0")!, key: workshop.key.publicKey.rawRepresentation.base64EncodedString())
        try await workshop.publish(workshop.release("0.2.0"))
        let client = UpdateClient(app: app, source: .local(port: workshop.server.port)), installer = UpdateInstaller(app: app)
        let update = try #require(try await client.check())
        let staged = try await installer.stage(client.download(update, to: workshop.root.appending(path: "Updates")), update)
        defer { installer.discard(staged) }
        let other = Process()
        (other.executableURL, other.arguments) = (workshop.installed.appending(path: "Contents/MacOS/Presto"), [String(workshop.server.port), workshop.root.path, "wait"])
        try other.run()
        defer { other.terminate() }
        #expect(await eventually { workshop.log.contains("waiting") })
        #expect(throws: UpdateError.openElsewhere) { try installer.swap(staged) }
        #expect(workshop.installedVersion == "0.1.0")
        other.terminate()
        other.waitUntilExit()
        try installer.swap(staged)
        #expect(workshop.installedVersion == "0.2.0")
    }

    @Test func aWrongSignatureIsRejectedBeforeDownloading() async throws {
        let log = try await attempt(expecting: "0.1.0", "badSignature") { workshop in
            var release = try await workshop.release("0.2.0")
            release.signer = Curve25519.Signing.PrivateKey()
            try workshop.publish(release)
        }
        #expect(log.count == 2)
    }

    @Test func aTamperedZipIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "damagedDownload") { workshop in
            var release = try await workshop.release("0.2.0")
            release.zip[release.zip.count / 2] ^= 1
            try workshop.publish(release)
        }
    }

    /// The case that a SHA-256 next to the zip does not cover: whoever controls the account changes both.
    @Test func aZipReplacedTogetherWithItsDigestIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "badSignature") { workshop in
            let real = try await workshop.release("0.2.0")
            try workshop.publish(real)
            var fake = real
            fake.zip.append(0)
            fake.manifest.length += 1
            fake.manifest.sha256 = SHA256.hash(data: fake.zip).map { String(format: "%02x", $0) }.joined()
            // With the signature of the real one, which is all they have.
            var envelope = try SignedManifest(fake.manifest, privateKey: fake.signer)
            envelope.signature = try SignedManifest(real.manifest, privateKey: real.signer).signature
            workshop.server["/download/v0.2.0/Presto-0.2.0.update.json"] = .init(body: try JSONEncoder().encode(envelope))
            workshop.server["/download/v0.2.0/Presto-0.2.0.zip"] = .init(body: fake.zip)
        }
    }

    /// The connection drops halfway, and the length that had been announced does not arrive.
    @Test func aCutDownloadIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "unreachable") { workshop in
            let release = try await workshop.release("0.2.0")
            try workshop.publish(release)
            workshop.server["/download/v0.2.0/Presto-0.2.0.zip"]?.cut = release.zip.count / 2
        }
    }

    /// The server says that half a zip is all there is.
    @Test func aShortDownloadIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "damagedDownload") { workshop in
            var release = try await workshop.release("0.2.0")
            release.zip = release.zip.prefix(release.zip.count / 2)
            try workshop.publish(release)
        }
    }

    @Test func aDownloadThatNeverEndsIsCut() async throws {
        _ = try await attempt(expecting: "0.1.0", "damagedDownload") { workshop in
            let release = try await workshop.release("0.2.0")
            try workshop.publish(release)
            workshop.server["/download/v0.2.0/Presto-0.2.0.zip"] = .init(body: release.zip, isEndless: true)
        }
    }

    @Test func anOlderVersionIsNotOffered() async throws {
        let log = try await attempt(expecting: "0.1.0") { try await $0.publish($0.release("0.0.9"), $0.release("0.1.0")) }
        #expect(log == ["open 0.1.0", "up to date"])
    }

    /// An old release, signed in its day, under a new tag.
    @Test func anOldReleaseWithANewTagIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "wrongUpdate") { workshop in
            let old = try await workshop.release("0.0.9")
            try workshop.publish(old)
            let name = "Presto-0.2.0.update.json"
            workshop.server["/releases"] = .init(body: try JSONSerialization.data(withJSONObject: [["tag_name": "v0.2.0", "assets": [["name": name]]]]))
            workshop.server["/download/v0.2.0/\(name)"] = .init(body: try JSONEncoder().encode(SignedManifest(old.manifest, privateKey: old.signer)))
        }
    }

    @Test(arguments: ["0.0.9", "0.1.0", "0.3.0"]) func aZipWithAnotherVersionInsideIsRejected(version: String) async throws {
        _ = try await attempt(expecting: "0.1.0", "badContents") { try await $0.publish($0.release("0.2.0", appVersion: version)) }
    }

    @Test func anotherAppInsideTheZipIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "badContents") { try await $0.publish($0.release("0.2.0", identifier: "app.presto.other")) }
    }

    @Test func aManifestOfAnotherAppIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "wrongUpdate") { workshop in
            var release = try await workshop.release("0.2.0")
            release.manifest.bundleIdentifier = "app.presto.other"
            try workshop.publish(release)
        }
    }

    @Test func aVersionForANewerSystemIsNotInstalled() async throws {
        _ = try await attempt(expecting: "0.1.0", #"needsNewerSystem("99.0")"#) { workshop in
            var release = try await workshop.release("0.2.0")
            release.manifest.minimumSystemVersion = "99.0"
            try workshop.publish(release)
        }
    }

    @Test func anAppWithABrokenSealIsRejected() async throws {
        _ = try await attempt(expecting: "0.1.0", "badContents") { workshop in
            // Signed with the good key, but with a file changed after `codesign`: macOS would not open it.
            let folder = workshop.root.appending(path: "Broken"), app = folder.appending(path: "Presto.app"), zip = folder.appending(path: "Presto-0.2.0.zip")
            try await workshop.makeApp("0.2.0", at: app)
            try Data("resources of 0.2.0, changed".utf8).write(to: app.appending(path: "Contents/Resources/version.txt"))
            _ = try await run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--keepParent", app.path, zip.path])
            var release = try await workshop.release("0.2.0")
            let digest = try FileDigest.sha256(of: zip)
            (release.zip, release.manifest.length, release.manifest.sha256) = (try Data(contentsOf: zip), digest.length, digest.hex)
            try workshop.publish(release)
        }
    }

    @Test func withoutNetworkNothingChanges() async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        workshop.server.stop()
        let (status, log) = try await workshop.runApp()
        #expect(status == 1 && log == ["open 0.1.0", "error unreachable"])
        #expect(try await workshop.isInstalledAppWhole())
    }

    @Test func gitHubsLimitIsRecognised() async throws {
        let log = try await attempt(expecting: "0.1.0", "rateLimited(until: Optional(2027-01-01 10:00:00 +0000))") {
            $0.server["/releases"] = .init(status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1798797600"], body: Data("{}".utf8))
        }
        #expect(log.count == 2)
    }

    @Test func aRedirectToAnotherServerIsNotFollowed() async throws {
        let other = try await LocalServer()
        defer { other.stop() }
        _ = try await attempt(expecting: "0.1.0", "server(status: 302)") { workshop in
            try await workshop.publish(workshop.release("0.2.0"))
            let port = other.port
            workshop.server["/download/v0.2.0/Presto-0.2.0.zip"] = .init(status: 302, headers: ["Location": "http://127.0.0.1:\(port)/x.zip"])
        }
        #expect(other.requests.isEmpty)
    }

    @Test func inAFolderThatCannotBeWrittenNothingIsDownloaded() async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        try await workshop.publish(workshop.release("0.2.0"))
        #expect(chmod(workshop.installed.deletingLastPathComponent().path, 0o555) == 0)
        let (status, log) = try await workshop.runApp()
        #expect(status == 1 && log.last == "error notWritable", "\(log)")
        #expect(!workshop.server.requests.contains { $0.contains(".zip") })
        #expect(workshop.installedVersion == "0.1.0")
        #expect(try await workshop.isInstalledAppWhole())
    }

    /// Killed at the two worst moments: just before the exchange and just after it.
    @Test(arguments: [("stage", "0.1.0"), ("swap", "0.2.0")]) func killedHalfwayItIsWhole(moment: String, version: String) async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        try await workshop.publish(workshop.release("0.2.0"))
        let before = try workshop.dataPrint()
        #expect(try await workshop.runApp(until: moment).status == -SIGKILL)
        #expect(workshop.installedVersion == version)
        #expect(try await workshop.isInstalledAppWhole())
        #expect(try workshop.dataPrint() == before)
        // And the next attempt ends well, whatever the first one left behind.
        try await workshop.runApp()
        #expect(workshop.installedVersion == "0.2.0")
        #expect(try await workshop.isInstalledAppWhole())
    }

    /// Killed at any moment, from the first request to the end.
    @Test func killedAtAnyMomentItIsWhole() async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        try await workshop.publish(workshop.release("0.2.0"))
        let original = workshop.root.appending(path: "Original.app")
        try FileManager.default.copyItem(at: workshop.installed, to: original)
        var versions: Set<String> = []
        for delay in stride(from: 20, through: 800, by: 60) {
            let app = Process()
            app.executableURL = workshop.installed.appending(path: "Contents/MacOS/Presto")
            app.arguments = [String(workshop.server.port), workshop.root.path, "quit"]
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                app.terminationHandler = { _ in continuation.resume() }
                do { try app.run() } catch { return continuation.resume(throwing: error) }
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(delay)) { if app.isRunning { kill(app.processIdentifier, SIGKILL) } }
            }
            #expect(try await workshop.isInstalledAppWhole(), "killed after \(delay) ms")
            versions.insert(workshop.installedVersion ?? "none")
            try FileManager.default.removeItem(at: workshop.installed)
            try FileManager.default.copyItem(at: original, to: workshop.installed)
        }
        #expect(versions.isSubset(of: ["0.1.0", "0.2.0"]))
    }

    /// What GitHub learns: an address, and that someone uses Presto.
    @Test func theRequestSaysNothingAboutTheMac() async throws {
        let workshop = try await Workshop()
        defer { workshop.close() }
        try await workshop.publish(workshop.release("0.2.0"))
        try await workshop.runApp()
        #expect(workshop.server.requests.count == 3)
        for request in workshop.server.requests {
            let headers = Dictionary(uniqueKeysWithValues: request.split(separator: "\r\n").dropFirst().map { line in
                (line.prefix { $0 != ":" }.lowercased(), line.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: .whitespaces))
            })
            #expect(Set(headers.keys).isSubset(of: ["host", "accept", "accept-encoding", "accept-language", "user-agent", "connection", "priority"]), "\(headers)")
            #expect(headers["user-agent"] == "Presto" && headers["accept-language"] == "en", "\(headers)")
        }
    }
}
#endif
