import Foundation
import LibrarySync
import LibraryTestSupport
import PrestoUI
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport

/// «Mezcla de tu biblioteca», con la biblioteca en SQLite, el motor de verdad y un reproductor del sistema de mentira.
@MainActor
@Suite("Mezcla de la biblioteca")
struct LibraryMixerTests {
    @MainActor private final class Notices { var all: [String] = [] }

    private let clock = ManualClock()
    private let backend: FakeBackend
    private let store = LocalStore.inMemory()
    private let box = PlayerCoordinatorTests.Box()
    private let player: PlayerCoordinator
    private let mixer: LibraryMixer
    private let notices = Notices()

    init() {
        backend = FakeBackend(clock: clock)
        player = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: box, clock: clock)
        mixer = LibraryMixer(library: store.library, state: store.state, player: player) { SeededRNG(state: 42) }
        mixer.onNotice = { [notices] in notices.all.append($0) }
    }

    private var bar: PlayerBarModel { player.bar }
    private var queue: [String] { ([bar.queue.current].compactMap(\.self) + bar.queue.upcoming).map(\.title) }

    nonisolated static func record(_ index: Int, artists: Int = 50, isPlayable: Bool = true) -> LibrarySongRecord {
        let id = "i.\(index)"
        return LibrarySongRecord(
            id: id, title: "Tema \(index)", artist: "Artista \(index % artists)", durationInMillis: 200_000, genre: ["Pop", "Rock", "Jazz"][index % artists % 3], releaseDate: "\(1990 + index % 30)",
            addedOrder: index, catalogID: "\(9_000 + index)", playParameters: isPlayable ? LibraryPlayParameters(id: id, kind: "song", isLibrary: true, catalogID: "\(9_000 + index)") : nil
        )
    }

    private func save(_ count: Int, artists: Int = 50) async throws { try await store.library.write { try $0.save((0..<count).map { Self.record($0, artists: artists) }) } }

    private func mix() async {
        bar.actions.playLibraryMix?()
        let task = player.cardTask
        await task?.value
    }

    private func settle(_ ms: Int = 500) async {
        if let engine = box.engine { await clock.finishOrder(of: engine) }
        await clock.advance(milliseconds: ms)
    }

    @Test("Suena la primera, y la cola es una lista como las demás, sin crear el motor hasta que se pide")
    func plays() async throws {
        try await save(400)
        #expect(bar.actions.playLibraryMix != nil && box.created == 0)
        await mix()
        #expect(bar.nowPlaying?.isPlaying == true && queue.count == LibraryMix.length && Set(queue).count == queue.count)
        #expect(bar.queue.sourceTitle == Strings.text("mix.title") && bar.queue.history.isEmpty)
        #expect(bar.actions.playLibraryMix != nil, "sigue estando con el motor en marcha")
        await settle()
        #expect(backend.isPlaying && notices.all.isEmpty)
    }

    @Test("El aleatorio desharía el reparto de artistas: se apaga")
    func turnsShuffleOff() async throws {
        try await save(400)
        player.playAll(in: .tracks(title: "Lista", [TrackRow(id: "1", title: "Una", artist: "Ana"), TrackRow(id: "2", title: "Dos", artist: "Ana")]), shuffled: true, routeName: "x")
        #expect(bar.nowPlaying?.isShuffled == true)
        await mix()
        #expect(bar.nowPlaying?.isShuffled == false && queue.count == LibraryMix.length)
    }

    @Test("Pedida dos veces, es otra; y al volver a abrir la app, también")
    func twice() async throws {
        try await save(400)
        await mix()
        let first = queue
        await mix()
        let second = queue
        #expect(first.first != second.first && Set(first).intersection(second).count < 10)
        let other = PlayerCoordinatorTests.makeCoordinator(backend: FakeBackend(clock: clock), store: store, box: .init(), clock: clock)
        let again = LibraryMixer(library: store.library, state: store.state, player: other) { SeededRNG(state: 42) }
        again.start()
        await other.cardTask?.value
        #expect(![first.first, second.first].contains(other.bar.nowPlaying?.title))
        // Con otra cuenta no queda nada de esta.
        #expect(store.state.value(for: .libraryMix).seeds.count == 3)
        again.forget()
        #expect(store.state.value(for: .libraryMix) == .init())
    }

    @Test("Cuando quedan pocas entran más, sin repetir ninguna")
    func goesOn() async throws {
        try await save(400)
        await mix()
        await settle()
        #expect(queue.count == LibraryMix.length, "al empezar no hace falta")
        let whole = queue
        bar.actions.playEntry?(bar.queue.upcoming[LibraryMix.length - 2 - PlayerCoordinator.refillThreshold].id)
        await player.restTask?.value
        #expect(queue.count == PlayerCoordinator.refillThreshold + 1 + LibraryMix.refill)
        #expect(Set(whole).intersection(queue.dropFirst(PlayerCoordinator.refillThreshold + 1)).isEmpty)
        #expect(bar.queue.sourceTitle == Strings.text("mix.title"))
    }

    @Test("Vaciar la cola, repetir o poner otra cosa: no entra ninguna más")
    func stopsGoingOn() async throws {
        try await save(400)
        await mix()
        bar.actions.cycleRepeat?()
        let last = bar.queue.upcoming[LibraryMix.length - 3].id
        bar.actions.playEntry?(last)
        #expect(player.restTask == nil && bar.queue.upcoming.count == 1, "con «Repetir» da vueltas a lo que hay")
        bar.actions.clearUpcoming?()
        bar.actions.cycleRepeat?()
        bar.actions.cycleRepeat?()
        #expect(bar.nowPlaying?.repeatMode == .off && player.restTask == nil && queue.count == 1)
        await mix()
        player.playAll(in: .tracks(title: "Lista", [TrackRow(id: "1", title: "Una", artist: "Ana")]), shuffled: false, routeName: "x")
        #expect(player.restTask == nil && queue == ["Una"])
    }

    @Test("Con una biblioteca pequeña suenan todas una vez y se acaba")
    func smallLibrary() async throws {
        try await save(3, artists: 3)
        await mix()
        await player.restTask?.value
        await settle()
        #expect(Set(queue) == ["Tema 0", "Tema 1", "Tema 2"] && queue.count == 3 && player.restTask == nil)
    }

    @Test("Sin canciones que se puedan reproducir lo dice, y lo que sonaba sigue")
    func emptyLibrary() async throws {
        try await store.library.write { try $0.save([Self.record(1, isPlayable: false)]) }
        player.playAll(in: .tracks(title: "Lista", [TrackRow(id: "1", title: "Una", artist: "Ana")]), shuffled: false, routeName: "x")
        await settle()
        await mix()
        #expect(notices.all == [Strings.text("mix.empty")] && bar.nowPlaying?.title == "Una" && backend.isPlaying)
    }

    @Test("Lo último que se pide es lo que suena")
    func lastOrderWins() async throws {
        try await save(400)
        bar.actions.playLibraryMix?()
        let task = player.cardTask
        player.playAll(in: .tracks(title: "Lista", [TrackRow(id: "1", title: "Una", artist: "Ana")]), shuffled: false, routeName: "x")
        await task?.value
        #expect(queue == ["Una"])
        #expect(store.state.value(for: .libraryMix) == .init(), "la que no llegó a sonar no cuenta")
    }

    @Test("Si la primera no llega a sonar, se pasa a la siguiente sin avisar")
    func skipsWhatFails() async throws {
        try await save(400)
        // Con el mismo azar y sin memoria, la primera se sabe de antemano.
        await mix()
        let expected = Array(queue.prefix(2)), id = try #require(player.heardIDs.first { $0.hasPrefix("i.") })
        mixer.forget()
        let backend = FakeBackend(clock: clock)
        backend.refused = [id]
        let box = PlayerCoordinatorTests.Box(), other = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: box, clock: clock)
        let again = LibraryMixer(library: store.library, state: store.state, player: other) { SeededRNG(state: 42) }
        var errors = 0
        other.onError = { _ in errors += 1 }
        again.start()
        await other.cardTask?.value
        #expect(other.bar.nowPlaying?.title == expected[0])
        await clock.wait { other.bar.nowPlaying?.title == expected[1] }
        #expect(other.bar.nowPlaying?.title == expected[1] && errors == 0)
    }

    /// Pone la mezcla con un reproductor en el que no suena nada, y deja pasar un minuto.
    private func failing(_ spoil: (FakeBackend) -> Void) async throws -> (played: Int, errors: [PlayerError]) {
        try await save(400)
        let backend = FakeBackend(clock: clock)
        spoil(backend)
        let other = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: .init(), clock: clock)
        let mixer = LibraryMixer(library: store.library, state: store.state, player: other) { SeededRNG(state: 42) }
        @MainActor final class Errors { var all: [PlayerError] = [] }
        let errors = Errors()
        other.onError = { errors.all.append($0) }
        mixer.start()
        await other.cardTask?.value
        await clock.advance(by: .seconds(60))
        return (backend.log.count { $0.hasPrefix("cola ") }, errors.all)
    }

    @Test("Si no están disponibles se prueban tres, y se avisa una vez")
    func givesUpAfterThree() async throws {
        let result = try await failing { $0.playError = PlayerError.notPlayable(title: "") }
        #expect(result.played == LibraryMixer.maximumAttempts && result.errors == [.notPlayable(title: "")])
    }

    @Test("Si la primera no contesta o no carga, solo se prueba una más antes de avisar", arguments: [true, false])
    func givesUpSoonerWhenNothingAnswers(neverSounds: Bool) async throws {
        let result = try await failing { if neverSounds { $0.neverSounds = true } else { $0.playError = Refused() } }
        #expect(result.played == 2 && result.errors.count == 1, "\(result)")
    }

    /// Lo que se lee y lo que se elige, con 6.000 canciones en un fichero. Cifras fiables, con `PRESTO_MEASURE=1` y en Release:
    ///
    ///     PRESTO_MEASURE=1 swift test -c release -Xswiftc -enable-testing --filter LibraryMixerTests/speed
    @Test("Elegir entre 6.000 canciones no se nota")
    func speed() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LibraryMixerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = LocalStore.open(at: folder.appending(path: "presto.sqlite")).library
        // Uno de cada tres títulos lleva algo entre paréntesis, que cuesta más de leer.
        let records = (0..<6_000).map { index in
            var record = Self.record(index, artists: 1_200)
            record.title += ["", "", " (feat. Ana \(index))", "", "", " (Remastered 2011)"][index % 6]
            return record
        }
        try await library.write { try $0.save(records) }
        try await library.write { transaction in
            try transaction.save((0..<30).map { LibraryPlaylistRecord(id: "p.\($0)", name: "Lista \($0)", canEdit: $0 % 3 == 0) })
            for list in 0..<30 { try transaction.replaceTracks(ofPlaylist: "p.\(list)", with: (0..<200).map { records[(list * 211 + $0 * 17) % 6_000] }) }
        }
        let measures = ProcessInfo.processInfo.environment["PRESTO_MEASURE"] == "1"
        var random = SeededRNG(state: 1), reading: [Double] = [], choosing: [Double] = [], rows: [Double] = [], memory = LibraryMixer.Memory()
        for _ in 0..<(measures ? 100 : 2) {
            let start = ContinuousClock.now
            let source = try library.mixSource()
            let read = ContinuousClock.now
            let batch = try #require(LibraryMix(source).start(after: .init(stale: Set(memory.songs), seeds: memory.seeds), using: &random))
            let chosen = ContinuousClock.now
            let found = try library.songs(ids: batch.songs)
            let end = ContinuousClock.now
            #expect(source.songs.count == 6_000 && source.playlists.count == 30 && found.map(\.id) == batch.songs)
            memory.add(batch)
            reading.append((read - start).seconds * 1000)
            choosing.append((chosen - read).seconds * 1000)
            rows.append((end - chosen).seconds * 1000)
        }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        let total = zip(zip(reading, choosing), rows).map { $0.0 + $0.1 + $1 }
        print(String(format: "mezcla entre 6.000: %.1f ms (leer %.1f, elegir %.1f, traer las 40 %.1f) · la peor, %.1f ms", median(total), median(reading), median(choosing), median(rows), total.max()!))
        if measures { #expect(median(total) < 100) }
    }
}
