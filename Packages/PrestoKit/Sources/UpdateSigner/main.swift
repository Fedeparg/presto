import CryptoKit
import Foundation
import Updates

// Makes the key and signs what the app reads. It uses the app's own code, so what it signs is what the app will accept.
// How and when to use it: docs/UPDATES.md.

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data("✗ \(message)\n".utf8))
    exit(1)
}

func privateKey(_ path: String) -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { stop("There is no private key at \(path)") }
    guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else {
        stop("\(path) does not hold a private key")
    }
    return key
}

func info(_ app: String, _ name: String) -> String {
    let file = URL(filePath: app).appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: file), let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { stop("\(app) is not an app") }
    return info[name] as? String ?? ""
}

/// The key that the copies already installed will check the signature with. It is the one inside the app, except in the one version that
/// changes it: that one is signed with the previous key, whose public half is the last argument.
func installedKey(_ app: String, previous: String?) -> String {
    let key = info(app, UpdateKey.infoKey)
    guard UpdateKey.publicKey(key) != nil else { stop("The app has no public key for updates") }
    guard let previous, !previous.isEmpty else { return key }
    guard previous != key else { stop("The previous key is the one the app already has: this version changes nothing") }
    return previous
}

/// The section of one version in CHANGELOG.md, without its title.
func notes(_ path: String, version: String) -> String {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { stop("Cannot read \(path)") }
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    guard let start = lines.firstIndex(where: { $0.hasPrefix("## [\(version)]") }) else { stop("\(path) has no section for \(version)") }
    let section = lines[(start + 1)...].prefix { !$0.hasPrefix("## ") }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !section.isEmpty else { stop("The section for \(version) in \(path) is empty") }
    return section
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("new-key", 2):
    let path = arguments[1], key = Curve25519.Signing.PrivateKey()
    // Never over another one: losing a key means that nobody gets updates any more.
    let file = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    guard file >= 0 else { stop("Cannot create \(path): \(String(cString: strerror(errno)))") }
    try FileHandle(fileDescriptor: file, closeOnDealloc: true).write(contentsOf: Data((key.rawRepresentation.base64EncodedString() + "\n").utf8))
    print(key.publicKey.rawRepresentation.base64EncodedString())
case ("public-key", 2):
    print(privateKey(arguments[1]).publicKey.rawRepresentation.base64EncodedString())
case ("sign", 6...7):
    // sign <private key> <app> <zip> <changelog> <output folder> [<previous public key>]
    let key = privateKey(arguments[1]), app = arguments[2], zip = URL(filePath: arguments[3]), version = info(app, "CFBundleShortVersionString")
    guard key.publicKey.rawRepresentation.base64EncodedString() == installedKey(app, previous: arguments.dropFirst(6).first) else { stop("The private key is not the pair of the public one: nobody could update") }
    let digest = try FileDigest.sha256(of: zip)
    let manifest = UpdateManifest(
        bundleIdentifier: info(app, "CFBundleIdentifier"), version: version, minimumSystemVersion: info(app, "LSMinimumSystemVersion"),
        archive: zip.lastPathComponent, length: digest.length, sha256: digest.hex, notes: notes(arguments[4], version: version)
    )
    let output = URL(filePath: arguments[5]).appending(component: SignedManifest.fileName(version: version)), encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
    try encoder.encode(SignedManifest(manifest, privateKey: key)).write(to: output)
    print(output.path)
case ("verify", 4...5):
    // verify <app> <zip> <signed file> [<previous public key>], with the key inside the app, as the version before this one will do.
    guard let key = UpdateKey.publicKey(installedKey(arguments[1], previous: arguments.dropFirst(4).first)) else { stop("The previous key is not a public key") }
    let zip = URL(filePath: arguments[2])
    do {
        let manifest = try SignedManifest.verifiedManifest(in: Data(contentsOf: URL(filePath: arguments[3])), publicKey: key), digest = try FileDigest.sha256(of: zip)
        guard manifest.archive == zip.lastPathComponent, manifest.length == digest.length, manifest.sha256 == digest.hex else { stop("The zip is not the one that was signed") }
        guard manifest.version == info(arguments[1], "CFBundleShortVersionString"), manifest.bundleIdentifier == info(arguments[1], "CFBundleIdentifier"),
              manifest.minimumSystemVersion == info(arguments[1], "LSMinimumSystemVersion") else { stop("What was signed does not describe this app") }
        print("Signed: \(manifest.archive), \(manifest.version)")
    } catch { stop("\(error)") }
default:
    stop("""
    Use:
      UpdateSigner new-key <file>         creates a private key and prints the public one
      UpdateSigner public-key <file>      prints the public one again
      UpdateSigner sign <file> <app> <zip> <changelog> <folder> [<previous public key>]
      UpdateSigner verify <app> <zip> <signed file> [<previous public key>]
    """)
}
