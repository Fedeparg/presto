import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// La tabla de Canciones: sus filas son un dibujo, así que todo lo que se hace con ellas se mira aparte.
@MainActor
@Suite("La tabla de Canciones", .serialized)
struct SongsPageTests {
    private let source = RecordingSource(), tracks = (0..<200).map { TrackRow(id: "\($0)", title: "Tema \($0)", artist: "Ana", album: "Costa", durationMs: 61_000) }

    private func mount(isAccessible: Bool = false) -> (mounted: Mounted, root: RootModel, page: PageModel) {
        source.page = .tracks(title: "Canciones", tracks)
        let root = RootModel(source: source, initialRoute: .librarySongs, isDebugPanelVisible: false, defaults: .temporary()), page = root.page(for: root.navigation.current)
        return (Mounted(SongsPage(title: "Canciones", tracks: tracks, page: page).environment(root), isAccessible: isAccessible), root, page)
    }

    /// Centro de una fila con la tabla al principio, desde arriba.
    private func middle(_ row: Int) -> CGFloat { SongColumns.headerHeight(1) + (CGFloat(row) + 0.5) * SongColumns.rowHeight(1) }

    /// Mientras alguien teclea en otra app el sistema esconde el puntero, y SwiftUI no atiende a ningún ratón: se insiste.
    private func point(_ mounted: Mounted, at row: Int, until condition: () -> Bool) async -> Bool {
        for turn in 0..<150 {
            mounted.point(at: CGPoint(x: 300 + CGFloat(turn % 2), y: 600 - middle(row)))
            await mounted.settle(5)
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func quiet() async { #expect(await eventually { !MotionSettings.shared.hasScrolled(within: HoverGate.pause) }) }

    @Test func conElRatónEncimaSePreparaLaSuyaYTieneSuMenú() async {
        let (mounted, _, _) = mount()
        defer { mounted.close() }
        #expect(await mounted.until { !source.askedTracks.isEmpty })
        await quiet()
        #expect(await point(mounted, at: 5) { source.prepared == ["5"] })
        #expect(await mounted.until { !mounted.menu(x: 300, y: middle(5)).isEmpty })
        #expect(await point(mounted, at: 9) { source.prepared == ["5", "9"] })
        // The counter belongs to every test, and another one may set it to zero after this row has got its buttons: each new row gets its own.
        var row = 10
        while BodyCount.counts["SongHands", default: 0] == 0, row < 20 {
            _ = await point(mounted, at: row) { source.prepared.last == "\(row)" }
            row += 1
        }
        #expect(BodyCount.counts["SongHands", default: 0] > 0)
    }

    @Test func mientrasSeMueveNoSePreparaNada() async {
        let (mounted, _, _) = mount()
        defer { mounted.close() }
        #expect(await mounted.until { !source.askedTracks.isEmpty })
        MotionSettings.shared.scrolled(at: .now + .seconds(3600))
        mounted.point(at: CGPoint(x: 300, y: 600 - middle(5)))
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        #expect(source.prepared.isEmpty)
        MotionSettings.shared.scrolled()
        #expect(await point(mounted, at: 5) { source.prepared == ["5"] }, "al pararse, la que haya quedado debajo")
    }

    /// The real keys: ⌘A chooses the whole list, whatever is drawn of it, and ⇧⌘A none.
    @Test func theKeysChooseAllAndNone() async throws {
        let (mounted, _, page) = mount()
        defer { mounted.close() }
        page.say = { _ in }
        func key(_ text: String, _ modifiers: NSEvent.ModifierFlags) throws {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mounted.window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0
            ))
            mounted.window.sendEvent(event)
        }
        #expect(await mounted.until { !source.askedTracks.isEmpty })
        // Choosing one gives the list the keyboard.
        page.click(3)
        await mounted.settle(10)
        for letter in ["a", "A"] {
            try key("a", .command)
            #expect(await mounted.until { page.selection.count == tracks.count })
            try key(letter, [.command, .shift])
            #expect(await mounted.until { page.selection.isEmpty })
        }
    }

    /// Elegir repinta los trozos que cambian, y elegirlas todas, los que se ven. Como el contador es de todas las pruebas, se
    /// repite hasta que sale.
    @Test func elegirSoloRepintaLoQueCambia() async {
        let (mounted, _, page) = mount()
        defer { mounted.close() }
        page.say = { _ in }
        #expect(await mounted.until { !source.askedTracks.isEmpty })
        func drawn(by act: () -> Void, _ isRight: (Int) -> Bool) async -> Int {
            var count = 0
            for _ in 0..<10 {
                page.clearSelection()
                page.click(1)
                await mounted.settle(3)
                let before = BodyCount.counts["SongDrawing", default: 0]
                act()
                await mounted.settle(5)
                count = BodyCount.counts["SongDrawing", default: 0] - before
                if isRight(count) { break }
            }
            return count
        }
        let one = await drawn(by: { page.click(9) }) { $0 == 2 }, all = await drawn(by: { page.selectAll(count: 200) }) { (5..<15).contains($0) }
        #expect(one == 2 && (5..<15).contains(all), "\(one), \(all)")
    }

    /// Laying out the texts is most of what a drawing costs, and choosing rows only changes their color.
    @Test func choosingAllLaysOutNoTextAgain() async {
        let (mounted, _, page) = mount()
        defer { mounted.close() }
        page.say = { _ in }
        #expect(await mounted.until { !source.askedTracks.isEmpty && BodyCount.counts["SongText", default: 0] > 0 })
        await mounted.settle(10)
        // The counters are shared with the other tests: once is enough.
        var results: [(drawings: Int, texts: Int)] = []
        for _ in 0..<10 {
            page.clearSelection()
            await mounted.settle(3)
            let before = BodyCount.counts
            page.selectAll(count: 200)
            await mounted.settle(5)
            func new(_ name: String) -> Int { BodyCount.counts[name, default: 0] - before[name, default: 0] }
            results.append((new("SongDrawing"), new("SongText")))
            if results.last! == (results.last!.drawings, 0), results.last!.drawings >= 5 { break }
        }
        #expect(results.last.map { $0.drawings >= 5 && $0.texts == 0 } == true, "\(results)")
    }

    /// What was filtered had fewer rows: the place to go to is counted with all of them.
    @Test func clearingTheFilterGoesToTheChosenSong() async throws {
        source.page = .tracks(title: "Canciones", tracks)
        let root = RootModel(source: source, initialRoute: .librarySongs, isDebugPanelVisible: false, defaults: .temporary()), page = root.page(for: root.navigation.current)
        page.say = { _ in }
        page.activate(paint: nil)
        let mounted = Mounted(PageStateView(page: page).environment(root))
        defer { mounted.close() }
        #expect(await mounted.until { !source.askedTracks.isEmpty })
        await mounted.settle()
        let scroll = try #require(mounted.views(NSScrollView.self).max { $0.frame.height < $1.frame.height })
        func isInView(_ row: Int) -> Bool {
            let seen = scroll.contentView.bounds, top = CGFloat(row) * SongColumns.rowHeight(1)
            return seen.minY + scroll.contentInsets.top <= top && top + SongColumns.rowHeight(1) <= seen.maxY
        }
        for (text, place) in [("Tema 12", 5), ("Tema 150", 0)] {
            page.filter(text)
            #expect(await mounted.until { page.shown?.tracks.count ?? 200 < 20 })
            await mounted.settle()
            let row = try #require(page.shown.flatMap { Int($0.tracks[place].id) })
            #expect(row > 100)
            page.click(place)
            page.filter("")
            #expect(await mounted.until { page.selectedTrack == row && page.shown?.tracks.count == 200 })
            #expect(await mounted.until { isInView(row) }, "\(row), at \(scroll.contentView.bounds.minY)")
        }
    }

    /// Solo se monta lo que se ve, tenga la biblioteca lo que tenga.
    @Test func soloSePidenLasQueSeVen() async {
        let (mounted, _, _) = mount()
        defer { mounted.close() }
        #expect(await mounted.until { !source.askedTracks.isEmpty })
        await mounted.settle()
        #expect(source.askedTracks.count < 60, "\(source.askedTracks.count)")
    }

    @Test func voiceOverLeeCadaFilaYLasCabecerasOrdenan() async throws {
        let (mounted, _, page) = mount(isAccessible: true)
        defer { mounted.close() }
        #expect(await mounted.until { mounted.elements.contains { $0.label.contains("Tema 3") && $0.label.contains("Ana") } })
        let row = try #require(mounted.elements.first { $0.label.contains("Tema 3") })
        #expect(!row.actions.isEmpty, "lo que se hace con ella, sin el ratón")
        #expect(row.frame.height == SongColumns.rowHeight(1))
        #expect(row.perform(L10n.selectionAdd.text))
        #expect(page.selection.rows == [3])
        // The header starts as plain titles.
        #expect(await mounted.until { mounted.element("\(L10n.sortBy.text) \(L10n.columnArtist.text)") != nil })
        let artist = try #require(mounted.element("\(L10n.sortBy.text) \(L10n.columnArtist.text)"))
        artist.press()
        #expect(await mounted.until { page.request.sort == ListSort(.artist) })
        mounted.element("\(L10n.sortBy.text) \(L10n.columnArtist.text)")?.press()
        #expect(await mounted.until { page.request.sort == ListSort(.artist, reversed: true) })
    }

    @Test func withVoiceOverEachRowOpensItsMenu() async throws {
        source.page = .tracks(title: "Canciones", tracks)
        let root = RootModel(source: source, initialRoute: .librarySongs, isDebugPanelVisible: false, defaults: .temporary()), page = root.page(for: root.navigation.current)
        let mounted = Mounted(SongsPage(title: "Canciones", tracks: tracks, page: page).environment(root).environment(\.offersEveryMenuAction, true), isAccessible: true)
        defer { mounted.close() }
        #expect(await mounted.until { mounted.elements.contains { $0.label.contains("Tema 3") } })
        let row = try #require(mounted.elements.first { $0.label.contains("Tema 3") })
        #expect(row.opensMenu)
        #expect(row.actions.contains { $0.name == L10n.playNext.text } && row.actions.contains { $0.name == L10n.selectionAdd.text }, "without losing its actions")
    }

    // MARK: Dónde está cada cosa

    private func place(offset: CGFloat = 0) -> SongPlace {
        let place = SongPlace()
        place.measure(count: 1000, rowHeight: 24)
        place.look(.init(offset: offset, height: 480), hasMoved: false)
        place.origin = CGPoint(x: 200, y: 80 - offset)
        return place
    }

    @Test func deUnPuntoSeSabeLaFila() {
        #expect(place().row(at: CGPoint(x: 300, y: 80)) == 0)
        #expect(place().row(at: CGPoint(x: 300, y: 80 + 24 * 7 + 1)) == 7)
        #expect(place(offset: 2400).row(at: CGPoint(x: 300, y: 81)) == 100)
        #expect(place(offset: 2400).row(at: CGPoint(x: 300, y: 79)) == nil, "eso es la cabecera")
        #expect(place().row(at: CGPoint(x: 100, y: 90)) == nil, "eso es la barra lateral")
        #expect(place(offset: 23_600).row(at: CGPoint(x: 300, y: 481)) == nil, "detrás de la última")
    }

    @Test func soloSeMueveLoJustoParaVerla() {
        let place = place(offset: 2400)
        #expect(place.offset(toSee: 105, centered: false) == nil)
        #expect(place.offset(toSee: 99, centered: false) == CGFloat(99 * 24))
        #expect(place.offset(toSee: 120, centered: false) == CGFloat(121 * 24 - 480))
        #expect(place.offset(toSee: 500, centered: true) == CGFloat(500 * 24 + 12 - 240))
        #expect(place.offset(toSee: 0, centered: true) == 0)
        #expect(place.offset(toSee: 999, centered: true) == CGFloat(24_000 - 480))
    }

    /// Los dibujos puestos son siempre los mismos y cubren lo que se ve, con algo de margen.
    @Test func losDibujosSeReutilizan() {
        let place = place()
        #expect(place.slots.map(\.block) == Array(0..<5), "al abrir, solo los que se ven")
        place.track()
        let slots = place.slots
        for offset in stride(from: CGFloat(0), through: 23_520, by: 208) {
            let before = slots.map(\.block)
            place.look(.init(offset: offset, height: 480), hasMoved: false)
            let shown = Set(slots.map(\.block)), needed = Int(offset / 96)...Int(min(23_999, offset + 479) / 96)
            #expect(place.slots.elementsEqual(slots) { $0 === $1 } && shown.count == slots.count && needed.allSatisfy(shown.contains), "\(offset)")
            #expect(zip(before, slots).count { $0 != $1.block } <= 3, "solo cambian los que salen")
        }
        #expect(slots.count <= 10)
        place.measure(count: 3, rowHeight: 24)
        #expect(place.slots.map(\.block) == [0])
        place.measure(count: 0, rowHeight: 24)
        #expect(place.slots.isEmpty)
    }

    /// Al saltar, lo que hay que ver está puesto en la misma pasada: si no, se vería un hueco.
    @Test func alSaltarNoQuedaHueco() async throws {
        let (mounted, _, _) = mount()
        defer { mounted.close() }
        #expect(await mounted.until { !source.askedTracks.isEmpty })
        await mounted.settle()
        let scroll = try #require(mounted.views(NSScrollView.self).first), asked = source.askedTracks.count
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 3000 - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        #expect(Set(source.askedTracks.dropFirst(asked)).isSuperset(of: (126..<145).map(String.init)))
    }

    @Test func losTrozosTienenTodasLasFilas() {
        for count in [0, 1, 4, 5, 3001] { #expect((0..<SongBlock.count(count)).flatMap { SongBlock.rows($0, of: count) } == Array(0..<count)) }
    }
}

extension MountedTests {
    /// The table hears every click in the window before the window does. Only its own are its business.
    @MainActor struct SongsPageClicksTests {
        @Test func aClickOnSomethingElsePreparesNoSong() async throws {
            let source = RecordingSource()
            source.page = .tracks(title: "Canciones", (0..<200).map { TrackRow(id: "\($0)", title: "Tema \($0)", artist: "Ana", album: "Costa", durationMs: 61_000) })
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: false, duration: 200))
            let mounted = Mounted(RootView(source: source, initialRoute: .librarySongs, player: player, search: source).defaultAppStorage(.temporary()), size: CGSize(width: 1500, height: 700))
            defer { mounted.close() }
            #expect(await mounted.until { UIAutomation.root?.player === player && !source.askedTracks.isEmpty })
            let root = try #require(UIAutomation.root)
            mounted.orderUnseen()
            await mounted.settle(20)

            /// From the bottom left, as the system counts.
            func click(_ x: CGFloat, _ y: CGFloat) async {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(
                        with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mounted.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    ) { NSApp.sendEvent(event) }
                }
                await mounted.settle()
            }
            func isList(_ x: CGFloat, _ y: CGFloat) -> Bool { mounted.window.contentView?.hitTest(CGPoint(x: x, y: y)) is NSTableView }

            await click(600, 400)
            let first = source.prepared
            #expect(first.count == 1, "one of its own")
            await click(850, 50)
            #expect(source.prepared == first, "the capsule")
            root.toggleQueue()
            #expect(await mounted.until { isList(1400, 300) })
            await click(1400, 300)
            #expect(source.prepared == first, "the queue")
            root.openNowPlaying()
            #expect(await mounted.until { root.nowPlaying.covers })
            await click(600, 200)
            #expect(source.prepared == first, "Now Playing")
            root.closeFullScreenLyrics()
            #expect(await mounted.until { !root.nowPlaying.isMounted })
            await click(600, 250)
            #expect(source.prepared.count == 2, "and its own again")
        }
    }
}
