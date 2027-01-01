import SwiftUI

/// La carátula de la cápsula, que abre «Ahora suena». Con el ratón encima o con el foco del teclado se oscurece y lo dice con
/// un símbolo, como en Música. Aparte, para que pasar el ratón no repinte lo demás.
struct NowPlayingCover: View {
    let player: PlayerBarModel
    let root: RootModel
    /// `nil` si no suena nada, y entonces solo guarda el sitio.
    let song: PlayingSong.Song?

    static let side: CGFloat = 34
    /// El de abrirla en la misma ventana.
    static let symbol = "arrow.down.left.and.arrow.up.right"

    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let _ = BodyCount.add("NowPlayingCover")
        Button(action: root.openNowPlaying) {
            SongCover(artwork: song?.artwork, side: Self.side, cornerRadius: 4) { player.queue.upcoming.first?.artwork }
                .overlay { CoverHint(symbol: Self.symbol, isShown: song != nil && (isHovering || isFocused)) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onHover { isHovering = $0 }
        // Lo que se queda tapado no se entera de que el ratón se va.
        .onChange(of: root.nowPlaying.covers) { _, covers in if covers { isHovering = false } }
        .disabled(song == nil)
        .help(L10n.nowPlaying.text)
        .accessibilityLabel(L10n.nowPlaying.text)
        .opacity(song == nil ? 0 : 1)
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
