import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@Suite("Popular songs: what is said")
struct PopularSpeechTests {
    private func value(isPopular: Bool, isFavorite: Bool = false) -> String {
        TrackSpeech.value(.init(TrackRow(id: "1", title: "Faro", artist: "Ana", isExplicit: true, isPopular: isPopular), isFavorite: isFavorite, mark: nil))
    }

    @Test func itIsSaidAfterExplicitAndWithTheStarToo() {
        #expect(value(isPopular: true) == "\(L10n.explicit.text), \(L10n.isPopular.text)")
        #expect(value(isPopular: true, isFavorite: true) == "\(L10n.explicit.text), \(L10n.isPopular.text), \(L10n.isFavorite.text)")
        #expect(value(isPopular: false) == L10n.explicit.text)
    }

    @Test func theLabelThatIdentifiesTheRowStaysTheSame() {
        #expect(TrackSpeech.label(TrackRow(id: "1", title: "Faro", artist: "Ana", isPopular: true)) == "Faro, Ana")
    }
}

@MainActor
@Suite("Popular songs: the mark", .alone)
struct PopularMarkTests {
    private struct Picture: Equatable {
        var width, height: Int
        var pixels: [UInt8]

        /// What differs, in points.
        func difference(from other: Picture) -> CGRect? {
            let changed = stride(from: 0, to: pixels.count, by: 4).filter { at in (0..<4).contains { abs(Int(pixels[at + $0]) - Int(other.pixels[at + $0])) > 12 } }.map { $0 / 4 }
            guard let left = changed.map({ $0 % width }).min(), let right = changed.map({ $0 % width }).max() else { return nil }
            let top = changed[0] / width, bottom = changed[changed.count - 1] / width
            return CGRect(x: Double(left) / scale, y: Double(top) / scale, width: Double(right - left + 1) / scale, height: Double(bottom - top + 1) / scale)
        }
    }

    private nonisolated static let scale = 4.0
    private static let width = 600.0

    private func row(isPopular: Bool, arrivesLate: Bool = false, in route: Route = .album(id: "7", library: false), isFavorite: Bool = false, canEdit: Bool = true, isFocused: Bool = false, textScale: CGFloat = 1) throws -> Picture {
        let source = RecordingSource()
        source.canEditLibrary = canEdit
        source.favorites?.set(track: "1", isFavorite)
        source.favorites?.setPopular(track: "1", isPopular && arrivesLate)
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let track = TrackRow(id: "1", number: 12, title: "Faro", artist: "Ana", durationMs: 200_000, isPopular: isPopular && !arrivesLate)
        let style = TrackRowStyle.detail(DetailHeader(title: "Costa", subtitle: "Ana"), tracks: [track], isWide: true, textScale: textScale)
        let page = PageModel(route: route, source: source)
        if isFocused { page.click(0) }
        let view = TrackRowView(track: track, index: 0, style: style, page: page, isLast: true)
            .frame(width: Self.width).environment(root).environment(\.textScale, textScale).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = Self.scale
        let image = try #require(renderer.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes {
            let canvas = try #require(CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Picture(width: image.width, height: image.height, pixels: pixels)
    }

    /// Everything else stays on the same pixels: the number, the title and the height of the row.
    @Test(arguments: [1, 1.5, 2.5]) func onlyTheDotChanges(textScale: CGFloat) throws {
        let plain = try row(isPopular: false, textScale: textScale), popular = try row(isPopular: true, textScale: textScale)
        #expect(plain.width == popular.width && plain.height == popular.height)
        let dot = try #require(popular.difference(from: plain))
        let side = TrackColumns.popular * TrackColumns.starScale(textScale), edge = TrackRowStyle.detailMargin
        #expect(abs(dot.width - side) <= 0.5 && abs(dot.height - side) <= 0.5, "\(dot)")
        #expect(dot.minX >= edge && dot.maxX <= edge + TrackColumns.inset, "left of the number: \(dot)")
        #expect(abs(dot.midY - Double(plain.height) / Self.scale / 2) <= 0.5, "\(dot)")
    }

    @Test func inAnAlbumOfTheLibraryItIsTheSameAndInAListThereIsNone() throws {
        let album = Route.album(id: "l.7", library: true)
        #expect(try row(isPopular: true, arrivesLate: true, in: album) == row(isPopular: true))
        #expect(try row(isPopular: true, arrivesLate: true, in: album, isFavorite: true) == row(isPopular: false, isFavorite: true), "the star wins")
        #expect(try row(isPopular: true, arrivesLate: true, in: .librarySongs) == row(isPopular: false, in: .librarySongs), "it stands out in its album, not everywhere")
    }

    /// A symbol asks for 3:1. On a white and on a dark page, on the color of a light and of a dark cover, and more with
    /// Increase Contrast.
    @Test(arguments: [ColorScheme.light, .dark]) func itIsReadable(scheme: ColorScheme) throws {
        func contrast(cover: String? = nil, increased: Bool = false) throws -> Double {
            let palette = try cover.map { try #require(CoverPalette(HexColor($0), in: scheme)) }
            let page = try palette?.background ?? #require(HexColor(scheme == .light ? "FFFFFF" : "1E1E1E"))
            let view = Circle().fill(RowInk.detail).frame(width: 6, height: 6).background(page.color)
                .environment(\.coverPalette, palette).environment(\.colorScheme, scheme).environment(\._colorSchemeContrast, increased ? .increased : .standard)
            let image = try #require(ImageRenderer(content: view).cgImage)
            let dot = try #require(NSBitmapImageRep(cgImage: image).colorAt(x: 3, y: 3)?.usingColorSpace(.sRGB))
            return HexColor(red: dot.redComponent, green: dot.greenComponent, blue: dot.blueComponent).contrast(with: page)
        }
        let plain = try contrast(), increased = try contrast(increased: true)
        #expect(plain >= 3 && increased > plain, "\(plain), \(increased)")
        for cover in ["F4E9D8", "E08E27", "17103A"] { #expect(try contrast(cover: cover) >= 3, "\(cover)") }
    }

    /// They share the place, and the star wins.
    @Test func aStarTakesItsPlace() throws {
        #expect(try row(isPopular: true, isFavorite: true) == row(isPopular: false, isFavorite: true))
        #expect(try row(isPopular: true, isFocused: true) == row(isPopular: false, isFocused: true), "the one to mark it, in the row last clicked")
        #expect(try row(isPopular: true, canEdit: false, isFocused: true) != row(isPopular: false, canEdit: false, isFocused: true), "without a star to show, the dot stays")
    }
}

extension MountedTests {
    @MainActor struct PopularMarkElementTests {
        @Test func itAddsNothingForVoiceOverToWalkThrough() async throws {
            func elements(isPopular: Bool) async -> (count: Int, value: String?) {
                let source = RecordingSource(), route = Route.album(id: "7", library: false)
                source.canEditLibrary = true
                let track = TrackRow(id: "1", number: 1, title: "Faro", artist: "Ana", isPopular: isPopular)
                let style = TrackRowStyle.detail(DetailHeader(title: "Costa", subtitle: "Ana"), tracks: [track], isWide: true, textScale: 1)
                let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
                let view = TrackRowView(track: track, index: 0, style: style, page: PageModel(route: route, source: source), isLast: true).environment(root)
                let mounted = Mounted(view, size: CGSize(width: 600, height: 60), isAccessible: true)
                defer { mounted.close() }
                await mounted.settle()
                return (mounted.elements.count, mounted.element("Faro, Ana")?.value)
            }
            let plain = await elements(isPopular: false), popular = await elements(isPopular: true)
            #expect(plain.count == popular.count)
            #expect(popular.value == L10n.isPopular.text, "\(popular.value ?? "no element")")
        }

        /// In an album of the library it is known after the rows are on screen.
        @Test func aDotThatArrivesLateOnlyChangesItsPlace() async throws {
            let source = RecordingSource(), route = Route.album(id: "l.7", library: true)
            source.canEditLibrary = true
            let tracks = (1...5).map { (number: Int) in TrackRow(id: "i.\(number)", number: number, title: "Faro \(number)", artist: "Ana") }
            source.page = .detail(DetailHeader(title: "Costa", subtitle: "Ana"), tracks: tracks, more: [])
            let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
            let page = root.page(for: root.navigation.current)
            page.say = { _ in }
            let mounted = Mounted(PageView(page: page).environment(root), size: CGSize(width: 1000, height: 800), isAccessible: true)
            defer { mounted.close() }
            await mounted.settle(10)
            page.click(3)
            await mounted.settle(5)
            func row(_ number: Int) throws -> (value: String, frame: CGRect) {
                let element = try #require(mounted.element("Faro \(number), Ana"))
                return (element.value, element.frame)
            }
            let before = try (1...5).map(row), count = mounted.elements.count, selected = page.selection
            #expect(!before.contains { $0.value.contains(L10n.isPopular.text) })

            // The counter is shared with the tests running at the same time: it is not reset, and something else may add to it in between. If
            // the row were really made again, it would be wrong every time.
            var counts: [String: Int] = [:]
            for _ in 0..<10 {
                source.favorites?.setPopular(track: "i.2", false)
                await mounted.settle(5)
                let start = BodyCount.counts
                source.favorites?.setPopular(track: "i.2", true)
                await mounted.settle(5)
                counts = BodyCount.counts.map { ($0, $1 - (start[$0] ?? 0)) }.reduce(into: [:]) { if $1.1 != 0 { $0[$1.0] = $1.1 } }
                if Set(counts.keys).isSubset(of: ["TrackFavoriteStar", "TrackSpeech"]) { break }
            }
            #expect(Set(counts.keys).isSubset(of: ["TrackFavoriteStar", "TrackSpeech"]) && counts["TrackFavoriteStar"] == 1, "\(counts)")

            let after = try (1...5).map(row)
            #expect(after[1].value == L10n.isPopular.text)
            #expect(after.map(\.frame) == before.map(\.frame) && mounted.elements.count == count && page.selection == selected)
            for other in [0, 2, 3, 4] { #expect(after[other].value == before[other].value) }
        }
    }
}
