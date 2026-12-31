import Foundation
import Testing

/// Lo transparente que es el cristal se elige en Ajustes del Sistema y el sistema se lo aplica solo a su material. Un
/// desenfoque puesto a mano no lo sigue, y puesto detrás del cristal tapa lo que se ha elegido.
@Suite("El cristal lo decide el sistema")
struct SystemGlassTests {
    /// El velo del minirreproductor no es un control que flota: funde la carátula con los botones y tiene que oscurecerla
    /// siempre lo mismo, porque encima va texto blanco.
    private static let allowed = ["MiniPlayer/MiniPlayerView.swift": 1]

    @Test("Todo lo que flota usa el cristal de Glass.swift, sin materiales ni tintes propios")
    func onlySystemGlass() throws {
        let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = package.appending(path: "Sources/PrestoUI")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 50)
        for file in files {
            let name = String(file.path(percentEncoded: false).dropFirst(sources.path(percentEncoded: false).count).drop { $0 == "/" })
            let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.drop { $0 == " " }.hasPrefix("//") }.joined(separator: "\n")
            #expect(code.matches(of: /\.(ultraThin|thin|regular|thick|ultraThick)Material\b|NSVisualEffectView\(/).count == Self.allowed[name, default: 0], "\(name): desenfoque propio")
            if name != "Support/Glass.swift" { #expect(!code.contains(".glassEffect("), "\(name): usa floatingGlass") }
        }
    }
}
