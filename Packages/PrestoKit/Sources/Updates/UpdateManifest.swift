import CryptoKit
import Foundation

/// What a release says about its zip. It is what gets signed, so nothing in it can be changed by whoever hosts it.
public struct UpdateManifest: Codable, Equatable, Sendable {
    public static let currentFormat = 1

    public var format: Int
    public var bundleIdentifier: String
    public var version: String
    public var minimumSystemVersion: String
    /// Name of the zip in the same release.
    public var archive: String
    public var length: Int
    /// SHA-256 of the zip, in hexadecimal.
    public var sha256: String
    /// What is new, in Markdown.
    public var notes: String

    public init(bundleIdentifier: String, version: String, minimumSystemVersion: String, archive: String, length: Int, sha256: String, notes: String) {
        format = Self.currentFormat
        (self.bundleIdentifier, self.version, self.minimumSystemVersion) = (bundleIdentifier, version, minimumSystemVersion)
        (self.archive, self.length, self.sha256, self.notes) = (archive, length, sha256, notes)
    }
}

/// The file next to the zip: the manifest, as the exact text that was signed, and its Ed25519 signature.
public struct SignedManifest: Codable, Sendable {
    public var signed: String
    public var signature: Data

    public init(_ manifest: UpdateManifest, privateKey: Curve25519.Signing.PrivateKey) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        signed = String(decoding: try encoder.encode(manifest), as: UTF8.self)
        signature = try privateKey.signature(for: Data(signed.utf8))
    }

    /// Nothing of the manifest is read before its signature is found to be good.
    public static func verifiedManifest(in file: Data, publicKey: Curve25519.Signing.PublicKey) throws -> UpdateManifest {
        guard let envelope = try? JSONDecoder().decode(SignedManifest.self, from: file) else { throw UpdateError.unexpectedAnswer }
        let text = Data(envelope.signed.utf8)
        guard publicKey.isValidSignature(envelope.signature, for: text) else { throw UpdateError.badSignature }
        guard let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: text), manifest.format == UpdateManifest.currentFormat else { throw UpdateError.unexpectedAnswer }
        return manifest
    }

    /// The name of this file in a release, from the version.
    public static func fileName(version: String) -> String { "Presto-\(version).update.json" }
    public static func archiveName(version: String) -> String { "Presto-\(version).zip" }
    public static let sizeLimit = 1 << 20

    /// What an installed copy asks of this file before offering that version. `UpdateSigner verify` asks the same of what is going to be published.
    ///
    /// An old manifest is still well signed. Under a newer tag it would bring back an old version, with its holes.
    public static func acceptedManifest(in file: Data, publicKey: Curve25519.Signing.PublicKey, identifier: String, version: AppVersion) throws -> UpdateManifest {
        guard file.count <= sizeLimit else { throw UpdateError.damagedDownload }
        let manifest = try verifiedManifest(in: file, publicKey: publicKey)
        guard manifest.bundleIdentifier == identifier, AppVersion(manifest.version) == version, manifest.archive == archiveName(version: version.description),
              manifest.length > 0, AppVersion(manifest.minimumSystemVersion) != nil else { throw UpdateError.wrongUpdate }
        return manifest
    }
}

public enum UpdateKey {
    /// Where the app keeps its public key, in `Info.plist`: 32 bytes in Base64. Empty means that it cannot update itself.
    public static let infoKey = "PrestoUpdateKey"

    public static func publicKey(_ text: String?) -> Curve25519.Signing.PublicKey? {
        guard let text, let data = Data(base64Encoded: text), data.count == 32 else { return nil }
        // All zeros, or any other made-up filler, must not pass for a key that someone holds.
        guard Set(data).count > 1 else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: data)
    }
}

public enum FileDigest {
    /// Read in pieces: a zip does not need to fit in memory.
    public static func sha256(of file: URL) throws -> (hex: String, length: Int) {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256(), length = 0
        while let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty {
            hash.update(data: piece)
            length += piece.count
        }
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), length)
    }
}
