import CryptoKit
import Foundation

/// The app that wants to be updated: the one that is running.
public struct InstalledApp: Sendable {
    public let bundle: URL
    public let identifier: String
    public let version: AppVersion
    let key: Curve25519.Signing.PublicKey?

    public var canVerifyUpdates: Bool { key != nil }

    public init(bundle: URL, identifier: String, version: AppVersion, key: String?) {
        (self.bundle, self.identifier, self.version) = (bundle, identifier, version)
        self.key = UpdateKey.publicKey(key)
    }

    /// Nil for a program that is not an app, such as the tests.
    public init?(running bundle: Bundle = .main) {
        guard bundle.bundleURL.pathExtension == "app", let identifier = bundle.bundleIdentifier,
              let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap({ AppVersion($0) }) else { return nil }
        self.init(bundle: bundle.bundleURL, identifier: identifier, version: version, key: bundle.object(forInfoDictionaryKey: UpdateKey.infoKey) as? String)
    }
}
