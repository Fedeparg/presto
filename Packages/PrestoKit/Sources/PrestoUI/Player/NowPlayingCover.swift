import AppKit
import SwiftUI

/// La carátula de la cápsula, que abre «Ahora suena»; con ⌘, en su propia ventana. Con el ratón encima o con el foco del
/// teclado se oscurece y lo dice con un símbolo, como en Música. Aparte, para que pasar el ratón no repinte lo demás.
struct NowPlayingCover: View {
    let player: PlayerBarModel
    let root: RootModel
    /// `nil` si no suena nada, y entonces solo guarda el sitio.
    let song: PlayingSong.Song?

    static let side: CGFloat = 34
    /// El de abrirla en la misma ventana.
    static let symbol = "arrow.down.left.and.arrow.up.right"
    /// El de abrirla en otra, con ⌘.
    static let windowSymbol = "arrow.up.right.square"

    @State private var isHovering = false
    /// ⌘ está pulsada. Solo se mira con el ratón encima.
    @State private var opensWindow = false
    @Environment(\.openWindow) private var openWindow
    @FocusState private var isFocused: Bool

    var body: some View {
        let _ = BodyCount.add("NowPlayingCover")
        Button { Self.opensWindow(NSApp.currentEvent) ? openInWindow() : root.openNowPlaying() } label: {
            SongCover(artwork: song?.artwork, side: Self.side, cornerRadius: 4) { player.queue.upcoming.first?.artwork }
                .overlay { CoverHint(symbol: opensWindow ? Self.windowSymbol : Self.symbol, isShown: song != nil && (isHovering || isFocused)) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onHover { isHovering = $0 }
        .background { if isHovering { CommandKeyReader(isPressed: $opensWindow) } }
        // Lo que se queda tapado no se entera de que el ratón se va.
        .onChange(of: root.nowPlaying.covers) { _, covers in if covers { isHovering = false } }
        .disabled(song == nil)
        .help((opensWindow ? L10n.openInNewWindow : .nowPlaying).text)
        .accessibilityLabel(L10n.nowPlaying.text)
        .accessibilityAction(named: L10n.openInNewWindow.text) { if song != nil { openInWindow() } }
        .opacity(song == nil ? 0 : 1)
    }

    /// Ya abierta, la trae delante.
    private func openInWindow() { openWindow(id: NowPlayingScene.id) }

    static func opensWindow(_ event: NSEvent?) -> Bool { event?.modifierFlags.contains(.command) == true }
}

/// Si ⌘ está pulsada, también sin mover el ratón. Mientras exista: al irse, deja de mirar.
struct CommandKeyReader: NSViewRepresentable {
    @Binding var isPressed: Bool

    func makeNSView(context: Context) -> Reader { Reader { [$isPressed] in $isPressed.wrappedValue = $0 } }
    func updateNSView(_ view: Reader, context: Context) {}
    static func dismantleNSView(_ view: Reader, coordinator: ()) { view.stop() }

    final class Reader: NSView {
        private let report: @MainActor (Bool) -> Void
        private var monitor: Any?
        var isWatching: Bool { monitor != nil }

        init(report: @escaping @MainActor (Bool) -> Void) {
            self.report = report
            super.init(frame: .zero)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated { self?.read(event.modifierFlags) }
                return event
            }
            // El ratón puede llegar con ella ya pulsada. Después de esta vuelta: aquí se está pintando.
            Task { [weak self] in self?.read(NSEvent.modifierFlags) }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        func read(_ keys: NSEvent.ModifierFlags) { if isWatching { report(keys.contains(.command)) } }

        func stop() {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
            // Se quita la vista mientras se pinta.
            Task { [report] in report(false) }
        }
    }
}

/// El velo y el símbolo, con las medidas de Música. El velo es lo bastante oscuro para que el blanco se distinga sobre una
/// carátula blanca.
struct CoverHint: View {
    let symbol: String
    let isShown: Bool

    static let veil = 0.55

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(.black.opacity(Self.veil))
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .scaleEffect(isShown || reduceMotion ? 1 : 0.7)
        }
        .opacity(isShown ? 1 : 0)
        .animation(Motion.appear, value: isShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
