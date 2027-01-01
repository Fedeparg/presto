import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
@Suite("Ancho de la barra lateral", .alone)
struct SidebarWidthTests {
    /// Lo que quitan las barras de desplazamiento cuando están siempre a la vista.
    private static let scroller: CGFloat = 18
    private static let sections: [L10n] = [
        .search, .home, .browse, .radio, .pins, .recentlyAdded, .artists, .albums, .songs, .musicVideos, .madeForYou, .allPlaylists,
    ]

    private func names(_ language: String) throws -> [String] {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/PrestoUI/Resources/\(language).lproj/Localizable.strings")
        let texts = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: String])
        return try Self.sections.map { try #require(texts[$0.rawValue]) }
    }

    /// Dónde acaba el nombre de una fila marcada, en puntos. Se mira en la barra pintada, sin enseñarla: es la
    /// última fila, y el texto, lo único claro.
    private func end(of name: String, width: CGFloat) async throws -> CGFloat {
        let source = RecordingSource(), route = Route.playlist(id: "p.1", library: true)
        source.sidebar = SidebarContents(playlists: [SidebarPlaylist(id: "p.1", name: name, route: route)], pins: [])
        let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
        let view = NSHostingView(rootView: SidebarView(root: root).environment(root).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 900), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        for _ in 0..<8 {
            view.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
        view.appearance = NSAppearance(named: .darkAqua)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / width
        let image = try #require(bitmap.cgImage), (wide, high) = (image.width, image.height)
        var gray = [UInt8](repeating: 0, count: wide * high)
        gray.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
        }
        func isText(_ x: Int, _ y: Int) -> Bool { gray[y * wide + x] > 100 }
        let columns = Array(stride(from: wide - 1, to: 0, by: -1))
        let bottom = try #require(stride(from: high - 1, to: 0, by: -1).first { y in columns.contains { isText($0, y) } })
        let last = try #require(columns.first { x in (bottom - Int(12 * scale)...bottom).contains { isText(x, $0) } })
        return CGFloat(last) / scale
    }

    @Test(arguments: ["es", "en"]) func ningunaSecciónSeCorta(_ language: String) async throws {
        let width = SidebarRowSize.medium.columnWidth - Self.scroller
        for name in try names(language) where name.count > 10 {
            let (inBar, whole) = try await (end(of: name, width: width), end(of: name, width: 400))
            #expect(abs(inBar - whole) < 1, "\(name): \(inBar) de \(whole)")
        }
    }

    /// Que lo de arriba se entera de los puntos suspensivos.
    @Test func unNombreLargoSíSeCorta() async throws {
        let name = "Una playlist con un nombre larguísimo"
        let (inBar, whole) = try await (end(of: name, width: SidebarRowSize.medium.columnWidth), end(of: name, width: 400))
        #expect(inBar < whole - 20)
    }
}
