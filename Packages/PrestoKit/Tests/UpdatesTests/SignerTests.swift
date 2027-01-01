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
        try bench.write(key: try await bench.signer("public-key", bench.key.path).output.trimmingCharacters(in: .whitespacesAndNewlines), version: "0.4.0")
        #expect(try await bench.sign().output.contains("no section for 0.4.0"))
    }

    /// With the key leaked: one version signed with the old key carries the new one.
    @Test func theKeyCanBeChangedInOneVersion() async throws {
        let bench = Bench()
        defer { bench.close() }
        try await bench.prepare()
        let old = try await bench.signer("public-key", bench.key.path).output.trimmingCharacters(in: .whitespacesAndNewlines)
        try bench.write(key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
        #expect(try await bench.sign().status == 1)
        let program = try builtProgram("UpdateSigner").path, environment = ["PRESTO_UPDATE_PREVIOUS_KEY": old]
        #expect(try await run(program, ["sign", bench.key.path, bench.app.path, bench.zip.path, bench.changelog.path, bench.root.path], environment: environment).status == 0)
        #expect(try await run(program, ["verify", bench.app.path, bench.zip.path, bench.signed.path], environment: environment).status == 0)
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
