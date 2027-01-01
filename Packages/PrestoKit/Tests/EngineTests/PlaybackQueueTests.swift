import Testing
@testable import Engine
@testable import EngineTestSupport

@Suite("Cola de reproducción")
struct PlaybackQueueTests {
    private var rng = SeededRNG(state: 7)

    private mutating func queue(_ ids: String, at index: Int = 0) -> PlaybackQueue {
        var q = PlaybackQueue()
        q.load(tracks(ids), startingAt: index, using: &rng)
        return q
    }

    @Test mutating func cargarDesdeElMedio() {
        let q = queue("ABCDE", at: 2)
        #expect(q.text == "AB|C|DE")
        #expect(q.history.isEmpty)
    }

    @Test mutating func cargarConIndiceFueraDeRangoSeAjusta() {
        #expect(queue("ABC", at: 9).text == "AB|C|")
        #expect(queue("ABC", at: -1).text == "|A|BC")
        #expect(queue("").isEmpty)
    }

    @Test mutating func avanzarYVolver() {
        var q = queue("ABC")
        #expect(q.goBack() == false)
        #expect(q.advance() == true)
        #expect(q.text == "A|B|C")
        #expect(q.advance() == true)
        #expect(q.advance() == false)
        #expect(q.text == "AB|C|")
        #expect(q.goBack() == true)
        #expect(q.text == "A|B|C")
    }

    @Test mutating func repetirTodoDaLaVuelta() {
        var q = queue("ABC", at: 1)
        q.repeatMode = .all
        #expect(q.next(5).ids == "CABCA")
        q.advance()
        q.advance()
        #expect(q.text == "|A|BC")
    }

    @Test mutating func repetirTodoConUnaSolaPista() {
        var q = queue("A")
        q.repeatMode = .all
        #expect(q.next(2).ids == "AA")
        #expect(q.advance() == true)
        #expect(q.text == "|A|")
    }

    @Test mutating func repetirUnaNoCambiaLaSiguiente() {
        var q = queue("ABC")
        q.repeatMode = .one
        #expect(q.next(2).ids == "BC")
        #expect(q.advance() == true)
        #expect(q.current?.track.id == "B")
    }

    /// `next` tiene que anunciar exactamente lo que luego hace `advance`.
    @Test(arguments: [RepeatMode.off, .one, .all]) mutating func nextCoincideConAdvance(mode: RepeatMode) {
        var q = queue("ABCD", at: 1)
        q.repeatMode = mode
        let expected = q.next(10).ids
        var seen = ""
        for _ in 0..<10 where q.advance() { seen += q.current!.track.id }
        #expect(seen == expected)
    }

    @Test mutating func saltarAdelanteYAtras() throws {
        var q = queue("ABCDE", at: 1)
        try #require(q.text == "A|B|CDE")
        let d = q.upcoming[1].id
        #expect(q.jump(to: d) == true)
        try #require(q.text == "ABC|D|E")
        let a = q.previous[0].id
        #expect(q.jump(to: a) == true)
        #expect(q.text == "|A|BCDE")
        #expect(q.jump(to: a) == true, "saltar a la actual no hace nada")
        #expect(q.text == "|A|BCDE")
        #expect(q.jump(to: .init(rawValue: 999)) == false)
    }

    @Test mutating func reproducirAContinuacionYAlFinal() {
        var q = queue("ABC")
        q.playNext(tracks("XY"))
        q.playNext(tracks("Z"))
        q.append(tracks("W"))
        #expect(q.text == "|A|ZXYBCW")
    }

    @Test mutating func laMismaCancionDosVecesSeDistingue() throws {
        var q = queue("ABA")
        try #require(q.text == "|A|BA")
        #expect(q.current?.id != q.upcoming[1].id)
        q.remove(q.upcoming[1].id)
        #expect(q.text == "|A|B")
    }

    @Test mutating func quitar() throws {
        var q = queue("ABCD", at: 1)
        try #require(q.text == "A|B|CD")
        #expect(q.remove(q.upcoming[0].id) == true)
        #expect(q.remove(q.previous[0].id) == true)
        #expect(q.text == "|B|D")
        #expect(q.remove(q.current!.id) == false, "la actual no se quita")
        #expect(q.remove(.init(rawValue: 999)) == false)
    }

    @Test(arguments: [(0, 2, "CDB"), (2, 0, "DBC"), (1, 1, "BCD"), (0, 99, "CDB"), (2, -5, "DBC")])
    mutating func mover(from: Int, to: Int, expected: String) {
        var q = queue("ABCD")
        let moved = q.moveUpcoming(q.upcoming[from].id, to: to)
        #expect(q.upcoming.ids == expected)
        #expect(moved == (expected != "BCD"))
    }

    @Test mutating func vaciarPendientes() {
        var q = queue("ABCD", at: 1)
        q.clearUpcoming()
        #expect(q.text == "A|B|")
    }

    // MARK: Aleatorio

    @Test mutating func aleatorioSoloBarajaLoPendienteYSeDeshace() {
        var q = queue("ABCDEFGHIJ", at: 3)
        q.setShuffled(true, using: &rng)
        #expect(q.previous.ids == "ABC")
        #expect(q.current?.track.id == "D")
        #expect(q.upcoming.ids != "EFGHIJ")
        #expect(String(q.upcoming.ids.sorted()) == "EFGHIJ")
        q.setShuffled(false, using: &rng)
        #expect(q.text == "ABC|D|EFGHIJ")
    }

    @Test mutating func quitarElAleatorioSigueDesdeLaActual() {
        var q = queue("ABCDEF")
        q.setShuffled(true, using: &rng)
        q.advance()
        q.advance()
        let now = q.current!.track.id
        q.setShuffled(false, using: &rng)
        #expect(q.previous.ids + now + q.upcoming.ids == "ABCDEF")
    }

    @Test mutating func editarEnAleatorioSobreviveAlQuitarlo() {
        var q = queue("ABCDE")
        q.setShuffled(true, using: &rng)
        q.remove(q.upcoming.first { $0.track.id == "C" }!.id)
        q.playNext(tracks("X"))
        q.append(tracks("Y"))
        #expect(q.upcoming.first?.track.id == "X")
        q.setShuffled(false, using: &rng)
        #expect(q.text == "|A|XBDEY")
    }

    @Test mutating func cargarConAleatorioEmpiezaPorLaElegida() {
        var q = queue("ABCDEFGH")
        q.setShuffled(true, using: &rng)
        q.load(tracks("MNOPQRST"), startingAt: 4, using: &rng)
        #expect(q.current?.track.id == "Q")
        #expect(q.previous.isEmpty)
        #expect(String(q.upcoming.ids.sorted()) == "MNOPRST")
        q.setShuffled(false, using: &rng)
        #expect(q.text == "MNOP|Q|RST")
    }

    @Test mutating func loQueFaltabaDeLaListaVaAlFinal() {
        var q = queue("ABC")
        q.appendRest(tracks("DE"), using: &rng)
        #expect(q.text == "|A|BCDE")
    }

    @Test mutating func loQueFaltabaDeLaListaSeMezclaEnAleatorio() {
        var q = queue("ABCDEFGHIJ")
        q.setShuffled(true, using: &rng)
        q.playNext(tracks("XY"))
        let before = q.upcoming.ids
        q.appendRest(tracks("KLMNOPQRST"), using: &rng)
        #expect(q.upcoming.ids.hasPrefix("XY"), "lo puesto a continuación sigue delante")
        #expect(String(q.upcoming.ids.dropFirst(2).sorted()) == "BCDEFGHIJKLMNOPQRST")
        #expect(q.upcoming.ids.filter { before.contains($0) } == before, "lo que ya estaba no cambia de orden")
        #expect(!q.upcoming.ids.contains("KLMNOPQRST") && q.upcoming.ids.dropFirst(2).prefix(9).contains { $0 >= "K" && $0 <= "T" })
        q.setShuffled(false, using: &rng)
        #expect(q.text == "|A|XYBCDEFGHIJKLMNOPQRST")
    }

    /// `list` en su orden; en minúscula, las que faltaban.
    private func arrivals(_ list: String) -> [PlaybackQueue.Arrival] {
        list.map { letter in PlaybackQueue.Arrival(track: tracks(letter.uppercased())[0], isNew: letter.isLowercase) }
    }

    /// La lista suena ordenada: lo que faltaba no va al final, sino donde le toca.
    @Test mutating func loQueFaltabaDeUnaListaOrdenadaVaEnSuSitio() {
        var q = queue("BDF", at: 1)
        q.playNext(tracks("X"))
        q.append(tracks("Y"))
        q.appendRest(of: arrivals("aBcDeFg"), using: &rng)
        #expect(q.text == "ABC|D|XEFYG")
        // Mientras llegaba se ha pasado de canción y se ha quitado otra, que no vuelve.
        var moved = queue("BDF")
        moved.advance()
        moved.remove(moved.upcoming[0].id)
        moved.appendRest(of: arrivals("aBcDeFg"), using: &rng)
        #expect(moved.text == "ABC|D|EG")
        // La misma canción dos veces.
        var twice = queue("ABA")
        twice.appendRest(of: arrivals("AcBdA"), using: &rng)
        #expect(twice.text == "|A|CBDA")
    }

    @Test mutating func enAleatorioSeMezclaYSuSitioSeSabeAlQuitarlo() {
        var q = queue("BDFHJLNPRT")
        q.setShuffled(true, using: &rng)
        q.playNext(tracks("X"))
        q.appendRest(of: arrivals("aBcDeFgHiJkLmNoPqRsT"), using: &rng)
        #expect(q.upcoming.ids.hasPrefix("X") && String(q.upcoming.ids.dropFirst().sorted()) == "ACDEFGHIJKLMNOPQRST")
        #expect(!q.upcoming.ids.hasSuffix("ACEGIKMOQS"), "no van todas al final")
        q.setShuffled(false, using: &rng)
        #expect(q.text == "A|B|XCDEFGHIJKLMNOPQRST")
    }

    /// Cada orden tiene que ser igual de probable: con una pendiente y una nueva, mitad y mitad.
    @Test mutating func laMezclaEsPareja() {
        var firstIsNew = 0
        for _ in 0..<1_000 {
            var q = queue("AB")
            q.setShuffled(true, using: &rng)
            q.appendRest(tracks("C"), using: &rng)
            if q.upcoming.ids == "CB" { firstIsNew += 1 }
        }
        #expect((400...600).contains(firstIsNew))
    }

    @Test mutating func vaciarEnAleatorioNoResucita() {
        var q = queue("ABCD")
        q.setShuffled(true, using: &rng)
        q.clearUpcoming()
        q.setShuffled(false, using: &rng)
        #expect(q.text == "|A|")
    }

    // MARK: Historial y final

    @Test mutating func soloLoQueHaSonadoVaAlHistorial() {
        var q = queue("ABC")
        q.markCurrentHeard()
        q.advance()
        q.advance()
        q.markCurrentHeard()
        q.load(tracks("XY"), startingAt: 0, using: &rng)
        #expect(q.history.ids == "AC")
        q.clearHistory()
        #expect(q.history.isEmpty)
    }

    @Test mutating func elHistorialTieneTope() {
        var q = queue("A")
        q.repeatMode = .all
        for _ in 0..<(PlaybackQueue.historyLimit + 20) {
            q.markCurrentHeard()
            q.advance()
        }
        #expect(q.history.count == PlaybackQueue.historyLimit)
    }

    @Test mutating func acabarYVolverAEmpezar() {
        var q = queue("ABC", at: 2)
        q.finish()
        #expect(q.text == "ABC|-|")
        #expect(q.restart() == true)
        #expect(q.text == "|A|BC")
        q.clear()
        #expect(q.isEmpty)
        #expect(q.restart() == false)
    }

    @Test mutating func anadirTrasAcabarSiguePorLoNuevo() {
        var q = queue("AB", at: 1)
        q.finish()
        q.append(tracks("C"))
        #expect(q.advance() == true)
        #expect(q.text == "AB|C|")
    }

    @Test mutating func conRepetirTodoLaAnteriorALaPrimeraEsLaUltima() {
        var q = queue("ABC", at: 2)
        q.repeatMode = .all
        q.advance()
        #expect(q.text == "|A|BC")
        #expect(q.goBack() == true)
        #expect(q.text == "AB|C|")
        #expect(q.goBack() == true)
        #expect(q.text == "A|B|C")
        var single = queue("A")
        single.repeatMode = .all
        #expect(single.goBack() == false)
    }

    // MARK: Lista acabada: se actúa sobre lo que se enseña (la primera como actual y el resto pendiente)

    private mutating func finished(_ ids: String) -> PlaybackQueue {
        var q = queue(ids, at: ids.count - 1)
        q.finish()
        return q
    }

    @Test mutating func borrarConLaListaAcabada() {
        var q = finished("ABCD")
        q.clearUpcoming()
        #expect(q.text == "|-|A")
        #expect(q.advance() == true)
        #expect(q.text == "|A|")
    }

    @Test mutating func moverConLaListaAcabada() throws {
        var q = finished("ABCD")
        let d = q.previous[3].id, first = q.previous[0].id
        #expect(q.moveUpcoming(d, to: 0) == true)
        #expect(q.text == "|-|ADBC")
        #expect(q.moveUpcoming(d, to: 2) == true)
        #expect(q.text == "|-|ABCD")
        #expect(q.moveUpcoming(first, to: 2) == false, "la que se enseña como actual no se mueve")
    }

    @Test mutating func barajarConLaListaAcabada() {
        var q = finished("ABCDEFGH")
        q.setShuffled(true, using: &rng)
        #expect(q.upcoming.ids != "ABCDEFGH")
        #expect(String(q.upcoming.ids.sorted()) == "ABCDEFGH")
        q.setShuffled(false, using: &rng)
        #expect(q.text == "|-|ABCDEFGH")
    }

    @Test mutating func loAnadidoTrasAcabarNoSeMezclaConLoAnterior() {
        var q = finished("AB")
        q.append(tracks("XYZ"))
        q.moveUpcoming(q.upcoming[2].id, to: 0)
        #expect(q.text == "AB|-|XZY")
        q.clearUpcoming()
        #expect(q.text == "AB|-|X")
    }

    // MARK: Reproducción automática

    private static let station = PlayableTrack(id: "∞", kind: .station, playParams: .init(id: "∞", kind: "radioStation"), title: "Emisora")

    @Test(arguments: [false, true]) func loAutomaticoVaSiempreDetras(isShuffled: Bool) throws {
        var rng = SeededRNG(state: 3)
        var q = PlaybackQueue()
        q.setShuffled(isShuffled, using: &rng)
        q.load(tracks("ABC"), startingAt: 0, using: &rng)
        q.appendAutoplay(tracks("XYZ"))
        q.append(tracks("D"))
        q.playNext(tracks("E"))
        #expect(q.upcoming.ids.hasSuffix("DXYZ") && q.upcoming.ids.hasPrefix("E") && q.autoplayCount == 3)
        q.setShuffled(!isShuffled, using: &rng)
        #expect(q.upcoming.ids.hasSuffix("XYZ") && q.autoplayCount == 3)
        q.setShuffled(false, using: &rng)
        #expect(q.text == "|A|EBCDXYZ")

        // Sonando la primera, lo que se añade sigue yendo delante de las demás, y nada se pierde al quitar el aleatorio.
        q.setShuffled(isShuffled, using: &rng)
        q.jump(to: q.upcoming[q.upcoming.count - 3].id)
        q.append(tracks("F"))
        q.setShuffled(false, using: &rng)
        #expect(q.current?.track.id == "X" && q.upcoming.ids == "FYZ" && q.autoplayCount == 2)
        #expect(q.removeAutoplay().map(\.id) == ["Y", "Z"])
        #expect(q.upcoming.ids == "F" && q.autoplayCount == 0)
    }

    @Test func loQueElUsuarioDejaDelanteDeUnaSuyaYaNoEsAutomatico() throws {
        var rng = SeededRNG(state: 3)
        var q = PlaybackQueue()
        q.load(tracks("AB"), startingAt: 0, using: &rng)
        q.appendAutoplay(tracks("XYZ"))
        q.moveUpcoming(try #require(q.upcoming.last).id, to: 0)
        #expect(q.upcoming.ids == "ZBXY" && q.autoplayCount == 2)
        var cleared = q
        cleared.clearUpcoming()
        #expect(cleared.upcoming.ids == "XY" && cleared.autoplayCount == 2)
        q.removeAutoplay()
        #expect(q.upcoming.ids == "ZB")
        q.appendAutoplay(tracks("W"))
        q.load(tracks("CD"), startingAt: 0, using: &rng)
        #expect(q.autoplayCount == 0)
    }

    @Test func unaEmisoraSolaSeRepite() {
        var rng = SeededRNG(state: 3)
        var q = PlaybackQueue()
        q.load([Self.station], startingAt: 0, using: &rng)
        #expect(q.goBack() == false && q.advance() == false)
        q.repeatMode = .all
        #expect(q.advance() == true)
        #expect(q.text == "|∞|")
    }

    /// Operaciones al azar: nunca se pierde ni se duplica ninguna pista.
    @Test(arguments: 1...40) func operacionesAlAzarConservanLasPistas(seed: Int) throws {
        var rng = SeededRNG(state: UInt64(seed))
        var q = PlaybackQueue()
        q.load(tracks("ABCDEFGH"), startingAt: seed % 8, using: &rng)
        var alive = Set((q.previous + [q.current!] + q.upcoming).map(\.id))
        for _ in 0..<200 {
            let before = Set((q.previous + [q.current].compactMap(\.self) + q.upcoming).map(\.id))
            switch Int.random(in: 0..<9, using: &rng) {
            case 0: q.advance()
            case 1: q.goBack()
            case 2: q.setShuffled(.random(using: &rng), using: &rng)
            case 3: q.repeatMode = RepeatMode.allCases.randomElement(using: &rng)!
            case 4: if let i = q.upcoming.randomElement(using: &rng) { q.moveUpcoming(i.id, to: .random(in: 0..<10, using: &rng)) }
            case 5: if let i = (q.previous + q.upcoming).randomElement(using: &rng) { q.jump(to: i.id) }
            case 6:
                q.playNext(tracks("X"))
                alive.insert(try #require(q.upcoming.first).id)
            case 7: if let i = (q.previous + q.upcoming).randomElement(using: &rng) { q.remove(i.id); alive.remove(i.id) }
            default:
                q.append(tracks("Y"))
                alive.insert(try #require(q.upcoming.last).id)
            }
            let all = q.previous + [q.current].compactMap(\.self) + q.upcoming
            #expect(Set(all.map(\.id)) == alive, "partía de \(before.count)")
            #expect(all.count == alive.count)
        }
    }
}
