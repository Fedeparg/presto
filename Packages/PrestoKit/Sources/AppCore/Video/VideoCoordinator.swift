import Foundation
import Metrics
import MusicAPI
import Observation
import PrestoUI
import Store
import VideoEngine

/// Une la ventana de vídeo con el motor de vídeo, y reparte el sonido con el reproductor de música.
///
/// Dos reglas: el motor existe solo mientras la ventana está abierta, y nunca suenan la música y el vídeo a la
/// vez (son dos reproductores distintos y el sistema no lo impide). El último al que se le da a reproducir calla al otro.
@MainActor
public final class VideoCoordinator {
    /// Lo que pinta la ventana de vídeo.
    public let video = VideoPlayerModel()

    /// Token de la app, de la cuenta y tienda. Con `true`, tokens nuevos aunque haya guardados.
    typealias SessionProvider = @MainActor (_ forceRefresh: Bool) async throws -> VideoSession

    private let player: PlayerCoordinator
    private let resolver: VideoResolver
    private let state: StateStore?
    private let session: SessionProvider
    private let makeEngine: @MainActor () -> any VideoPlaying

    private var engine: (any VideoPlaying)?
    private var loading: Task<Void, Never>?
    private var musicWatch: Task<Void, Never>?
    private var volumeWatch: Task<Void, Never>?
    /// El número con el que se ha pedido, para «Abrir en Música» y para buscar otro si Apple no lo tiene.
    private var catalogID: String?
    /// Lo último que se ha pedido es que suene. Un vídeo que se está cargando no se puede pausar todavía:
    /// si se pidió, se pausa en cuanto empieza.
    private var wantsPlayback = false
    /// El motor ha dicho que está parado después de la última pausa. Si vuelve a sonar desde ahí es que lo han
    /// reanudado desde fuera; antes, es un aviso que llega tarde o el vídeo que acaba de cargar.
    private var isPauseConfirmed = false
    /// El motor está parado, según lo último que ha dicho.
    private var isEngineStopped = false
    /// Cada recuperación se intenta una vez por vídeo.
    private var triedEquivalent = false
    private var triedFreshTokens = false

    init(
        player: PlayerCoordinator, access: APIAccess, state: StateStore? = nil, session: @escaping SessionProvider,
        makeEngine: @escaping @MainActor () -> any VideoPlaying = { VideoEngine() }
    ) {
        self.player = player
        resolver = VideoResolver(access: access)
        self.state = state
        self.session = session
        self.makeEngine = makeEngine
        var actions = VideoActions()
        actions.play = { [weak self] in self?.play() }
        actions.pause = { [weak self] in self?.pause() }
        actions.seek = { [weak self] in self?.engine?.seek(to: $0) }
        actions.setVolume = { [weak self] in self?.setVolume($0) }
        actions.retry = { [weak self] in if let self, let item = self.video.item { self.start(item) } }
        actions.openInMusic = { [weak self] in self?.addressInMusic() }
        actions.close = { [weak self] in self?.close() }
        video.actions = actions
    }

    /// El motor de vídeo, y con él sus procesos, solo existe con la ventana abierta.
    var isOpen: Bool { engine != nil }

    /// Abre un vídeo en su ventana. Si había otro, lo sustituye.
    /// - Parameter volume: solo para las comprobaciones; si no, el de la app.
    func open(_ item: VideoItem, volume: Double? = nil) {
        Metrics.event("video.requested")
        let volume = volume ?? player.bar.volume ?? state?.value(for: .playerVolume) ?? 1
        video.present(item, volume: min(max(volume, 0), 1))
        start(item)
    }

    private func start(_ item: VideoItem) {
        triedEquivalent = false
        triedFreshTokens = false
        catalogID = VideoResolver.knownCatalogID(of: item)
        wantsPlayback = true
        silenceMusic()
        watchMusic()
        watchVolume()
        let engine = activeEngine()
        engine.pause()
        video.update(phase: .loading, position: 0, duration: nil)
        load(item, on: engine, freshTokens: false)
    }

    private func load(_ item: VideoItem, on engine: any VideoPlaying, freshTokens: Bool) {
        loading?.cancel()
        // También al recargar el mismo tras un fallo: si estaba en pausa, que empiece no es que lo hayan reanudado.
        isPauseConfirmed = false
        isEngineStopped = false
        loading = Task { [weak self, session, resolver] in
            do {
                let session = try await session(freshTokens)
                let id = if let known = self?.catalogID { known } else { try await resolver.catalogID(of: item) }
                guard !Task.isCancelled, let self else { return }
                self.catalogID = id
                self.loading = nil
                engine.load(id: id, session: session, volume: self.video.volume)
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    private func activeEngine() -> any VideoPlaying {
        if let engine { return engine }
        let engine = makeEngine()
        engine.onChange = { [weak self] in self?.changed($0) }
        self.engine = engine
        video.surface = engine.view
        return engine
    }

    /// Lo que se está pintando de verdad, para las comprobaciones.
    func picture() async -> VideoPicture? { await (engine as? VideoEngine)?.picture() }

    // MARK: Lo que cuenta el motor

    private func changed(_ status: VideoStatus) {
        // Lo que diga del vídeo anterior mientras se prepara el siguiente no cuenta.
        guard loading == nil else { return }
        isEngineStopped = status.phase == .paused || status.phase == .ended
        if isEngineStopped { isPauseConfirmed = true }
        switch status.phase {
        case .failed(let error): recover(from: error)
        case .loading, .playing:
            if !wantsPlayback, status.phase == .playing {
                if isPauseConfirmed {
                    // La tecla de reproducir, o los auriculares: vale lo mismo que el botón de la ventana.
                    wantsPlayback = true
                    silenceMusic()
                } else {
                    engine?.pause()
                }
            }
            video.update(phase: !wantsPlayback ? .paused : status.phase == .playing ? .playing : .loading, position: status.position, duration: status.duration)
        case .paused: video.update(phase: .paused, position: status.position, duration: status.duration)
        case .ended:
            wantsPlayback = false
            video.update(phase: .ended, position: status.duration ?? status.position, duration: status.duration)
        }
    }

    private func recover(from error: VideoError) {
        guard let engine, let item = video.item else { return }
        switch error {
        case .notFound, .needsEquivalent:
            guard !triedEquivalent, let id = catalogID else { break }
            triedEquivalent = true
            loading?.cancel()
            loading = Task { [weak self, resolver] in
                let other = await resolver.equivalent(of: id)
                guard !Task.isCancelled, let self else { return }
                guard let other else { return self.fail(error) }
                self.catalogID = other
                self.load(item, on: engine, freshTokens: false)
            }
            return
        case .unauthorized:
            guard !triedFreshTokens else { break }
            triedFreshTokens = true
            return load(item, on: engine, freshTokens: true)
        default: break
        }
        fail(error)
    }

    private func fail(_ error: any Error) {
        wantsPlayback = false
        // De qué ha fallado, nunca el vídeo.
        Metrics.event("video.failed", (error as? VideoError).map { "\($0)" } ?? "\(type(of: error))")
        video.update(phase: .failed(message: VideoErrorText.describe(error)), position: 0, duration: nil)
    }

    // MARK: Órdenes de la ventana

    private func play() {
        wantsPlayback = true
        silenceMusic()
        engine?.play()
    }

    private func pause() {
        wantsPlayback = false
        // Si ya estaba parado, no habrá otro aviso de que se ha parado.
        isPauseConfirmed = isEngineStopped
        engine?.pause()
    }

    /// Presto tiene un solo volumen: el de la barra del reproductor.
    private func setVolume(_ volume: Double) {
        engine?.setVolume(volume)
        // La barra enseña el suyo y se lo da al siguiente vídeo. `nil`: el sistema no deja cambiarlo.
        if player.bar.volume != nil { player.bar.volume = volume }
        if let setVolume = player.bar.actions.setVolume { setVolume(volume) } else { try? state?.set(volume, for: .playerVolume) }
    }

    /// Mientras hay un vídeo abierto, sigue al de la barra lo cambie quien lo cambie: la propia barra, el
    /// minirreproductor o el teclado. Lo que sale de la ventana de vídeo deja los dos iguales antes de llegar aquí,
    /// así que no vuelve.
    private func watchVolume() {
        guard volumeWatch == nil else { return }
        let bar = player.bar
        // Las comprobaciones abren el vídeo sin sonido con la barra a otro volumen: solo cuentan los cambios.
        var known = bar.volume
        volumeWatch = Task { [weak self] in
            for await _ in Observations({ bar.volume }) {
                guard !Task.isCancelled, let self else { return }
                guard let volume = bar.volume, volume != known else { continue }
                known = volume
                guard volume != self.video.volume else { continue }
                self.video.show(volume: volume)
                self.engine?.setVolume(volume)
            }
        }
    }

    private func addressInMusic() -> URL? {
        // Sin alternar: pausado desde fuera, arrancaría justo antes de que suene en la otra app.
        video.pause()
        let storefront = resolver.access.context?.storefront
        let address = if let storefront, let catalogID { "music://music.apple.com/\(storefront)/music-video/\(catalogID)" } else { "music://" }
        return URL(string: address)
    }

    /// La ventana se ha cerrado, o se tiene que cerrar porque la cuenta es otra: fuera la vista web y sus
    /// procesos. La música no se reanuda sola.
    func close() {
        loading?.cancel()
        loading = nil
        musicWatch?.cancel()
        musicWatch = nil
        volumeWatch?.cancel()
        volumeWatch = nil
        engine?.close()
        engine = nil
        catalogID = nil
        wantsPlayback = false
        video.dismiss()
    }

    // MARK: Reparto del sonido

    private var isMusicPlaying: Bool { player.bar.nowPlaying?.isPlaying == true }

    private func silenceMusic() {
        // Si era una tarjeta cargando sus canciones, la barra vuelve a lo que hubiera.
        player.cancelLoading()
        if isMusicPlaying { player.bar.actions.togglePlayPause?() }
    }

    /// Mientras hay un vídeo abierto: si la música empieza a sonar, por donde sea, el vídeo se pausa.
    private func watchMusic() {
        guard musicWatch == nil else { return }
        let bar = player.bar
        musicWatch = Task { [weak self] in
            for await isPlaying in Observations({ bar.nowPlaying?.isPlaying == true }) {
                guard !Task.isCancelled, let self else { return }
                // El aviso puede llegar tarde: manda lo que esté pasando ahora.
                if isPlaying, self.isMusicPlaying, self.wantsPlayback { self.video.pause() }
            }
        }
    }
}

/// Convierte el fallo de un vídeo en una frase para el usuario.
enum VideoErrorText {
    static func describe(_ error: any Error) -> String { Strings.text(key(for: error)) }

    static func key(for error: any Error) -> String {
        guard let error = error as? VideoError else { return ErrorText.key(for: error) }
        return switch error {
        case .notFound, .needsEquivalent: "error.notFound"
        case .unauthorized: "error.account"
        case .subscriptionRequired: "error.subscription"
        case .restricted: "error.videoRestricted"
        case .deviceLimit: "error.deviceLimit"
        case .network: "error.offline"
        case .timeout, .crashed, .other: "error.generic"
        }
    }
}
