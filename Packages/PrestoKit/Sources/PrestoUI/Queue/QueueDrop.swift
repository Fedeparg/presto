import SwiftUI

extension RootModel {
    /// Pone en la cola lo que se ha soltado en ella. Lo que no va en una cola, como un artista o un vídeo, no hace nada.
    func enqueue(_ tokens: [DragToken], at place: QueuePlace) {
        guard let content = drags.content(of: tokens) else { return }
        // La lista no avisa de que el arrastre ha acabado.
        drags.end()
        if case .tracks(let tracks, let route) = content {
            let songs = tracks.filter { LibraryTarget.track($0, route: route).isQueueable }
            if !songs.isEmpty { source.enqueue(songs, in: route, at: place) }
        } else if let target = content.target, target.isQueueable {
            // Una canción fijada, la tarjeta de una canción, o un álbum o una playlist, también de la barra lateral.
            if case .track(let track, let route) = target {
                source.enqueue([track], in: route, at: place)
            } else if let track = target.track {
                source.enqueue([track], in: navigation.current.route, at: place)
            } else if case .card(let card) = target {
                source.enqueue(card, at: place)
            }
        }
    }
}

extension DynamicViewContent {
    /// Las filas de la cola reciben lo que se arrastra desde las páginas. El sistema marca el sitio con su línea.
    /// - Parameter place: dónde entra lo que se suelta delante de la fila que ocupa ese puesto.
    @MainActor func queueDropDestination(in root: RootModel?, animation: @escaping () -> Animation?, at place: @escaping (Int) -> QueuePlace) -> some DynamicViewContent {
        dropDestination(for: DragToken.self) { tokens, index in
            // El minirreproductor no tiene páginas: lo que llega sale siempre de la ventana principal.
            withAnimation(animation()) { (root ?? UIAutomation.root)?.enqueue(tokens, at: place(index)) }
        }
    }
}
