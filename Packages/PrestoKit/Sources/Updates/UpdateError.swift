import Foundation

/// Why an update was not found, downloaded or installed. In every case the installed version is still whole.
public enum UpdateError: Error, Equatable, Sendable {
    /// The app carries no public key: it could not tell a real update from a fake one.
    case noKey
    case unreachable
    /// GitHub allows 60 anonymous requests an hour from each address.
    case rateLimited(until: Date?)
    case server(status: Int)
    /// What arrived is not what was expected there.
    case unexpectedAnswer
    /// It was not signed with the private half of the key in the app.
    case badSignature
    /// The signed description does not belong to this app or to the release it came with.
    case wrongUpdate
    /// Not newer than what is installed.
    case notNewer
    case needsNewerSystem(String)
    /// The download is not, byte by byte, what was signed.
    case damagedDownload
    /// The zip matches its signature, but what it holds is not the announced app.
    case badContents
    /// macOS runs apps opened from Downloads from a read-only copy.
    case translocated
    /// The user cannot change the folder the app is in.
    case notWritable
    /// Someone replaced the app while it was open.
    case replacedMeanwhile
    /// Another copy of the app is running from the same place.
    case openElsewhere
    /// The swap itself was refused.
    case swapFailed(code: Int32)
    case noSpace
    /// The system's own tools failed: unzipping, checking a signature.
    case toolFailed(String)
}
