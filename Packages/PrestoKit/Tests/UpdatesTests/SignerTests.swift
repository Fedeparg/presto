import CryptoKit
import Foundation
import Testing
@testable import Updates

/// The program that Scripts/release.sh uses, and the check of comprueba-publicacion.sh on what it leaves.
@Suite("Signing a release")
struct SignerTests {
    private static let changelog = "# Changelog\n\n## [0.3.0] - 2027-02-01\n\n- Later.\n\n## [0.2.0] - 2027-01-15\n\n### Added\n\n- This one.\n\n## [0.1.0]\n\n- Before.\n"

    private struct Bench {
        let root = FileManager.default.temporaryDirectory.appending(path: "presto-signer-\(UUID().uuidString)")
        var key: URL { root.appending(path: "test.key") }
        var app: URL { root.appending(path: "Presto.app") }
        var zip: URL { root.appending(path: "Presto-0.2.0.zip") }
        var signed: URL { root.appending(path: "Presto-0.2.0.update.json") }
        var changelog: URL { root.appending(path: "CHANGELOG.md") }

        /// With a key made for this test, in its own folder.
        func prepare() async throws {
            try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
            let made = try await signer("new-key", key.path)
            try #require(made.status == 0, "\(made.output)")
            try write(key: made.output.trimmingCharacters(in: .whitespacesAndNewlines))
            try Data("a zip".utf8).write(to: zip)
            try Data(SignerTests.changelog.utf8).write(to: changelog)
        }

        func write(key: String, version: String = "0.2.0") throws {
            let info = ["CFBundleIdentifier": "app.presto.Presto", "CFBundleShortVersionString": version, "LSMinimumSystemVersion": "26.0", UpdateKey.infoKey: key]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        }

        func signer(_ arguments: String...) async throws -> (status: Int32, output: String) { try await run(builtProgram("UpdateSigner").path, arguments) }
        func sign() async throws -> (status: Int32, output: String) { try await signer("sign", key.path, app.path, zip.path, changelog.path, root.path) }
        func verify() async throws -> (status: Int32, output: String) { try await signer("verify", app.path, zip.path, signed.path) }
        func close() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func whatItSignsIsWhatTheAppAccepts() async throws {
        let bench = Bench()
        defer { bench.close() }
        try await bench.prepare()
        #expect(try await bench.sign().status == 0)
        let publicKey = try await bench.signer("public-key", bench.key.path).output.trimmingCharacters(in: .whitespacesAndNewlines)
        let manifest = try SignedManifest.verifiedManifest(in: Data(contentsOf: bench.signed), publicKey: #require(UpdateKey.publicKey(publicKey)))
        #expect(manifest.version == "0.2.0" && manifest.archive == "Presto-0.2.0.zip" && manifest.length == 5 && manifest.minimumSystemVersion == "26.0")
        #expect(manifest.notes == "### Added\n\n- This one.", "only its own section")
        #expect(try await bench.verify().status == 0)
    }

    @Test func aPrivateKeyIsOnlyForItsOwnerAndIsNeverOverwritten() async throws {
        let bench = Bench()
        defer { bench.close() }
        try await bench.prepare()
        let before = try Data(contentsOf: bench.key)
        #expect(try FileManager.default.attributesOfItem(atPath: bench.key.path)[.posixPermissions] as? Int == 0o600)
        #expect(try await bench.signer("new-key", bench.key.path).status == 1)
        #expect(try Data(contentsOf: bench.key) == before)
    }

    @Test func itDoesNotSignWhatNobodyCouldInstall() async throws {
        let bench = Bench()
        defer { bench.close() }
        try await bench.prepare()
        try bench.write(key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
        #expect(try await bench.sign().output.contains("not the pair"))
        try bench.write(key: "")
        #expect(try await bench.sign().status == 1)
        try bench.write(key: try await bench.signer("public-key", bench.key.path).output.trimmingCharacters(in: .whitespacesAndNewlines))
        try Data("# Changelog\n\n## [0.3.0]\n\n- Another one.\n".utf8).write(to: bench.changelog)
        #expect(try await bench.sign().output.contains("no section for 0.2.0"))
    }

    /// Installed copies only look for three numbers, in the names of the files too.
    @Test(arguments: ["0.3", "0.03.0", "0.3.0-beta"]) func aVersionThatNobodyWouldBeOfferedIsNotSigned(version: String) async throws {
        let bench = Bench()
        defer { bench.close() }
        try await bench.prepare()
        let key = try await bench.signer("public-key", bench.key.path).output.trimmingCharacters(in: .whitespacesAndNewlines)
        try bench.write(key: key, version: version)
        try Data("## [\(version)]\n\n- This one.\n".utf8).write(to: bench.changelog)
        let zip = bench.root.appending(path: "Presto-\(version).zip")
        try Data("a zip".utf8).write(to: zip)
        #expect(try await bench.signer("sign", bench.key.path, bench.app.path, zip.path, bench.changelog.path, bench.root.path).output.contains("three numbers"))
        // Signed some other way, the last check stops it too.
        let manifest = UpdateManifest(bundleIdentifier: "app.presto.Presto", version: version, minimumSystemVersion: "26.0", archive: zip.lastPathComponent, length: 5, sha256: try FileDigest.sha256(of: zip).hex, notes: "")
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: #require(Data(base64Encoded: String(contentsOf: bench.key, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))))
        let signed = bench.root.appending(path: "Presto-\(version).update.json")
        try JSONEncoder().encode(SignedManifest(manifest, privateKey: privateKey)).write(to: signed)
        #expect(try await bench.signer("verify", bench.app.path, zip.path, signed.path).output.contains("three numbers"))
    }

    /// The same question as an installed copy, and by the names it looks for.
    @Test func whatAnInstalledCopyWouldRejectDoesNotPassTheCheck() async throws {
        let bench = Bench()
        defer { bench.close() }
        try await bench.prepare()
        #expect(try await bench.sign().status == 0)
        let renamed = bench.root.appending(path: "Presto-0.2.update.json"), zip = bench.root.appending(path: "Presto.zip")
        try FileManager.default.copyItem(at: bench.signed, to: renamed)
        #expect(try await bench.signer("verify", bench.app.path, bench.zip.path, renamed.path).output.contains("has to be called"))
        try FileManager.default.copyItem(at: bench.zip, to: zip)
        #expect(try await bench.signer("sign", bench.key.path, bench.app.path, zip.path, bench.changelog.path, bench.root.path).output.contains("has to be called"))
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: #require(Data(base64Encoded: String(contentsOf: bench.key, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))))
        let good = try SignedManifest.verifiedManifest(in: Data(contentsOf: bench.signed), publicKey: privateKey.publicKey)
        for spoil in [{ $0.version = "0.3.0" }, { $0.archive = "Presto.zip" }, { $0.length = 0 }, { $0.minimumSystemVersion = "" }, { $0.bundleIdentifier = "app.presto.other" }] as [(inout UpdateManifest) -> Void] {
            var manifest = good
            spoil(&manifest)
            try JSONEncoder().encode(SignedManifest(manifest, privateKey: privateKey)).write(to: bench.signed)
            #expect(try await bench.verify().output.contains("wrongUpdate"), "\(manifest)")
        }
    }

    /// With the key leaked: one version signed with the old key carries the new one.
    @Test func theKeyCanBeChangedInOneVersion() async throws {
        let bench = Bench()
        defer { bench.close() }
        try await bench.prepare()
        let old = try await bench.signer("public-key", bench.key.path).output.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = bench.root.appending(path: "new.key"), stranger = bench.root.appending(path: "stranger.key")
        try bench.write(key: try await bench.signer("new-key", new.path).output.trimmingCharacters(in: .whitespacesAndNewlines))
        _ = try await bench.signer("new-key", stranger.path)
        #expect(try await bench.sign().status == 1)
        func sign(_ last: String...) async throws -> (status: Int32, output: String) {
            try await run(builtProgram("UpdateSigner").path, ["sign", bench.key.path, bench.app.path, bench.zip.path, bench.changelog.path, bench.root.path] + last)
        }
        // Whoever installs it will only trust the new key: somebody has to have it.
        #expect(try await sign(old).status == 1)
        #expect(try await sign(old, bench.root.appending(path: "nothing.key").path).status == 1)
        #expect(try await sign(old, stranger.path).output.contains("new private key is not the pair"))
        #expect(!FileManager.default.fileExists(atPath: bench.signed.path))
        #expect(try await sign(old, new.path).status == 0)
        #expect(try await bench.signer("verify", bench.app.path, bench.zip.path, bench.signed.path, old).status == 0)
        _ = try SignedManifest.verifiedManifest(in: Data(contentsOf: bench.signed), publicKey: #require(UpdateKey.publicKey(old)))
    }

    @Test func theCheckNoticesAChangedZipAnotherKeyAndNoKey() async throws {
        let bench = Bench()
        defer { bench.close() }
        try await bench.prepare()
        #expect(try await bench.sign().status == 0)
        try Data("a zap".utf8).write(to: bench.zip)
        #expect(try await bench.verify().output.contains("not the one that was signed"))
        try Data("a zip".utf8).write(to: bench.zip)
        #expect(try await bench.verify().status == 0)
        try bench.write(key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
        #expect(try await bench.verify().output.contains("badSignature"))
        try bench.write(key: "")
        #expect(try await bench.verify().output.contains("no public key"))
    }
}
