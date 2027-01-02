import Foundation
import HTTPTestSupport
import Synchronization
import Testing
@testable import MusicAPI

func fixture(_ name: String) throws -> Data {
    let folder = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
    return try Data(contentsOf: folder.appendingPathComponent(name + ".json"))
}

/// El servidor de mentira común, mirando las peticiones enteras.
final class StubServer: StubHTTPServer, @unchecked Sendable {
    typealias Reply = StubReply

    /// El manejador recibe la petición y cuántas iguales (misma ruta) hubo antes.
    convenience init(_ handler: @escaping @Sendable (URLRequest, Int) -> Reply) {
        self.init(id: UUID().uuidString, answering: handler)
    }

    var received: [URLRequest] { requestsReceived }
    func received(path: String) -> [URLRequest] { received.filter { $0.url?.path == path } }
}

/// Token con la forma de los de Apple y firma falsa.
func fakeJWT(expiresIn seconds: TimeInterval, issuer: String = "AMPWebPlay", serial: Int = 0) -> String {
    func encode(_ json: String) -> String {
        Data(json.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    let expiration = Int(Date().timeIntervalSince1970 + seconds)
    return encode(#"{"alg":"ES256","typ":"JWT","kid":"FAKE"}"#) + "." + encode(#"{"iss":"\#(issuer)","exp":\#(expiration),"n":\#(serial)}"#) + "." + String(repeating: "f", count: 43)
}

/// Entrega `app-0` y pasa al siguiente número cada vez que le dicen que el actual no vale.
actor FakeDeveloperTokens: DeveloperTokenProviding {
    private(set) var renewals = 0
    func developerToken(replacing rejected: String?) -> String {
        if rejected == "app-\(renewals)" { renewals += 1 }
        return "app-\(renewals)"
    }
}

actor FakeUserTokens: UserTokenProviding {
    private(set) var renewals = 0
    func userToken(developerToken: String, forceRefresh: Bool) -> String {
        if forceRefresh { renewals += 1 }
        return "user-\(renewals)"
    }
}
