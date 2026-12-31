import Foundation
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
private final class FakeSidebar: PageSource {
    var contents = SidebarContents()
    let playlists = AsyncStream<[SidebarPlaylist]>.makeStream()
    let pins = AsyncStream<[SidebarPin]>.makeStream()
    let account = AsyncStream<SidebarAccount?>.makeStream()
    let resets = AsyncStream<Void>.makeStream()

    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func cachedSidebar() -> SidebarContents { contents }
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { playlists.stream }
    func sidebarPins() -> AsyncStream<[SidebarPin]> { pins.stream }
    func sidebarAccount() -> AsyncStream<SidebarAccount?> { account.stream }
    func pageResets() -> AsyncStream<Void> { resets.stream }
    func play(_ track: TrackRow, in route: Route) {}
    private(set) var orders: [LibraryCommand] = []
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { orders.append(command) }
}

@MainActor
struct SidebarTests {
    private static let playlist = Route.playlist(id: "p.1", library: true)
    private static let pin = SidebarPin(id: "p.1", title: "Una", route: playlist)

    private func root(_ source: FakeSidebar) -> RootModel {
        RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false)
    }

    @Test func whatIsSavedIsThereFromTheStart() {
        let source = FakeSidebar()
        source.contents = SidebarContents(playlists: [SidebarPlaylist(id: "p.1", name: "Una", route: Self.playlist)], pins: [Self.pin])
        #expect(root(source).sidebar == source.contents)
    }

    /// Un fijado y su playlist abren la misma página: solo se marca la fila pulsada.
    @Test func onlyTheClickedRowIsSelected() {
        let source = FakeSidebar()
        source.contents.pins = [Self.pin]
        let root = root(source)
        #expect(root.sidebarItem == .section(.home))

        root.select(.pin(id: "p.1"))
        #expect(root.navigation.current.route == Self.playlist)
        #expect(root.sidebarItem == .pin(id: "p.1"))

        // Abrir algo desde la página no cambia la fila marcada.
        root.open(.album(id: "1", library: false))
        #expect(root.sidebarItem == .pin(id: "p.1"))
        // Pulsarla otra vez vuelve a su primera página.
        root.select(.pin(id: "p.1"))
        #expect(root.navigation.current.route == Self.playlist && !root.navigation.canGoBack)

        root.select(.section(Self.playlist))
        #expect(root.sidebarItem == .section(Self.playlist))
        root.select(.section(.pins))
        #expect(root.sidebarItem == .section(.pins))
        // Una sección que no se elige en la barra lateral también lo desmarca.
        root.select(.pin(id: "p.1"))
        root.showSearch()
        #expect(root.sidebarItem == .section(.search))
        root.select(.section(.pins))
        // Uno que ya no está no lleva a ninguna parte.
        root.select(.pin(id: "p.9"))
        #expect(root.sidebarItem == .section(.pins))
    }

    /// Una carpeta no tiene página, pero tiene que poder marcarse: si no, las flechas se la saltan y no
    /// hay forma de desplegarla con el teclado.
    @Test func aFolderIsMarkedWithoutLeavingThePage() {
        let source = FakeSidebar()
        source.contents.playlists = [SidebarPlaylist(id: "f.0", name: "Fuera", children: [SidebarPlaylist(id: "f.1", name: "Dentro")])]
        let root = root(source)
        root.select(.section(.libraryAlbums))
        root.open(.album(id: "1", library: true))
        root.select(.folder(id: "f.1"))
        #expect(root.sidebarItem == .folder(id: "f.1"))
        #expect(root.navigation.current.route == .album(id: "1", library: true))

        root.select(.section(.libraryAlbums))
        #expect(root.sidebarItem == .section(.libraryAlbums) && root.navigation.current.route == .libraryAlbums)
        // Un cambio de sección que no viene de la barra lateral también la desmarca.
        root.select(.folder(id: "f.1"))
        root.showSearch()
        #expect(root.sidebarItem == .section(.search))
    }

    /// Ir a otra página de la misma sección, por el medio que sea, desmarca la carpeta.
    @Test func movingWithinTheSectionUnmarksTheFolder() {
        let source = FakeSidebar()
        source.contents.playlists = [SidebarPlaylist(id: "f.1", name: "Carpeta")]
        let root = root(source)
        root.select(.section(.libraryAlbums))
        for move in [{ root.open(.album(id: "1", library: true)) }, { root.goBack() }, { root.goForward() }] {
            root.select(.folder(id: "f.1"))
            #expect(root.sidebarItem == .folder(id: "f.1"))
            move()
            #expect(root.sidebarItem == .section(.libraryAlbums))
        }
        // Un botón que no lleva a ninguna parte no cambia nada.
        root.select(.folder(id: "f.1"))
        root.goForward()
        #expect(root.sidebarItem == .folder(id: "f.1"))
    }

    /// Al cambiar de cuenta, el historial y las páginas abiertas son de otra persona.
    @Test func anotherAccountStartsAnEmptyHistory() async {
        for (section, expected) in [(Route.libraryAlbums, Route.libraryAlbums), (Self.playlist, .home)] {
            let source = FakeSidebar(), root = root(source)
            let following = Task { await root.followSidebar() }
            defer { following.cancel() }
            root.select(.section(section))
            root.open(.album(id: "1", library: true))
            let (entry, page) = (root.navigation.current, root.page(for: root.navigation.current))
            source.resets.continuation.yield()
            for _ in 0..<400 where root.navigation.current == entry { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(root.navigation.current.route == expected && !root.navigation.canGoBack)
            #expect(root.navigation.current.id != entry.id && root.page(for: root.navigation.current) !== page)
        }
    }

    /// Una edición empezada con una cuenta no se puede confirmar con otra.
    @Test func anotherAccountClosesTheEditingDialog() async {
        let target = LibraryTarget.card(MediaCard(id: "p.1", title: "Una", route: Self.playlist))
        for prompt in [LibraryPrompt.newPlaylist(target), .rename(target, current: "Una"), .remove(target, name: "Una", isOwnPlaylist: true)] {
            let source = FakeSidebar(), root = root(source)
            root.editing.say = { _ in }
            let following = Task { await root.followSidebar() }
            defer { following.cancel() }
            root.editing.ask(prompt)
            root.editing.draft = "A medias"
            root.editing.show(LibraryNotice(message: "De la otra cuenta"))
            let entry = root.navigation.current
            source.resets.continuation.yield()
            for _ in 0..<400 where root.navigation.current == entry { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(root.editing.prompt == nil && root.editing.draft.isEmpty && root.editing.notice == nil)
            // El diálogo tarda un momento en irse: su botón aún se puede pulsar.
            root.editing.draft = "A medias"
            root.editing.confirm(prompt, in: root)
            #expect(source.orders.isEmpty)
            // Y con la cuenta nueva se puede volver a empezar.
            root.editing.ask(prompt)
            root.editing.draft = "Otra"
            root.editing.prompt = nil
            root.editing.confirm(prompt, in: root)
            #expect(source.orders.count == 1, "el sistema quita el diálogo antes de hacer lo de su botón")
        }
    }

    /// «Obtener información» dice de una canción cuándo se añadió o si es favorita: también es de la otra cuenta.
    @Test func anotherAccountClosesTheInfoPanel() async {
        let source = FakeSidebar(), root = root(source)
        let following = Task { await root.followSidebar() }
        defer { following.cancel() }
        root.open(.album(id: "1", library: true))
        root.showInfo(of: .track(TrackRow(id: "5", title: "Faro", artist: "Ana", album: "Costa"), route: .album(id: "1", library: true)))
        #expect(root.info.isPresented)
        let entry = root.navigation.current
        source.resets.continuation.yield()
        for _ in 0..<400 where root.navigation.current == entry { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(root.navigation.current != entry && !root.info.isPresented)
    }

    /// En Artistas, el elegido y las páginas que se guardan para volver a ellas también son de la otra cuenta.
    @Test func anotherAccountForgetsTheChosenArtist() async {
        let source = FakeSidebar(), root = root(source), artist = Route.artist(id: "r.1", library: true)
        let following = Task { await root.followSidebar() }
        defer { following.cancel() }
        root.select(.section(.libraryArtists))
        root.artists.appeared(in: root.page(for: root.navigation.current))
        root.artists.choose(artist)
        root.artists.listOffset = 400
        let entry = root.navigation.current, old = root.artists.detail
        #expect(old?.route == artist)
        source.resets.continuation.yield()
        for _ in 0..<400 where root.navigation.current == entry { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(root.navigation.current != entry)
        #expect(root.artists.choice == LibraryArtistsModel.everyone && root.artists.detail == nil && root.artists.listOffset == 0)
        // Y si la cuenta nueva tiene uno con el mismo identificador, su página es otra.
        root.artists.appeared(in: root.page(for: root.navigation.current))
        root.artists.choose(artist)
        #expect(root.artists.detail?.route == artist && root.artists.detail !== old)
    }

    /// Lo elegido se quita en otro dispositivo con su página abierta: se marca una fila que exista.
    @Test func aRowThatDisappearsLeavesAnotherMarked() async {
        let source = FakeSidebar()
        source.contents = SidebarContents(playlists: [SidebarPlaylist(id: "p.1", name: "Una", route: Self.playlist), SidebarPlaylist(id: "f.1", name: "Carpeta")], pins: [Self.pin])
        let root = root(source)
        let following = Task { await root.followSidebar() }
        defer { following.cancel() }

        root.select(.pin(id: "p.1"))
        #expect(root.sidebarItem == .pin(id: "p.1"))
        source.pins.continuation.yield([])
        for _ in 0..<400 where !root.sidebar.pins.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(root.navigation.current.route == Self.playlist)
        #expect(root.sidebarItem == .section(Self.playlist))

        // Un álbum no tiene fila propia: queda marcado «Fijados», y se puede pulsar para ir a su página.
        let album = SidebarPin(id: "l.1", title: "Disco", route: .album(id: "l.1", library: true))
        source.pins.continuation.yield([album])
        for _ in 0..<400 where root.sidebar.pins.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        root.select(.pin(id: "l.1"))
        source.pins.continuation.yield([])
        for _ in 0..<400 where !root.sidebar.pins.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(root.navigation.current.route == album.route)
        #expect(root.sidebarItem == .section(.pins))
        root.select(.section(.pins))
        #expect(root.navigation.current.route == .pins)

        root.select(.section(Self.playlist))
        root.select(.folder(id: "f.1"))
        source.playlists.continuation.yield([SidebarPlaylist(id: "p.1", name: "Una", route: Self.playlist)])
        for _ in 0..<400 where root.sidebar.playlists.count > 1 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(root.sidebarItem == .section(Self.playlist))
    }

    /// Las miniaturas siguen el tamaño de barra lateral que haya en Ajustes del Sistema.
    @Test func thumbnailsFollowTheSystemSidebarSize() {
        #expect([SidebarRowSize.small, .medium, .large].map(\.thumbnailSide) == [18, 22, 26])
    }

    @Test func updatesArriveTogether() async {
        let source = FakeSidebar(), root = root(source)
        let following = Task { await root.followSidebar() }
        defer { following.cancel() }
        source.playlists.continuation.yield([SidebarPlaylist(id: "p.1", name: "Una")])
        source.pins.continuation.yield([Self.pin])
        source.account.continuation.yield(SidebarAccount(name: "Ana López"))
        for _ in 0..<400 where root.sidebar.pins.isEmpty || root.sidebar.playlists.isEmpty || root.sidebar.account == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(root.sidebar == SidebarContents(playlists: [SidebarPlaylist(id: "p.1", name: "Una")], pins: [Self.pin], account: SidebarAccount(name: "Ana López")))
        source.pins.continuation.yield([])
        for _ in 0..<400 where !root.sidebar.pins.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(root.sidebar.pins.isEmpty && root.sidebar.playlists.count == 1)
    }

    @Test(arguments: [("Ana López", "AL"), ("ana maría garcía lópez", "AG"), ("Madonna", "M"), ("  ", "")])
    func initials(name: String, expected: String) {
        #expect(SidebarAccount(name: name).initials == expected)
    }
}
