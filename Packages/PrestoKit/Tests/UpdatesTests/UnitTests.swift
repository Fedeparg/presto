import CryptoKit
import Foundation
import Testing
@testable import Updates

@Suite("Pieces of the updater")
struct UpdatePiecesTests {
    @Test func versionsAreComparedNumberByNumber() throws {
        let sorted = ["0.1.0", "0.2", "0.2.1", "0.10.0", "1.0.0"].compactMap { AppVersion($0) }
        #expect(sorted.count == 5 && sorted == sorted.sorted())
        #expect(AppVersion("0.2") == AppVersion("0.2.0"))
        for text in ["", "1", "1.2.3.4", "1.2.x", "1..2", "-1.0", "1.2.0-beta", " 1.2", "99999999999999999999.0"] { #expect(AppVersion(text) == nil, "\(text)") }
        #expect(AppVersion(tag: "v0.1.0-beta") == AppVersion("0.1.0") && AppVersion(tag: "0.2.0") == AppVersion("0.2.0"))
        #expect(AppVersion(tag: "nightly") == nil)
    }

    /// Until the owner puts theirs, there is no key, and a filler is not one.
    @Test func aPlaceholderIsNotAKey() {
        for text in [nil, "", "REPLACE-ME", Data(count: 32).base64EncodedString(), Data(repeating: 7, count: 32).base64EncodedString(), Data(count: 31).base64EncodedString()] {
            #expect(UpdateKey.publicKey(text) == nil, "\(text ?? "nil")")
        }
        #expect(UpdateKey.publicKey(Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()) != nil)
    }

    @Test func withoutAKeyNothingIsAsked() async throws {
        let app = InstalledApp(bundle: URL(filePath: "/nowhere/Presto.app"), identifier: "app.presto.Presto", version: AppVersion("0.1.0")!, key: "")
        #expect(!app.canVerifyUpdates)
        await #expect(throws: UpdateError.noKey) { try await UpdateClient(app: app).check() }
    }

    /// The source of the app that is published, in either build: nothing outside GitHub, and never without encryption.
    @Test func thePublishedSourceOnlyAllowsGitHubOverHTTPS() {
        let source = UpdateSource.presto
        #expect(source.releases.absoluteString == "https://api.github.com/repos/Fedeparg/presto/releases?per_page=10")
        #expect(source.asset("Presto-0.2.0.zip", tag: "v0.2.0").absoluteString == "https://github.com/Fedeparg/presto/releases/download/v0.2.0/Presto-0.2.0.zip")
        for text in ["https://github.com/a", "https://api.github.com/a", "https://release-assets.githubusercontent.com/a?b=c"] { #expect(source.allows(URL(string: text)!), "\(text)") }
        for text in [
            "http://github.com/a", "http://127.0.0.1:8080/releases", "https://127.0.0.1/releases", "http://localhost/a", "https://github.com:8443/a", "https://github.com.example.com/a",
            "https://evilgithubusercontent.com/a", "https://example.com/github.com", "file:///tmp/a", "ftp://github.com/a",
        ] { #expect(!source.allows(URL(string: text)!), "\(text)") }
    }

    /// A tag is text from the network: it must not be able to climb out of the release folder.
    @Test func aStrangeTagStaysInItsPlace() {
        let url = UpdateSource.presto.asset("a.json", tag: "../../../other/repo")
        #expect(url.absoluteString.hasPrefix("https://github.com/Fedeparg/presto/releases/download/") && !url.absoluteString.contains("/../"), "\(url)")
    }

    @Test func aFullDiskIsNotTheNetwork() {
        for code in [URLError.Code.cannotCreateFile, .cannotOpenFile, .cannotWriteToFile, .cannotCloseFile, .cannotMoveFile] {
            #expect(UpdateClient.transferError(URLError(code), isDiskFull: true) == .noSpace)
            #expect(UpdateClient.transferError(URLError(code), isDiskFull: false) == .toolFailed("disk"))
        }
        // What really arrives when a write fails halfway.
        for (code, expected) in [(POSIXErrorCode.ENOSPC, UpdateError.noSpace), (.EDQUOT, .noSpace), (.EFBIG, .toolFailed("disk")), (.ECONNRESET, .unreachable)] { #expect(UpdateClient.transferError(POSIXError(code), isDiskFull: false) == expected) }
        for code in [URLError.Code.notConnectedToInternet, .timedOut, .networkConnectionLost, .secureConnectionFailed] { #expect(UpdateClient.transferError(URLError(code), isDiskFull: true) == .unreachable) }
    }

    @Test func aTranslocatedAppIsRecognised() {
        let app = InstalledApp(bundle: URL(filePath: "/private/var/folders/x/T/AppTranslocation/1234/d/Presto.app"), identifier: "a", version: AppVersion("0.1.0")!, key: nil)
        #expect(throws: UpdateError.translocated) { try UpdateInstaller(app: app).checkPlace() }
    }

    /// The door for the tests is only in the code between these conditions, so the published app is compiled without it.
    @Test func thePublishedAppHasNoOtherSource() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Updates/UpdateSource.swift")
        var isPublished = true, published = ""
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix("#if !PRESTO_PUBLICA") { isPublished = false } else if line.hasPrefix("#endif") { isPublished = true } else if isPublished { published += line + "\n" }
        }
        #expect(published.contains("https://github.com"))
        for text in ["http://", "127.0.0.1", "local("] { #expect(!published.contains(text), "\(text)") }
    }
}
