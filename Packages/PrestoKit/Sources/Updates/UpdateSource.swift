import Foundation

/// Where updates come from: the releases of one repository, and nowhere else.
public struct UpdateSource: Sendable {
    private enum Place: Sendable {
        case github(repository: String)
#if !PRESTO_PUBLICA
        case local(port: UInt16)
#endif
    }

    private let place: Place

    public static let presto = UpdateSource(place: .github(repository: "Fedeparg/presto"))
    /// For whoever has to download it by hand.
    public static let releasesPage = URL(string: "https://github.com/Fedeparg/presto/releases")!

#if !PRESTO_PUBLICA
    /// A server on this Mac, over plain HTTP, for the tests. The published app does not have this.
    public static func local(port: UInt16) -> UpdateSource { UpdateSource(place: .local(port: port)) }
#endif

    /// The last ten, newest first. Pre-releases are included, which is why this is not `releases/latest`: that one skips them.
    var releases: URL {
        switch place {
        case .github(let repository): URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=10")!
#if !PRESTO_PUBLICA
        case .local(let port): URL(string: "http://127.0.0.1:\(port)/releases")!
#endif
        }
    }

    /// The address is built here. The ones in GitHub's answer are ignored.
    func asset(_ name: String, tag: String) -> URL {
        let base = switch place {
        case .github(let repository): URL(string: "https://github.com/\(repository)/releases/download")!
#if !PRESTO_PUBLICA
        case .local(let port): URL(string: "http://127.0.0.1:\(port)/download")!
#endif
        }
        return base.appending(component: tag).appending(component: name)
    }

    /// GitHub answers a download with a redirect to its file servers. Anything that leaves GitHub or HTTPS is not followed.
    func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else { return false }
        switch place {
        case .github: return scheme == "https" && url.port == nil && (["github.com", "api.github.com"].contains(host) || host.hasSuffix(".githubusercontent.com"))
#if !PRESTO_PUBLICA
        case .local(let port): return scheme == "http" && host == "127.0.0.1" && url.port == Int(port)
#endif
        }
    }
}
