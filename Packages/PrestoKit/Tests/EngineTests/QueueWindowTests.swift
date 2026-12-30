import Testing
@testable import Engine
@testable import EngineTestSupport

@Suite("Ventana del sistema")
struct QueueWindowTests {
    private func setUp(_ ids: String, at index: Int) -> (PlaybackQueue, QueueWindow) {
        var rng = SeededRNG(state: 1)
        var q = PlaybackQueue()
        q.load(tracks(ids), startingAt: index, using: &rng)
        let slots = ([q.current!] + q.next(QueueWindow.lookahead)).map { QueueWindow.Slot(item: $0.id, track: $0.track) }
        return (q, QueueWindow(slots: slots, index: 0))
    }

    private func apply(_ window: inout QueueWindow, _ q: PlaybackQueue, prepared: PlayableTrack? = nil) -> [QueueWindow.Edit] {
        let edits = window.edits(for: q, prepared: prepared)
        for e in edits { window.apply(e) }
        return edits
    }

    private func text(_ w: QueueWindow) -> String {
        w.slots.enumerated().map { $0 == w.index ? "[\($1.track.id)]" : $1.track.id }.joined()
    }

    /// Insertar en cabeza cierra el servicio de audio del sistema.
    @Test func nuncaInsertaEnCabeza() {
        var (q, w) = setUp("ABCDE", at: 1)
        #expect(text(w) == "[B]CD")
        #expect(apply(&w, q).isEmpty)
        q.advance()
        w.index = 1
        _ = apply(&w, q)
        #expect(text(w) == "B[C]DE")
    }

    @Test func corrigeLaAnteriorSiHayAlgoDelante() {
        var rng = SeededRNG(state: 1)
        var (q, w) = setUp("ABCDE", at: 0)
        q.advance()
        w.index = 1
        // Clic en una preparada: la lista cambia entera, menos la que suena.
        q.load(tracks("XBYZ"), startingAt: 1, using: &rng)
        w.slots[1] = .init(item: q.current!.id, track: q.current!.track)
        _ = apply(&w, q)
        #expect(text(w) == "AX[B]YZ")
        #expect(apply(&w, q).isEmpty, "ya está al día")
    }

    @Test func quitaLoQueElSistemaHaRechazado() {
        var (_, w) = setUp("ABCDE", at: 0)
        #expect(w.dropMissing(comparedTo: [("A", "A"), ("C", "C")])?.map(\.track.id) == ["B"])
        #expect(text(w) == "[A]C")
        #expect(w.dropMissing(comparedTo: [("Q", "Q")]) == nil, "no es nuestra cola")
        #expect(w.dropMissing(comparedTo: [("C", "C")]) == nil, "falta la actual")
    }

    @Test func alAvanzarSoloAnadePorDetras() throws {
        var (q, w) = setUp("ABCDE", at: 0)
        q.advance()
        w.index = 1
        let edits = apply(&w, q)
        try #require(edits.count == 1)
        #expect(edits[0].range == 3..<3, "la siguiente, ya precargada, no se toca")
        #expect(text(w) == "A[B]CD")
    }

    @Test func laPreparadaVaPegadaYSeQuitaSinTocarElResto() {
        var (q, w) = setUp("ABCDE", at: 0)
        let edits = apply(&w, q, prepared: track("X"))
        #expect(edits == [.init(range: 1..<1, slots: [.init(item: nil, track: track("X"))])])
        #expect(text(w) == "[A]XBC")
        #expect(w.preparedIndex == 1)
        let undo = apply(&w, q)
        #expect(undo == [.init(range: 1..<2, slots: [])])
        #expect(text(w) == "[A]BC")
        _ = q
    }

    @Test func podaLoYaPasado() {
        var (q, w) = setUp("ABCDEFGHIJKL", at: 0)
        for _ in 0..<10 {
            q.advance()
            w.index += 1
            _ = apply(&w, q)
            #expect(w.index <= QueueWindow.maxBehind)
        }
        #expect(w.slots[w.index].track.id == "K")
        #expect(w.slots[w.index - 1].track.id == "J")
    }

    @Test func finalDeLista() {
        var (q, w) = setUp("AB", at: 1)
        _ = apply(&w, q)
        #expect(text(w) == "[B]")
    }

    /// Tras cualquier edición, la ventana queda alrededor de la actual como dice la cola.
    @Test(arguments: 1...60) func siempreAcabaCoincidiendo(seed: Int) {
        var rng = SeededRNG(state: UInt64(seed))
        var (q, w) = setUp("ABCDEFGH", at: seed % 8)
        for _ in 0..<150 {
            switch Int.random(in: 0..<7, using: &rng) {
            case 0:
                if let next = q.next(1).first, let i = w.position(of: next.id, near: w.index + 1), i > w.index { q.advance(); w.index = i }
            case 1:
                if let p = q.previous.last, let i = w.position(of: p.id, near: w.index - 1) { q.goBack(); w.index = i }
            case 2: q.setShuffled(.random(using: &rng), using: &rng)
            case 3: q.repeatMode = RepeatMode.allCases.randomElement(using: &rng)!
            case 4: q.playNext(tracks("X"))
            case 5: if let i = q.upcoming.randomElement(using: &rng) { q.remove(i.id) }
            default: if let i = q.upcoming.randomElement(using: &rng) { q.moveUpcoming(i.id, to: 0) }
            }
            let prepared = Bool.random(using: &rng) ? track("P") : nil
            let edits = apply(&w, q, prepared: prepared)
            #expect(edits.allSatisfy { $0.range.lowerBound > 0 || $0.slots.isEmpty })
            #expect(w.slots[w.index].item == q.current?.id)
            let expected = (prepared == nil ? [] : [nil]) + q.next(QueueWindow.lookahead).map { Optional($0.id) }
            #expect(w.slots[(w.index + 1)...].map(\.item) == expected)
            if w.index > 0 { #expect(w.slots[w.index - 1].item == q.previous.last?.id) }
        }
    }
}
