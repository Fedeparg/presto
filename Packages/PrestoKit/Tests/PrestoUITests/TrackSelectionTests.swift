import SwiftUI
import Testing
@testable import PrestoUI

/// Una fuente que no tiene nada: aquí el contenido lo pone cada prueba.
@MainActor
private final class Source: PageSource {
    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}

private func songs(_ ids: String) -> [TrackRow] { ids.map { TrackRow(id: String($0), title: String($0), artist: "Ana") } }

@Suite("Selección: qué hace cada gesto")
struct TrackSelectionTests {
    /// Las filas que quedan tras estos pasos.
    private func rows(_ steps: (inout TrackSelection) -> Void) -> [Int] {
        var selection = TrackSelection()
        steps(&selection)
        return Array(selection.rows)
    }

    @Test func unClicEligeSoloEsa() {
        #expect(rows { $0.select(3) } == [3])
        #expect(rows { $0.select(3); $0.toggle(5); $0.select(1) } == [1])
    }

    @Test func comandoClicAñadeYQuita() {
        #expect(rows { $0.select(3); $0.toggle(5) } == [3, 5])
        #expect(rows { $0.select(3); $0.toggle(5); $0.toggle(3) } == [5])
        #expect(rows { $0.toggle(2) } == [2], "sin nada elegido, la elige")
        #expect(rows { $0.select(3); $0.toggle(3) } == [], "la única también se puede quitar")
    }

    @Test func mayúsculasClicExtiendeDesdeDondeSeEmpezó() {
        #expect(rows { $0.select(3); $0.extend(to: 6) } == [3, 4, 5, 6])
        #expect(rows { $0.select(3); $0.extend(to: 1) } == [1, 2, 3])
        #expect(rows { $0.select(3); $0.extend(to: 6); $0.extend(to: 4) } == [3, 4], "el tramo de antes se suelta")
        #expect(rows { $0.select(3); $0.extend(to: 6); $0.extend(to: 1) } == [1, 2, 3], "y al otro lado, igual")
        #expect(rows { $0.extend(to: 4) } == [0, 1, 2, 3, 4], "sin nada elegido, desde la primera")
    }

    @Test func extenderNoSueltaLoAñadidoAparte() {
        #expect(rows { $0.select(0); $0.toggle(5); $0.extend(to: 7) } == [0, 5, 6, 7])
        #expect(rows { $0.select(0); $0.toggle(5); $0.extend(to: 7); $0.extend(to: 6) } == [0, 5, 6])
    }

    /// Lo que hace una `NSTableView` de macOS 27 con los mismos clics: se comprobó con una de verdad, cinco
    /// veces cada caso.
    @Test func losCasosRarosSonLosDeUnaTablaDelSistema() {
        func after(_ steps: String) -> [Int] {
            rows { selection in
                for step in steps.split(separator: " ") {
                    let row = Int(step.trimmingCharacters(in: ["⌘", "⇧"]))!
                    if step.hasPrefix("⌘") { selection.toggle(row) } else if step.hasPrefix("⇧") { selection.extend(to: row) } else { selection.select(row) }
                }
            }
        }
        // Tras quitar una con ⌘ se extiende desde la última de las que quedan.
        #expect(after("1 ⌘3 ⌘1 ⇧6") == [3, 4, 5, 6])
        #expect(after("2 ⌘5 ⌘8 ⌘5 ⇧4") == [2, 4, 5, 6, 7, 8])
        #expect(after("2 ⌘5 ⌘8 ⌘5 ⇧10") == [2, 8, 9, 10])
        #expect(after("2 ⌘5 ⌘8 ⌘5 ⇧0") == [0, 1, 2, 3, 4, 5, 6, 7, 8])
        #expect(after("3 ⇧6 ⌘4 ⇧8") == [3, 6, 7, 8])
        #expect(after("3 ⇧6 ⌘4 ⇧1") == [1, 2, 3, 4, 5, 6])
        // Los tramos que se pisan se sueltan enteros; los que solo se tocan, no.
        #expect(after("3 ⌘5 ⌘4 ⇧7") == [4, 5, 6, 7])
        #expect(after("3 ⇧6 ⌘8 ⇧5") == [5, 6, 7, 8])
        #expect(after("0 ⌘3 ⇧1") == [0, 1, 2, 3])
        #expect(after("0 ⌘3 ⇧1 ⇧2") == [2, 3])
        #expect(after("⇧4 ⇧2") == [0, 1, 2])
    }

    @Test func quitarConComandoDejaElMandoEnLaÚltimaQueQueda() {
        var selection = TrackSelection(2)
        for row in [5, 8, 5] { selection.toggle(row) }
        #expect(selection.cursor == 8 && selection.anchor == 8)
        selection.toggle(8)
        selection.toggle(2)
        #expect(selection.isEmpty && selection.cursor == 2, "sin ninguna, las flechas siguen desde donde se estaba")
    }

    @Test func elegirlasTodasYNinguna() {
        #expect(rows { $0.selectAll(count: 4) } == [0, 1, 2, 3])
        #expect(rows { $0.selectAll(count: 0) } == [])
        #expect(rows { $0.selectAll(count: 4); $0.clear() } == [])
        #expect(rows { $0.selectAll(count: 4); $0.toggle(1) } == [0, 2, 3])
        #expect(rows { $0.selectAll(count: 4); $0.extend(to: 2) } == [0, 1, 2], "⇧↑ después de ⌘A quita la última")
    }

    /// Elegir una lista de miles es apuntar un tramo, no miles de números.
    @Test func elegirlasTodasNoDependeDeCuántasHaya() {
        var selection = TrackSelection()
        selection.selectAll(count: 1_000_000)
        #expect(selection.count == 1_000_000 && selection.rows.rangeView.count == 1)
        #expect(selection.contains(999_999) && !selection.contains(1_000_000) && !selection.contains(-1))
    }

    @Test func laQueMandaEsLaÚltimaTocada() {
        var selection = TrackSelection()
        #expect(selection.focused == nil && selection.revealed == nil)
        selection.select(3)
        selection.extend(to: 6)
        #expect(selection.focused == 6 && selection.revealed == 6)
        selection.toggle(6)
        #expect(selection.focused == 5 && selection.revealed == nil, "ya no está elegida: la última que queda, sin moverse hasta ella")
        selection.selectAll(count: 20)
        #expect(selection.focused == 5 && selection.revealed == nil, "⌘A no mueve la lista ni cambia la que manda")
        #expect(selection.cursor == 19, "pero las flechas siguen desde la última")
        #expect(selection.relocated(from: Array(0..<20), to: Array(-1..<20)).focused == 6)
        selection.extend(to: 18)
        #expect(selection.focused == 18 && selection.revealed == 18)
        selection.clear()
        selection.selectAll(count: 20)
        #expect(selection.focused == 19, "sin ninguna antes, la última")
    }

    // MARK: Cuando la lista cambia

    private func relocated(_ rows: IndexSet, _ old: String, _ new: String, cursor: Int? = nil) -> TrackSelection {
        TrackSelection(rows: rows, cursor: cursor).relocated(from: Array(old), to: Array(new))
    }

    @Test func sigueALasCancionesYNoALasFilas() {
        #expect(relocated([1, 2], "abcd", "xabcd").rows == [2, 3])
        #expect(relocated([1, 2], "abcd", "acbd").rows == [1, 2])
        #expect(relocated([0, 3], "abcd", "dcba").rows == [0, 3])
        #expect(relocated([1, 2], "abcd", "abd").rows == [1], "la que ya no está se suelta")
        #expect(relocated([1], "abcd", "acd").isEmpty)
        #expect(relocated([1, 2], "abcd", "abcdef").rows == [1, 2], "llegan más por debajo")
        #expect(relocated([1], "ab", "").isEmpty)
    }

    @Test func laÚltimaTocadaTambiénSigueASuCanción() {
        let selection = relocated([1, 2], "abcd", "xabcd", cursor: 2)
        #expect(selection.cursor == 3 && selection.focused == 3 && selection.anchor == 2)
        // Si se ha ido, manda la primera de las que quedan.
        #expect(relocated([1, 2], "abcd", "abd", cursor: 2).focused == 1)
    }

    /// En una playlist la misma canción puede salir varias veces.
    @Test func deUnaRepetidaSigueElegidaUnaSola() {
        #expect(relocated([2], "aba", "xaba").rows == [1], "no se sabe cuál era: la primera")
        #expect(relocated([2], "aba", "aba").rows == [2])
        #expect(relocated([0, 1], "aba", "aca").rows == [0], "la copia no elegida no entra")
        #expect(relocated([0, 2], "aba", "xaba").rows == [1, 3])
    }

    // MARK: Teclas y clics

    @Test func lasTeclasDelRatón() {
        #expect(DoubleTapDetector.kind(shift: false, command: false) == .plain)
        #expect(DoubleTapDetector.kind(shift: false, command: true) == .toggle)
        #expect(DoubleTapDetector.kind(shift: true, command: false) == .extend)
        #expect(DoubleTapDetector.kind(shift: true, command: true) == .toggle)
    }

    /// Solo dos clics sin teclas reproducen.
    @Test func elegirConTeclasNuncaEsUnDobleClic() {
        func doubles(_ kinds: TrackClick...) -> [Bool] {
            var detector = DoubleTapDetector()
            return kinds.enumerated().map { detector.click($1, on: "A", at: Double($0) * 0.1, within: 0.5) }
        }
        #expect(doubles(.plain, .plain) == [false, true])
        #expect(doubles(.toggle, .toggle) == [false, false])
        #expect(doubles(.extend, .extend) == [false, false])
        #expect(doubles(.plain, .toggle, .plain) == [false, false, false])
        #expect(doubles(.toggle, .plain, .plain) == [false, false, true])
    }

    private func step(_ key: KeyEquivalent, _ modifiers: EventModifiers = [], from row: Int?, count: Int = 5, rows: Int? = nil) -> [Int]? {
        TrackKeys.step(key, modifiers, from: row.map { TrackSelection($0) } ?? TrackSelection(), count: count, rows: rows).map { [$0.row, $0.extends ? 1 : 0] }
    }

    @Test func lasFlechasMuevenYConMayúsculasExtienden() {
        #expect(step(.downArrow, from: 2) == [3, 0] && step(.upArrow, from: 2) == [1, 0])
        #expect(step(.downArrow, .shift, from: 2) == [3, 1] && step(.upArrow, [.shift, .numericPad], from: 2) == [1, 1])
        #expect(step(.downArrow, .shift, from: 4) == [4, 1], "en el borde se queda")
        #expect(step(.downArrow, .command, from: 2) == nil, "⌘↓ es del volumen")
        #expect(step(.rightArrow, from: 2) == nil && step(.leftArrow, .shift, from: 2) == nil, "una lista no tiene lados")
        #expect(step(.rightArrow, .shift, from: 0, rows: 3) == [3, 1], "en columnas, sí")
        #expect(step(.downArrow, from: nil) != nil && step(.downArrow, from: nil, count: 0) == nil)
        #expect(step(.downArrow, from: 30) == [4, 0], "la lista ha encogido")
        #expect(step("x", from: 2) == nil)
    }

    @Test func comandoAEsSoloEso() {
        #expect(TrackKeys.isSelectAll(.command) && TrackKeys.isSelectAll([.command, .capsLock]))
        for other: EventModifiers in [[], .shift, [.command, .shift], [.command, .option], [.command, .control]] { #expect(!TrackKeys.isSelectAll(other)) }
    }

    @Test func introReproduceLaPrimeraQueSePueda() {
        var list = songs("abc")
        list[0].isPlayable = false
        #expect(TrackKeys.played(TrackSelection(), in: list) == nil)
        #expect(TrackKeys.played(TrackSelection(2), in: list)?.id == "c")
        #expect(TrackKeys.played(TrackSelection(rows: [0, 1, 2], cursor: 2), in: list)?.id == "b")
        #expect(TrackKeys.played(TrackSelection(0), in: list)?.id == "a", "ninguna se puede: quien reproduce sabrá qué hacer")
        #expect(TrackKeys.played(TrackSelection(9), in: list) == nil)
    }

    // MARK: Lo que se ve y lo que se oye

    @Test func lasSeguidasFormanUnBloque() {
        func radii(_ above: Bool, _ below: Bool) -> [CGFloat] {
            let radii = SelectionBackground.radii(joinsAbove: above, joinsBelow: below)
            return [radii.topLeading, radii.topTrailing, radii.bottomLeading, radii.bottomTrailing]
        }
        let round = SelectionBackground.radius
        #expect(radii(false, false) == [round, round, round, round])
        #expect(radii(true, false) == [0, 0, round, round] && radii(false, true) == [round, round, 0, 0] && radii(true, true) == [0, 0, 0, 0])
    }

    @Test func seDiceCuántasHaySinRepetirLoQueYaSeOye() {
        #expect(SelectionSpeech.announcement(from: 0, to: 1) == nil, "al elegir una ya se oye la fila")
        #expect(SelectionSpeech.announcement(from: 1, to: 1) == nil)
        #expect(SelectionSpeech.announcement(from: 1, to: 5) == L10n.selectionMany.text("5"))
        #expect(SelectionSpeech.announcement(from: 5, to: 1) == L10n.selectionOne.text)
        #expect(SelectionSpeech.announcement(from: 1, to: 0) == L10n.selectionNone.text)
        #expect(SelectionSpeech.count(3000) == L10n.selectionMany.text(3000.formatted(.number.locale(L10n.locale))))
    }
}

@MainActor
@Suite("Selección en una página")
struct PageSelectionTests {
    private func page(_ ids: String) -> (page: PageModel, said: () -> [String]) {
        final class Heard { var texts: [String] = [] }
        let page = PageModel(route: .librarySongs, source: Source()), heard = Heard()
        page.apply(PageState(content: .tracks(title: "Canciones", songs(ids))))
        page.say = { heard.texts.append($0) }
        return (page, { heard.texts })
    }

    @Test func losGestosLleganALaPáginaYSeAnuncian() {
        let (page, said) = page("abcdef")
        page.click(1)
        page.click(3, .extend)
        page.click(5, .toggle)
        #expect(page.selection.rows == [1, 2, 3, 5])
        page.moveSelection(to: 4, extending: false)
        #expect(page.selection.rows == [4])
        page.moveSelection(to: 5, extending: true)
        page.selectAll(count: 6)
        page.clearSelection()
        #expect(page.selection.isEmpty)
        #expect(said() == [L10n.selectionMany.text("3"), L10n.selectionMany.text("4"), "e, Ana. " + L10n.selectionOne.text, "f, Ana. " + L10n.selectionMany.text("2"), L10n.selectionMany.text("6"), L10n.selectionNone.text])
    }

    @Test func mayúsculasFlechaSinNadaElegidoEligeUna() {
        let (page, _) = page("abcdef")
        page.moveSelection(to: 5, extending: true)
        #expect(page.selection.rows == [5])
    }

    /// Al quitar canciones de una playlist se van de la lista: no lo ha pedido la selección.
    @Test func siLaListaCambiaNoSeAnuncia() {
        let (page, said) = page("abcdef")
        page.click(1)
        page.click(3, .extend)
        page.apply(PageState(content: .tracks(title: "Canciones", songs("xabdef"))))
        #expect(page.selection.rows == [2, 3] && said().count == 1)
    }

    /// El segundo clic de un doble clic deja la selección igual.
    @Test func elegirLoMismoNoAvisaANadie() {
        let (page, _) = page("abc")
        page.click(1)
        var isNoticed = false
        withObservationTracking { _ = page.selection } onChange: { MainActor.assumeIsolated { isNoticed = true } }
        page.click(1)
        #expect(!isNoticed)
        page.click(2)
        #expect(isNoticed)
    }
}
