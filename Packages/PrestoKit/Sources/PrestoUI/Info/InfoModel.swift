import AppKit
import Observation

/// El panel de «Obtener información» de una ventana: de qué se enseña y qué se sabe de ello.
@MainActor
@Observable
final class InfoModel {
    /// Lo último que se ha enseñado. Se conserva al cerrar para que el panel no se vacíe mientras se va.
    private(set) var item: ItemInfo?
    private(set) var isPresented = false
    enum Credits: Hashable {
        /// No los puede tener: es un vídeo, un álbum, o no está en el catálogo.
        case none
        case loading
        case answered(CreditsAnswer)
    }

    private(set) var credits: Credits = .none
    @ObservationIgnored private var creditsRequest: CreditsRequest?
    @ObservationIgnored private(set) var creditsLoad: Task<Void, Never>?
    /// Lo que la fuente está terminando de averiguar.
    @ObservationIgnored private(set) var completion: Task<Void, Never>?
    /// Cómo se copia el enlace: con AppKit, porque SwiftUI no escribe en el portapapeles desde un botón. Las pruebas no tocan el portapapeles de nadie.
    @ObservationIgnored var copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Cómo se le dice a VoiceOver.
    @ObservationIgnored var say: (String) -> Void = { Announcer.post($0) }

    /// Abre el panel en el acto con lo que ya se sabe y lo completa cuando la fuente conteste. Si mientras
    /// tanto se ha cerrado o se ha pedido otra cosa, la respuesta ya no vale.
    ///
    /// - Parameter credits: cómo pedir los créditos. `nil` si no puede tenerlos.
    func show(_ known: ItemInfo, credits request: CreditsRequest? = nil, completedBy complete: @escaping @MainActor (ItemInfo) async -> ItemInfo) {
        completion?.cancel()
        creditsLoad?.cancel()
        creditsRequest = request
        credits = .none
        loadCredits()
        item = known
        isPresented = true
        completion = Task { [weak self] in
            let complete = await complete(known)
            guard !Task.isCancelled, let self, isPresented, item == known else { return }
            item = complete
        }
    }

    /// Pide los créditos, o los vuelve a pedir si no se ha podido. Aparte de lo demás: esto sí sale a la red.
    func loadCredits() {
        guard let creditsRequest, credits != .loading else { return }
        credits = .loading
        creditsLoad = Task { [weak self] in
            let answer = await creditsRequest()
            guard !Task.isCancelled else { return }
            self?.credits = .answered(answer)
        }
    }

    func close() {
        creditsLoad?.cancel()
        creditsLoad = nil
        completion?.cancel()
        completion = nil
        isPresented = false
    }

    /// Copia su dirección en Apple Music. Devuelve si había algo que copiar.
    @discardableResult func copyLink() -> Bool {
        guard let link = item?.link else { return false }
        copy(link)
        return true
    }

    /// También el «Copiar enlace» de los menús: se copia y se dice igual.
    func copy(_ link: URL) {
        copy(link.absoluteString)
        say(L10n.infoLinkCopied.text)
    }
}

extension LibraryTarget {
    /// Tiene información que enseñar: una canción, un vídeo, un álbum o una playlist. Coincide con
    /// `ItemInfo.init(_:)`, sin montar nada: se pregunta al abrir cada menú.
    var hasInfo: Bool {
        switch self {
        case .track: return true
        case .card(let card):
            switch card.route {
            case .album, .playlist: return true
            case nil:
                switch card.playable {
                case .track, .video: return true
                default: return false
                }
            default: return false
            }
        }
    }
}

extension RootModel {
    /// Lo que ya se sabe de esto sin esperar a nadie: lo que dice de sí, lo que añade la página que se ve,
    /// su dirección y lo que el menú de la biblioteca sabe de ello. `nil` si no tiene información.
    func knownInfo(of target: LibraryTarget) -> ItemInfo? {
        guard var info = ItemInfo(target) else { return nil }
        let entry = navigation.current
        info = info.adding(page(for: entry).state.content, of: entry.route, to: target)
        info.link = source.links(of: target.linked).address
        if source.canEditLibrary { info = info.adding(source.libraryMenu(for: target)) }
        return info
    }

    /// «Obtener información»: el panel se abre ya, y la fuente lo completa con lo que tenga guardado.
    func showInfo(of target: LibraryTarget) {
        guard let known = knownInfo(of: target) else { return }
        info.show(known, credits: source.credits(of: target)) { [source] in await source.completeInfo($0, of: target) }
    }

    /// El álbum o la playlist de la página que se ve, como su tarjeta.
    var pageTarget: LibraryTarget? {
        let entry = navigation.current
        guard case .detail(let header, let tracks, _) = page(for: entry).state.content else { return nil }
        return header.card(for: entry.route, tracks: tracks).map { .card($0) }
    }

    /// De qué da información ⌘I: de la canción elegida y, si no hay ninguna, del álbum o la playlist que se ve. Con
    /// varias elegidas, de nada: el panel es de una sola cosa.
    var infoTarget: LibraryTarget? { selectedTracks == nil ? pageTarget : selectedTarget }
}
