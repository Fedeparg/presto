import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Una fuente que solo sabe lo que se le dice, y que contesta a «Obtener información» cuando se le deja.
@MainActor
private final class InfoSource: PageSource {
    var page: PageContent?
    var known = MusicLinks()
    var menu: LibraryMenuState?
    var canEditLibrary = false
    /// Lo que la fuente añade a lo que ya se sabe.
    var complete: (ItemInfo) -> ItemInfo = { $0 }
    /// Con `true`, no contesta hasta que se llame a `answer()`.
    var waits = false
    private(set) var asked: [LibraryTarget] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func cachedState(for route: Route) -> PageState? { page.map { PageState(content: $0) } }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
    func links(of target: LibraryTarget) -> MusicLinks { known }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { menu }

    func completeInfo(_ info: ItemInfo, of target: LibraryTarget) async -> ItemInfo {
        asked.append(target)
        if waits { await withCheckedContinuation { waiting.append($0) } }
        return complete(info)
    }

    /// Deja contestar a las que estaban esperando.
    func answer() {
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

private let english = Locale(identifier: "en_US")
private let link = URL(string: "https://music.apple.com/es/song/5")!
private let cover = ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg")

private func keys(_ info: ItemInfo) -> [[InfoField.Key]] { InfoFields.sections(for: info, locale: english).map { $0.fields.map(\.key) } }

private func value(_ key: InfoField.Key, of info: ItemInfo) -> String? {
    InfoFields.sections(for: info, locale: english, timeZone: .gmt).flatMap(\.fields).first { $0.key == key }?.value
}

@MainActor
@Suite("Obtener información: de qué hay y qué dice de sí")
struct ItemInfoTests {
    private let row = TrackRow(id: "5", number: 3, title: "Faro", artist: "Ana", album: "Costa", durationMs: 247_000, artwork: cover, isExplicit: true)

    @Test func unaFilaDiceLoQueLleva() throws {
        let info = try #require(ItemInfo(.track(row, route: .librarySongs)))
        #expect(info == ItemInfo(id: "song:5", kind: .song, title: "Faro", artist: "Ana", album: "Costa", artwork: cover, trackNumber: 3, durationMs: 247_000, isExplicit: true))
    }

    @Test func loQueLlegaVacíoNoEsUnDato() throws {
        let info = try #require(ItemInfo(.track(TrackRow(id: "5", title: "Faro", artist: "", album: ""), route: .home)))
        #expect(info.artist == nil && info.album == nil)
        #expect(keys(info) == [[.kind]], "solo se sabe qué es")
    }

    @Test func unVídeoEnUnaListaYEnSuTarjeta() throws {
        var video = row
        video.isVideo = true
        #expect(try #require(ItemInfo(.track(video, route: .home))).kind == .musicVideo)
        let card = MediaCard(id: "v", title: "Faro", subtitle: "Ana", artwork: cover, shape: .wide, isExplicit: true, playable: .video(VideoItem(id: "i.v", catalogID: "77", title: "Faro", artist: "")))
        let info = try #require(ItemInfo(.card(card)))
        #expect(info == ItemInfo(id: "video:i.v", kind: .musicVideo, title: "Faro", artist: "Ana", artwork: cover, isExplicit: true), "sin artista en el vídeo, el de la tarjeta")
    }

    @Test func lasTarjetasDeÁlbumPlaylistYCanción() throws {
        let album = MediaCard(id: "70", title: "Costa", subtitle: "Ana", artwork: cover, isExplicit: true, route: .album(id: "70", library: false))
        #expect(try #require(ItemInfo(.card(album))) == ItemInfo(id: "album:70", kind: .album, title: "Costa", artist: "Ana", artwork: cover, isExplicit: true))
        let playlist = MediaCard(id: "pl.1", title: "Tarde", subtitle: "Apple Music", route: .playlist(id: "pl.1", library: false))
        #expect(try #require(ItemInfo(.card(playlist))) == ItemInfo(id: "playlist:pl.1", kind: .playlist, title: "Tarde", artist: "Apple Music"))
        var bare = row
        bare.artwork = nil
        let song = MediaCard(id: "5", title: "Faro", artwork: cover, playable: .track(bare))
        #expect(try #require(ItemInfo(.card(song))).artwork == cover, "la carátula de la tarjeta, si la fila no trae")
        #expect(try #require(ItemInfo(.card(song))).kind == .song)
    }

    /// De un artista, una emisora o una lista no hay información: ni panel ni orden en el menú.
    @Test func loDemásNoTiene() {
        let others = [
            MediaCard(id: "9", title: "Ana", shape: .circle, route: .artist(id: "9", library: false)),
            MediaCard(id: "ra.1", title: "Emisora", route: .station(id: "ra.1"), playable: .station(id: "ra.1", isLive: false)),
            MediaCard(id: "s", title: "Lista", route: .shelf(id: "s", title: "Lista")),
            MediaCard(id: "x", title: "Nada"),
            MediaCard(id: "t", title: "Varias", playable: .tracks([row])),
        ]
        for card in others {
            #expect(ItemInfo(.card(card)) == nil, "\(card.title)")
            #expect(!LibraryTarget.card(card).hasInfo, "\(card.title)")
        }
    }

    /// La orden del menú se ofrece exactamente para lo que el panel sabe enseñar.
    @Test func laOrdenSeOfreceParaLoMismoQueElPanel() {
        var video = row
        video.isVideo = true
        let targets: [LibraryTarget] = [
            .track(row, route: .home), .track(video, route: .home),
            .card(MediaCard(id: "70", title: "Costa", route: .album(id: "70", library: true))),
            .card(MediaCard(id: "p", title: "Tarde", route: .playlist(id: "p", library: true))),
            .card(MediaCard(id: "5", title: "Faro", playable: .track(row))),
            .card(MediaCard(id: "v", title: "Faro", playable: .video(VideoItem(id: "v", title: "Faro")))),
            .card(MediaCard(id: "9", title: "Ana", route: .artist(id: "9", library: false))),
            .card(MediaCard(id: "ra", title: "Emisora", route: .station(id: "ra"))),
        ]
        for target in targets { #expect(target.hasInfo == (ItemInfo(target) != nil), "\(target.name)") }
        #expect(targets.count { $0.hasInfo } == 6)
    }
}

@MainActor
@Suite("Obtener información: qué campos salen con qué datos")
struct InfoFieldsTests {
    private let song = ItemInfo(
        id: "song:5", kind: .song, title: "Faro", artist: "Ana", album: "Costa", trackNumber: 3, discNumber: 1, trackCount: 12, durationMs: 247_000,
        genre: "Pop", releaseDate: "2025-11-07", recordLabel: "Discos Inventados", copyright: "℗ 2025 Discos Inventados", isExplicit: true,
        dateAdded: Date(timeIntervalSince1970: 1_700_000_000), isInLibrary: true, isFavorite: false, link: link
    )

    @Test func unaCanciónConTodo() {
        #expect(keys(song) == [
            [.kind, .artist, .album, .track, .disc, .duration, .genre, .released, .rating],
            [.inLibrary, .favorite, .added],
            [.label, .copyright],
            [.link],
        ])
        #expect(value(.kind, of: song) == L10n.infoSong.text)
        #expect(value(.track, of: song) == L10n.positionOf.text("3", "12"))
        #expect(value(.disc, of: song) == "1")
        #expect(value(.duration, of: song) == "4:07")
        let duration = InfoFields.sections(for: song, locale: english).flatMap(\.fields).first { $0.key == .duration }
        #expect(duration?.spoken == TrackSpeech.spoken(milliseconds: 247_000), "VoiceOver no la lee como una hora")
        #expect(value(.released, of: song) == "November 7, 2025")
        #expect(value(.rating, of: song) == L10n.explicit.text)
        #expect(value(.inLibrary, of: song) == L10n.infoYes.text && value(.favorite, of: song) == L10n.infoNo.text)
        #expect(value(.added, of: song) == "November 14, 2023")
        #expect(value(.link, of: song) == "https://music.apple.com/es/song/5")
    }

    @Test func cadaGrupoLlevaSuTítuloYElPrimeroNinguno() {
        let sections = InfoFields.sections(for: song, locale: english)
        #expect(sections.map(\.kind) == [.details, .library, .release, .link])
        #expect(sections.map(\.title) == [nil, L10n.library.text, L10n.infoRelease.text, L10n.infoAppleMusic.text])
    }

    /// Lo que no se sabe no sale: ni la fila, ni el grupo, ni un «desconocido».
    @Test func loQueNoHayNoSeEnseña() {
        let bare = ItemInfo(id: "song:5", kind: .song, title: "Faro")
        #expect(keys(bare) == [[.kind]])
        var some = bare
        some.durationMs = 0
        some.trackNumber = 0
        some.discNumber = 0
        some.genre = "  "
        some.releaseDate = "pronto"
        some.audioTraits = ["lossy-stereo"]
        some.copyright = ""
        #expect(keys(some) == [[.kind]], "un cero, un texto en blanco o una fecha que no lo es tampoco son datos")
        for info in [bare, some, song] {
            let values = InfoFields.sections(for: info, locale: english).flatMap(\.fields).map(\.value)
            #expect(!values.contains { $0.isEmpty || $0.localizedCaseInsensitiveContains("unknown") || $0.localizedCaseInsensitiveContains("desconocid") })
        }
    }

    /// La fecha del álbum va con su edición, no como la de la canción, y solo si de la canción no se sabe.
    @Test func laFechaDelÁlbumDeUnaCanciónVaAparte() {
        var some = song
        some.albumReleaseDate = "2026-02-03"
        #expect(value(.albumReleased, of: some) == nil && value(.released, of: some) == "November 7, 2025")
        some.releaseDate = nil
        #expect(value(.released, of: some) == nil && value(.albumReleased, of: some) == "February 3, 2026")
        #expect(keys(some)[2] == [.albumReleased, .label, .copyright])
    }

    /// Que no sea explícito no quiere decir que sea apto: sin la marca, no se dice nada.
    @Test func laClasificaciónSoloSiEsExplícito() {
        var clean = song
        clean.isExplicit = false
        #expect(value(.rating, of: clean) == nil)
    }

    @Test func elPuestoSinSaberCuántasHay() {
        #expect(InfoFields.position(3, of: nil, locale: english) == "3")
        #expect(InfoFields.position(3, of: 2, locale: english) == "3", "un total menor que el puesto no se cree")
        #expect(InfoFields.position(nil, of: 12, locale: english) == nil)
        #expect(InfoFields.position(1200, of: 1500, locale: english) == L10n.positionOf.text("1200", "1500"), "sin separador de millares")
    }

    @Test func laFechaDePublicación() {
        #expect(InfoFields.releaseDate("2025-11-07", locale: english) == "November 7, 2025")
        #expect(InfoFields.releaseDate("2025-11-07", locale: Locale(identifier: "es_ES")) == "7 de noviembre de 2025")
        #expect(InfoFields.releaseDate("2025", locale: english) == "2025", "a veces Apple solo da el año")
        #expect(InfoFields.releaseDate("", locale: english) == nil)
        #expect(InfoFields.releaseDate("20251107", locale: english) == nil)
    }

    @Test func unÁlbum() {
        var album = ItemInfo(
            id: "album:70", kind: .album, title: "Costa", artist: "Ana", trackCount: 12, durationMs: 3_725_000, genre: "Pop", releaseDate: "2025",
            recordLabel: "Discos Inventados", upc: "00602508574665", audioTraits: ["atmos", "lossless", "lossy-stereo", "spatial"], lastModified: nil, link: link
        )
        #expect(keys(album) == [[.kind, .artist, .trackCount, .duration, .genre, .released, .audio], [.label, .upc], [.link]])
        #expect(value(.kind, of: album) == L10n.infoAlbum.text)
        #expect(value(.trackCount, of: album) == "12")
        #expect(value(.duration, of: album) == "1:02:05")
        #expect(value(.audio, of: album) == "\(L10n.infoAtmos.text), \(L10n.infoLossless.text)")
        album.isCompilation = true
        #expect(value(.kind, of: album) == L10n.infoCompilation.text)
        album.isSingle = true
        #expect(value(.kind, of: album) == L10n.infoSingle.text)
        // Una canción no enseña cuántas tiene su álbum como dato suelto, ni un álbum su pista.
        #expect(!keys(album).joined().contains(.track) && !keys(album).joined().contains(.album))
    }

    @Test func laCalidadDelSonido() {
        #expect(InfoFields.audio([]) == nil)
        #expect(InfoFields.audio(["lossy-stereo"]) == nil, "la que tiene todo no se dice")
        #expect(InfoFields.audio(["lossless", "lossy-stereo"]) == L10n.infoLossless.text)
        #expect(InfoFields.audio(["hi-res-lossless", "lossless"]) == L10n.infoHiResLossless.text, "la alta resolución ya es sin pérdida")
        #expect(InfoFields.audio(["spatial"]) == L10n.infoSpatial.text)
        #expect(InfoFields.audio(["atmos", "spatial", "algo-nuevo"]) == L10n.infoAtmos.text, "y lo que no se conoce no se inventa")
    }

    @Test func unaPlaylistDiceQuiénLaHaHecho() {
        let playlist = ItemInfo(
            id: "playlist:p", kind: .playlist, title: "Tarde", artist: "Apple Music", trackCount: 100,
            dateAdded: Date(timeIntervalSince1970: 1_700_000_000), lastModified: Date(timeIntervalSince1970: 1_760_000_000), isInLibrary: true
        )
        #expect(keys(playlist) == [[.kind, .curator, .trackCount], [.inLibrary, .added, .modified]])
        #expect(InfoFields.sections(for: playlist, locale: english).first?.fields[1].label == L10n.infoCurator.text)
        #expect(value(.modified, of: playlist) == "October 9, 2025")
    }

    /// Cada texto del panel está en los dos idiomas, y no se ha quedado la clave.
    @Test func losTextosEstánEnLosDosIdiomas() throws {
        for language in ["en", "es"] {
            let bundle = try #require(L10n.bundle.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
            for key in L10n.allCases where key.rawValue.hasPrefix("info.") {
                let text = bundle.localizedString(forKey: key.rawValue, value: "¿?", table: nil)
                #expect(text != "¿?" && text != key.rawValue && !text.isEmpty, "\(language): \(key.rawValue)")
            }
        }
    }
}

@MainActor
@Suite("Obtener información: el panel de la ventana")
struct InfoPanelTests {
    private let source = InfoSource()
    private let route = Route.album(id: "70", library: false)
    private let tracks = [
        TrackRow(id: "1", number: 1, title: "Uno", artist: "Ana", durationMs: 100_000),
        TrackRow(id: "2", number: 2, title: "Dos", artist: "Ana", durationMs: 200_000, isExplicit: true),
    ]
    private var header: DetailHeader { DetailHeader(title: "Costa", subtitle: "Ana", artwork: cover) }

    private func makeRoot(at route: Route? = nil) -> RootModel {
        let root = RootModel(source: source, initialRoute: route ?? self.route, isDebugPanelVisible: false, defaults: .temporary())
        // Ninguna prueba toca el portapapeles ni habla.
        root.info.copy = { _ in }
        root.info.say = { _ in }
        return root
    }

    @Test func unaCanciónDeSuÁlbumTomaLaCarátulaYElNombreDeLaPágina() throws {
        source.page = .detail(header, tracks: tracks, more: [])
        source.known = MusicLinks(address: link)
        let info = try #require(makeRoot().knownInfo(of: .track(tracks[1], route: route)))
        #expect(info == ItemInfo(id: "song:2", kind: .song, title: "Dos", artist: "Ana", album: "Costa", artwork: cover, trackNumber: 2, durationMs: 200_000, isExplicit: true, link: link))
    }

    @Test func elÁlbumQueSeVeYaTieneContadasSusCanciones() throws {
        source.page = .detail(header, tracks: tracks, more: [])
        let root = makeRoot()
        let target = try #require(root.pageTarget)
        let info = try #require(root.knownInfo(of: target))
        #expect(info == ItemInfo(id: "album:70", kind: .album, title: "Costa", artist: "Ana", artwork: cover, trackCount: 2, durationMs: 300_000, isExplicit: true))
        // Con una sin duración, la suma se quedaría corta: no se da.
        source.page = .detail(header, tracks: tracks + [TrackRow(id: "3", title: "Tres", artist: "Ana")], more: [])
        let partial = try #require(makeRoot().knownInfo(of: target))
        #expect(partial.trackCount == 3 && partial.durationMs == nil)
    }

    /// A medio cargar, las canciones que hay no son las que son: ni se cuentan ni se suman.
    @Test func elÁlbumAMedioCargarNoDaTotales() throws {
        var half = header
        half.hasAllTracks = false
        source.page = .detail(half, tracks: tracks, more: [])
        let root = makeRoot()
        let target = try #require(root.pageTarget)
        let info = try #require(root.knownInfo(of: target))
        #expect(info.title == "Costa" && info.artist == "Ana" && info.artwork == cover, "lo demás sí se sabe")
        #expect(info.trackCount == nil && info.durationMs == nil)
    }

    /// La tarjeta de otro álbum, vista desde una página que no es la suya, solo dice lo que lleva.
    @Test func unaTarjetaEnOtraPáginaNoTomaNadaDeElla() throws {
        source.page = .detail(header, tracks: tracks, more: [])
        let other = MediaCard(id: "71", title: "Otro", subtitle: "Eva", route: .album(id: "71", library: false))
        #expect(try #require(makeRoot().knownInfo(of: .card(other))) == ItemInfo(id: "album:71", kind: .album, title: "Otro", artist: "Eva"))
    }

    /// Si está en la biblioteca y si es favorita lo sabe el menú de edición: apagada, no se pregunta ni se enseña.
    @Test(arguments: [true, false]) func loDeLaBibliotecaSoloConLaEdiciónEncendida(_ canEdit: Bool) throws {
        source.canEditLibrary = canEdit
        source.menu = LibraryMenuState(membership: .canRemove, isFavorite: true)
        let info = try #require(makeRoot(at: .home).knownInfo(of: .track(tracks[0], route: .home)))
        #expect(info.isInLibrary == (canEdit ? true : nil) && info.isFavorite == (canEdit ? true : nil))
        source.menu = LibraryMenuState(membership: .canAdd, isFavorite: nil)
        let outside = try #require(makeRoot(at: .home).knownInfo(of: .track(tracks[0], route: .home)))
        #expect(outside.isInLibrary == (canEdit ? false : nil) && outside.isFavorite == nil, "un vídeo no se marca: no se dice si lo es")
    }

    @Test func seAbreEnElActoYSeCompletaCuandoContestaLaFuente() async throws {
        source.waits = true
        source.complete = { var info = $0; info.genre = "Pop"; return info }
        let root = makeRoot(at: .home), target = LibraryTarget.track(tracks[0], route: .home)
        root.showInfo(of: target)
        let known = try #require(root.knownInfo(of: target))
        #expect(root.info.isPresented && root.info.item == known, "sin esperar a nadie")
        let completion = try #require(root.info.completion)
        // La fuente recibe la pregunta en cuanto arranca la tarea.
        while source.asked.isEmpty { await Task.yield() }
        #expect(source.asked == [target])
        source.answer()
        await completion.value
        #expect(root.info.item?.genre == "Pop" && root.info.isPresented)
    }

    @Test func siSeCierraAntesLaRespuestaYaNoVale() async throws {
        source.waits = true
        source.complete = { var info = $0; info.genre = "Pop"; return info }
        let root = makeRoot(at: .home)
        root.showInfo(of: .track(tracks[0], route: .home))
        let completion = try #require(root.info.completion)
        while source.asked.isEmpty { await Task.yield() }
        root.info.close()
        #expect(!root.info.isPresented && root.info.completion == nil)
        source.answer()
        await completion.value
        #expect(root.info.item?.genre == nil, "se queda lo último que se vio, para que no se vacíe mientras se va")
    }

    @Test func siSePideOtraLaRespuestaDeLaPrimeraNoLaPisa() async throws {
        source.waits = true
        source.complete = { var info = $0; info.genre = "de " + $0.title; return info }
        let root = makeRoot(at: .home)
        root.showInfo(of: .track(tracks[0], route: .home))
        let first = try #require(root.info.completion)
        while source.asked.count < 1 { await Task.yield() }
        root.showInfo(of: .track(tracks[1], route: .home))
        let second = try #require(root.info.completion)
        while source.asked.count < 2 { await Task.yield() }
        source.answer()
        await first.value
        await second.value
        #expect(root.info.item?.title == "Dos" && root.info.item?.genre == "de Dos")
    }

    @Test func deUnArtistaNoSeAbre() {
        let root = makeRoot(at: .home)
        root.showInfo(of: .card(MediaCard(id: "9", title: "Ana", route: .artist(id: "9", library: false))))
        #expect(!root.info.isPresented && root.info.item == nil && source.asked.isEmpty)
    }

    /// ⌘I informa de la canción elegida y, si no hay ninguna, del álbum o la playlist que se ve.
    @Test func deQuéInformaElAtajo() throws {
        source.page = .detail(header, tracks: tracks, more: [])
        let root = makeRoot()
        #expect(root.infoTarget == root.pageTarget && root.pageTarget != nil)
        root.page(for: root.navigation.current).click(1)
        #expect(root.infoTarget == .track(tracks[1], route: route))
        source.page = .grid(title: "Álbumes", [])
        let grid = makeRoot(at: .libraryAlbums)
        #expect(grid.infoTarget == nil && grid.pageTarget == nil, "en una rejilla sin nada elegido no hay de qué informar")
        // Y desde código, como lo hace la prueba automática.
        UIAutomation.root = root
        defer { UIAutomation.root = nil }
        #expect(UIAutomation.showInfo(ofTrackAt: 0) && UIAutomation.infoTitle == "Uno" && UIAutomation.isInfoOpen)
        #expect(!UIAutomation.showInfo(ofTrackAt: 9), "no hay tal fila")
        UIAutomation.closeInfo()
        #expect(!UIAutomation.isInfoOpen && UIAutomation.infoTitle == nil && UIAutomation.infoRows.isEmpty)
        #expect(UIAutomation.showInfoOfPage() && UIAutomation.infoTitle == "Costa")
        #expect(UIAutomation.infoRows.first == "\(L10n.infoKind.text): \(L10n.infoAlbum.text)")
    }

    @Test func copiarElEnlace() {
        let model = InfoModel()
        var copied: [String] = [], said: [String] = []
        model.copy = { copied.append($0) }
        model.say = { said.append($0) }
        #expect(!model.copyLink(), "sin nada abierto")
        model.show(ItemInfo(id: "song:5", kind: .song, title: "Faro")) { $0 }
        #expect(!model.copyLink() && copied.isEmpty && said.isEmpty, "lo que no está en el catálogo no tiene dirección")
        model.show(ItemInfo(id: "song:5", kind: .song, title: "Faro", link: link)) { $0 }
        #expect(model.copyLink())
        #expect(copied == ["https://music.apple.com/es/song/5"] && said == [L10n.infoLinkCopied.text], "y se le dice a quien no lo ve")
    }

    // MARK: La vista de verdad

    private static let credits = [
        CreditSection(id: "1", kind: .performers, people: [.init(name: "Ana", roles: ["Voz", "Piano"])]),
        CreditSection(id: "2", kind: .other("IMAGEN"), people: [.init(name: "Eva")]),
    ]

    /// Silueta mientras llegan; después los grupos, que no se los puede tener, o por qué no se han podido traer.
    @Test func losCréditosDeUnaCanción() async throws {
        let model = InfoModel()
        var answers: [CreditsAnswer] = [.failed("Sin conexión"), .found([]), .found(Self.credits)]
        var waiting: CheckedContinuation<Void, Never>?
        model.show(ItemInfo(id: "song:5", kind: .song, title: "Faro", link: link), credits: {
            await withCheckedContinuation { waiting = $0 }
            return answers.removeFirst()
        }) { $0 }
        let mounted = Mounted(InfoPanel(model: model), size: CGSize(width: 700, height: 900), isAccessible: true)
        defer { mounted.close() }
        func labels() -> [String] { mounted.elements.map(\.label) }
        func answer() async {
            while waiting == nil { await Task.yield() }
            waiting?.resume()
            waiting = nil
            await model.creditsLoad?.value
            await mounted.settle(20)
        }
        await mounted.settle(12)
        #expect(model.credits == .loading)
        #expect(labels().contains("\(L10n.credits.text), \(L10n.loading.text)") && !labels().contains("Nombre"), "la silueta no se lee")
        await answer()
        #expect(mounted.elements.contains { $0.label == "Sin conexión" || $0.value == "Sin conexión" })
        try #require(mounted.element(L10n.retry.text)).press()
        #expect(model.credits == .loading)
        await answer()
        #expect(mounted.elements.contains { $0.label == L10n.creditsEmpty.text || $0.value == L10n.creditsEmpty.text } && mounted.element(L10n.retry.text) == nil)
        model.loadCredits()
        await answer()
        #expect(mounted.element("Ana")?.value == "Voz, Piano" && mounted.element("Eva") != nil)
        #expect(labels().contains(L10n.creditsPerformers.text) || mounted.elements.contains { $0.value == L10n.creditsPerformers.text })
        #expect(Self.credits[1].title == "Imagen", "Apple lo da en mayúsculas")
    }

    /// Los de la anterior no salen en la siguiente, ni salen donde no los puede haber.
    @Test func losCréditosSonDeLoQueSeEnseña() async {
        let model = InfoModel()
        let credits = Self.credits
        model.show(ItemInfo(id: "song:5", kind: .song, title: "Faro"), credits: { .found(credits) }) { $0 }
        let first = model.creditsLoad
        model.show(ItemInfo(id: "album:7", kind: .album, title: "Costa")) { $0 }
        await first?.value
        #expect(model.credits == .none)
        model.loadCredits()
        #expect(model.credits == .none)
        // La hoja cuenta con ellos desde el principio: no crece al llegar.
        let without = InfoPanel.idealHeight(rows: 4, sections: 2, textScale: 1)
        #expect(InfoPanel.idealHeight(rows: 4, sections: 2, hasCredits: true, textScale: 1) > without)
    }

    @Test func elCompositorVaTrasElArtista() {
        #expect(keys(ItemInfo(id: "song:5", kind: .song, title: "Faro", artist: "Ana", album: "Costa", composer: "Eva")) == [[.kind, .artist, .composer, .album]])
        #expect(keys(ItemInfo(id: "album:5", kind: .album, title: "Faro", composer: "Eva")) == [[.kind]])
    }

    private func mount(_ info: ItemInfo, textScale: CGFloat = 1) async -> (Mounted, InfoModel, () -> [String]) {
        let model = InfoModel()
        let box = Box()
        model.copy = { box.copied.append($0) }
        model.say = { _ in }
        model.show(info) { $0 }
        let mounted = Mounted(InfoPanel(model: model).environment(\.textScale, textScale), size: CGSize(width: 700, height: 700), isAccessible: true)
        await mounted.settle(12)
        return (mounted, model, { box.copied })
    }

    private final class Box { var copied: [String] = [] }

    private let full = ItemInfo(
        id: "song:5", kind: .song, title: "Faro", artist: "Ana", album: "Costa", trackNumber: 3, trackCount: 12, durationMs: 247_000, genre: "Pop",
        releaseDate: "2025-11-07", recordLabel: "Discos Inventados", isExplicit: true, isInLibrary: true, link: link
    )

    /// VoiceOver lee cada dato como una sola cosa, con su nombre y su valor, y los títulos como cabeceras.
    @Test func cadaDatoSeLeeConSuNombre() async {
        let (mounted, _, _) = await mount(full)
        defer { mounted.close() }
        let fields = InfoFields.sections(for: full).flatMap(\.fields)
        #expect(fields.count == 11)
        // Como texto: sin decir qué son, VoiceOver los da por algo desconocido.
        func isRead(_ field: InfoField) -> Bool { mounted.elements.contains { $0.label == field.label && $0.value == field.spoken ?? field.value && $0.role == "AXStaticText" } }
        _ = await mounted.until { fields.allSatisfy(isRead) }
        let missing = fields.filter { !isRead($0) }.map(\.label)
        #expect(missing.isEmpty, "\(missing)")
        let texts = mounted.elements.map(\.value) + mounted.elements.map(\.label)
        #expect(texts.contains("Faro") && texts.contains("Ana"), "el título y quién lo firma, arriba")
        #expect(!mounted.elements.contains { $0.label == L10n.infoDisc.text || $0.label == L10n.infoCopyright.text }, "lo que no se sabe no tiene fila")
    }

    @Test func elBotónCopiaElEnlace() async throws {
        let (mounted, _, copied) = await mount(full)
        defer { mounted.close() }
        #expect(await mounted.until { mounted.elements.contains { $0.role == "AXButton" && $0.label == L10n.copyLink.text } })
        let button = try #require(mounted.elements.first { $0.role == "AXButton" && $0.label == L10n.copyLink.text })
        button.press()
        #expect(await mounted.until { copied() == [link.absoluteString] })
    }

    @Test func sinEnlaceNoHayBotónDeCopiar() async {
        var info = full
        info.link = nil
        let (mounted, _, _) = await mount(info)
        defer { mounted.close() }
        #expect(await mounted.until { mounted.elements.contains { $0.label == L10n.infoGenre.text } })
        #expect(!mounted.elements.contains { $0.label == L10n.copyLink.text })
        #expect(!mounted.elements.contains { $0.label == L10n.infoLink.text })
    }

    /// Al completarse, lo nuevo se ve sin volver a abrir el panel.
    @Test func loQueLlegaDespuésSeVe() async {
        var bare = full
        bare.genre = nil
        let model = InfoModel()
        model.copy = { _ in }
        model.say = { _ in }
        let source = InfoSource()
        source.waits = true
        source.complete = { var info = $0; info.genre = "Jazz"; return info }
        model.show(bare) { await source.completeInfo($0, of: .track(TrackRow(id: "5", title: "Faro", artist: "Ana"), route: .home)) }
        let mounted = Mounted(InfoPanel(model: model), size: CGSize(width: 700, height: 700), isAccessible: true)
        defer { mounted.close() }
        #expect(await mounted.until { mounted.elements.contains { $0.label == L10n.columnAlbum.text } })
        #expect(!mounted.elements.contains { $0.label == L10n.infoGenre.text })
        while source.asked.isEmpty { await Task.yield() }
        source.answer()
        #expect(await mounted.until { mounted.elements.contains { $0.label == L10n.infoGenre.text && $0.value == "Jazz" } })
    }

    /// El panel crece con el texto de la app, la mitad que él, y nunca más alto que su tope.
    @Test func elTamañoSigueAlTexto() async {
        #expect(InfoPanel.width(textScale: 1) == 460 && InfoPanel.width(textScale: 2) == 690)
        #expect(InfoPanel.idealHeight(rows: 4, sections: 1, textScale: 1) < InfoPanel.idealHeight(rows: 6, sections: 2, textScale: 1))
        #expect(InfoPanel.idealHeight(rows: 4, sections: 1, textScale: 1) < InfoPanel.idealHeight(rows: 4, sections: 1, textScale: 1.5))
        #expect(InfoPanel.idealHeight(rows: 40, sections: 4, textScale: 2) == InfoPanel.maximumHeight)
        for scale in [1.0, 2.0] {
            let (mounted, _, _) = await mount(full, textScale: scale)
            defer { mounted.close() }
            let fitting = mounted.window.contentView?.fittingSize.width ?? 0
            #expect(fitting == InfoPanel.width(textScale: scale), "al \(Int(scale * 100)) %: \(fitting)")
        }
    }

    // MARK: El menú de verdad

    private func menu(of card: MediaCard, canEdit: Bool = false) async -> [String] {
        let recording = RecordingSource()
        recording.canEditLibrary = canEdit
        let root = RootModel(source: recording, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let mounted = Mounted(MediaCardView(card: card, side: 160).environment(root).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading), size: CGSize(width: 300, height: 300))
        defer { mounted.close() }
        await mounted.settle()
        return mounted.menu(x: 60, y: 60)
    }

    /// El clic derecho de la tarjeta de un álbum o de una playlist la ofrece la última, con su símbolo; el de un
    /// artista, no.
    @Test func elClicDerechoLaOfrece() async {
        let album = await menu(of: MediaCard(id: "70", title: "Costa", subtitle: "Ana", route: .album(id: "70", library: false)))
        #expect(album.last == L10n.getInfo.text, "\(album)")
        #expect(!album.contains { $0.contains("(sin símbolo)") })
        let edited = await menu(of: MediaCard(id: "70", title: "Costa", subtitle: "Ana", route: .album(id: "70", library: false)), canEdit: true)
        #expect(edited.last == L10n.getInfo.text && edited.count > album.count, "\(edited)")
        let playlist = await menu(of: MediaCard(id: "p", title: "Tarde", route: .playlist(id: "p", library: true)))
        #expect(playlist.last == L10n.getInfo.text)
        let artist = await menu(of: MediaCard(id: "9", title: "Ana", shape: .circle, route: .artist(id: "9", library: false)))
        #expect(!artist.contains(L10n.getInfo.text), "\(artist)")
    }

    // MARK: Puesto en la ventana

    /// La ventana lleva la hoja: al abrir el panel se pone, y al cerrarlo se quita.
    @Test func laVentanaLoEnseñaComoHoja() async throws {
        let root = makeRoot(at: .home)
        let window = SheetCatcher(contentRect: CGRect(x: 0, y: 0, width: 800, height: 700), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Color.clear.modifier(LibraryDialogs(root: root)))
        defer { window.contentView = nil }
        func until(_ condition: () -> Bool) async -> Bool {
            await eventually {
                window.contentView?.layoutSubtreeIfNeeded()
                return condition()
            }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.caught.isEmpty, "no se abre sola")
        root.info.show(full) { $0 }
        #expect(await until { !window.caught.isEmpty })
        let sheet = try #require(window.caught.first)
        #expect(sheet.frame.width == InfoPanel.width(textScale: 1) && sheet.frame.height < 800, "cabe en la pantalla más baja: \(sheet.frame.size)")
        root.info.close()
        #expect(await until { window.caught.isEmpty })
    }

    /// En la barra de menús lleva ⌘I, con una canción elegida y sin ella. Sin nada de lo que informar, sale apagada.
    @Test func laBarraDeMenúsLaLlevaConSuAtajo() throws {
        func item(_ root: RootModel?) throws -> NSMenuItem {
            let menu = NSHostingMenu(rootView: SongMenu(root: root))
            menu.update()
            return try #require(menu.items.first { $0.title == L10n.getInfo.text }, "\(menu.items.map(\.title))")
        }
        source.page = .detail(header, tracks: tracks, more: [])
        let root = makeRoot()
        let ofPage = try item(root)
        root.page(for: root.navigation.current).click(1)
        let ofTrack = try item(root), ofNothing = try item(nil)
        let page = root.page(for: root.navigation.current)
        page.say = { _ in }
        page.selectAll(count: tracks.count)
        #expect(root.infoTarget == nil, "ni de una de ellas ni del álbum")
        let ofSeveral = try item(root)
        for item in [ofPage, ofTrack, ofNothing, ofSeveral] { #expect(item.keyEquivalent == "i" && item.keyEquivalentModifierMask == .command) }
        #expect(ofPage.isEnabled && ofTrack.isEnabled && !ofNothing.isEnabled && !ofSeveral.isEnabled)
        root.info.close()
    }
}

/// Una ventana que se da por visible sin estarlo y se queda las hojas que le ponen, sin enseñarlas: una hoja de
/// verdad saldría en la pantalla de quien está usando el Mac.
private final class SheetCatcher: NSWindow {
    private(set) var caught: [NSWindow] = []
    private var handlers: [(NSApplication.ModalResponse) -> Void] = []

    override var isVisible: Bool { true }
    override var sheets: [NSWindow] { caught }
    override var attachedSheet: NSWindow? { caught.first }

    override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        caught.append(sheet)
        handlers.append(handler ?? { _ in })
    }

    override func endSheet(_ sheet: NSWindow, returnCode: NSApplication.ModalResponse) {
        guard let index = caught.firstIndex(of: sheet) else { return }
        caught.remove(at: index)
        handlers.remove(at: index)(returnCode)
    }

    override func endSheet(_ sheet: NSWindow) { endSheet(sheet, returnCode: .stop) }
}
