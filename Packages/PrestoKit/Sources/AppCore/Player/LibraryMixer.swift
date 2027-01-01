import Foundation
import Metrics
import PrestoUI
import Store

extension StateKey where Value == LibraryMixer.Memory {
    /// Lo que ha salido en las últimas mezclas, para que la siguiente sea otra también al volver a abrir la app.
    static let libraryMix = StateKey("player.libraryMix", default: .init())
}

/// «Mezcla de tu biblioteca»: elige las canciones (`LibraryMix`), las pone en la cola de siempre y añade más cuando quedan
/// pocas. Todo sale de la biblioteca local: no pide nada a Apple.
@MainActor
final class LibraryMixer {
    struct Memory: Codable, Sendable, Equatable {
        /// La más reciente, al final.
        var seeds: [String] = []
        var songs: [String] = []
        static let seedLimit = 20, songLimit = 200

        mutating func add(_ batch: LibraryMix.Batch) {
            if seeds.last != batch.seed { seeds = Array((seeds.filter { $0 != batch.seed } + [batch.seed]).suffix(Self.seedLimit)) }
            let new = Set(batch.songs)
            songs = Array((songs.filter { !new.contains($0) } + batch.songs).suffix(Self.songLimit))
        }
    }

    /// La que está sonando.
    @MainActor private final class Current {
        var seed: String
        var used: [String]
        init(_ batch: LibraryMix.Batch) { (seed, used) = (batch.seed, batch.songs) }
    }

    /// Si la primera no está disponible, se prueba con la siguiente, hasta tres. Eso se sabe enseguida.
    static let maximumAttempts = 3

    private let library: LibraryStore
    private let state: StateStore?
    private unowned let player: PlayerCoordinator
    /// De dónde sale el azar de cada mezcla. Las pruebas dan uno fijo.
    private let random: @Sendable () -> any RandomNumberGenerator & Sendable
    /// Un aviso para el usuario.
    var onNotice: (@MainActor (String) -> Void)?

    init(library: LibraryStore, state: StateStore?, player: PlayerCoordinator, random: @escaping @Sendable () -> any RandomNumberGenerator & Sendable = { SystemRandomNumberGenerator() }) {
        self.library = library
        self.state = state
        self.player = player
        self.random = random
        player.bar.actions.playLibraryMix = { [weak self] in self?.start() }
    }

    /// Pone una mezcla nueva en lugar de lo que suene. Va en la tarea de las tarjetas: cualquier otra orden la cancela.
    func start() {
        player.cancelLoading()
        player.cardTask = Task { [weak self] in
            guard let self else { return }
            var past = LibraryMix.Past(stale: Set(memory.songs), seeds: memory.seeds)
            past.stale.formUnion(player.heardIDs)
            let result = await pick(past, like: nil)
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let pick?): play(pick.rows[...], Current(pick.batch), attempt: 1)
            case .success(nil):
                player.cardFailed()
                onNotice?(Strings.text("mix.empty"))
            case .failure:
                player.cardFailed()
                onNotice?(Strings.text("error.playback"))
            }
        }
    }

    /// La cuenta ya no es la que era: lo que ha sonado, tampoco.
    func forget() { state?.remove(.libraryMix) }

    private var memory: Memory { state?.value(for: .libraryMix) ?? Memory() }

    /// - Parameter isLast: la anterior no contestó, así que no se prueba con ninguna más. Cada una puede tardar doce segundos
    ///   en darse por perdida y lo más fácil es que no sea cosa de la canción: no hay red, o la cuenta suena en otro sitio.
    private func play(_ rows: ArraySlice<TrackRow>, _ current: Current, attempt: Int, isLast: Bool = false) {
        guard player.playMix(content(Array(rows)), refill: { [weak self] in await self?.more(for: current) }) else { return }
        player.fallback = { [weak self] isNextLast in
            guard let self, !isLast, attempt < Self.maximumAttempts, rows.count > 1 else { return false }
            let isUnavailable = if case .notPlayable = player.lastError { true } else { false }
            play(rows.dropFirst(), current, attempt: attempt + 1, isLast: isNextLast || !isUnavailable)
            return true
        }
    }

    private func more(for current: Current) async -> PageContent? {
        var past = LibraryMix.Past(used: Set(current.used), stale: Set(memory.songs), seeds: memory.seeds, tail: Array(current.used.suffix(LibraryMix.artistGap)))
        past.stale.formUnion(player.heardIDs)
        guard case .success(let pick?) = await pick(past, like: current.seed), !Task.isCancelled else { return nil }
        current.seed = pick.batch.seed
        current.used += pick.batch.songs
        return content(pick.rows)
    }

    private func content(_ rows: [TrackRow]) -> PageContent { .tracks(title: Strings.text("mix.title"), rows) }

    private struct Pick: Sendable {
        var batch: LibraryMix.Batch
        var rows: [TrackRow]
    }

    /// Lee la biblioteca y elige, fuera del hilo principal. No se guarda nada entre una y otra: tarda milisegundos.
    private func pick(_ past: LibraryMix.Past, like seed: String?) async -> Result<Pick?, any Error> {
        let result = await Task.detached(priority: .userInitiated) { [library, random] () -> Result<Pick?, any Error> in
            Result { try Metrics.measureSync("library.mix") { try Self.pick(from: library, past, like: seed, using: random()) } }
        }.value
        if case .success(let pick?) = result, !Task.isCancelled {
            var memory = memory
            memory.add(pick.batch)
            try? state?.set(memory, for: .libraryMix)
        }
        return result
    }

    private nonisolated static func pick(from library: LibraryStore, _ past: LibraryMix.Past, like seed: String?, using random: any RandomNumberGenerator) throws -> Pick? {
        var random = AnyRandom(base: random)
        let mix = LibraryMix(try library.mixSource())
        guard let batch = seed.map({ mix.more(like: $0, after: past, using: &random) }) ?? mix.start(after: past, using: &random) else { return nil }
        return Pick(batch: batch, rows: try library.songs(ids: batch.songs).map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) })
    }

    private struct AnyRandom: RandomNumberGenerator {
        var base: any RandomNumberGenerator
        mutating func next() -> UInt64 { base.next() }
    }
}
