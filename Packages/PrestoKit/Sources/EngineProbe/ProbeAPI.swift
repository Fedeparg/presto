import Engine
import Foundation

/// Peticiones mínimas a la API, solo para conseguir canciones con las que probar.
struct ProbeAPI {
    let appToken: String
    let userToken: String

    struct Resource {
        let json: [String: Any]
        var id: String { json["id"] as? String ?? "" }
        var type: String { json["type"] as? String ?? "" }
        var attributes: [String: Any] { json["attributes"] as? [String: Any] ?? [:] }
        var name: String { attributes["name"] as? String ?? "?" }

        var track: PlayableTrack? {
            guard let kind = PlayableTrack.Kind(rawValue: type) else { return nil }
            let params = (attributes["playParams"] as? [String: Any]).flatMap { p -> PlayableTrack.PlayParams? in
                guard let id = p["id"] as? String, let kind = p["kind"] as? String else { return nil }
                return .init(id: id, kind: kind, catalogID: p["catalogId"] as? String, isLibrary: p["isLibrary"] as? Bool ?? false)
            }
            return PlayableTrack(
                id: id, kind: kind, playParams: params, title: name, artist: attributes["artistName"] as? String ?? "",
                album: attributes["albumName"] as? String ?? "",
                duration: (attributes["durationInMillis"] as? Double).map { $0 / 1000 },
                artworkTemplate: (attributes["artwork"] as? [String: Any])?["url"] as? String
            )
        }
    }

    func get(_ path: String) async throws -> [Resource] {
        var request = URLRequest(url: URL(string: "https://amp-api.music.apple.com" + path)!)
        request.setValue("Bearer \(appToken)", forHTTPHeaderField: "Authorization")
        request.setValue(userToken, forHTTPHeaderField: "Music-User-Token")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        let (data, _) = try await URLSession.shared.data(for: request)
        let body = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (body?["data"] as? [[String: Any]] ?? []).map(Resource.init)
    }

    func recentTracks() async throws -> [Resource] { try await get("/v1/me/recent/played/tracks?limit=10") }
}
