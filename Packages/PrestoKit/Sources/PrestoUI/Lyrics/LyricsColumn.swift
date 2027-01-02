import Lyrics
import SwiftUI

/// Tamaño de la letra según dónde se enseñe.
struct LyricsStyle: Equatable {
    var fontSize: CGFloat
    var spacing: CGFloat
    var margin: CGFloat
    /// Altura, de 0 a 1, a la que queda la línea que suena.
    var anchor: CGFloat
    /// Parte del desenfoque de las líneas lejanas que le toca, de 0 a 1.
    var blur: CGFloat = 1
    /// Al cambiar de canción, la letra anterior se funde con la nueva, pintando cada fotograma. Si no, desaparece de
    /// golpe, como el título, y la nueva la aclara el servidor (`FadesIn`).
    var crossfades = false
    /// Lo que se separan de más las estrofas, en partes de `spacing`.
    var sectionSpacing = 0.6
    var dots = InterludeDots.Shape()
    /// La columna lateral: los versos se ven como en la de Música, y se apagan hacia abajo (`LyricsFade`).
    var isPanel = false

    /// Medido en Música. Allí las estrofas no se separan más que los versos.
    static let panel = LyricsStyle(fontSize: 24, spacing: 34, margin: 20, anchor: 0.22, blur: LyricsTuning.panelBlur, sectionSpacing: 0, dots: .panel, isPanel: true)
    static let fullScreen = LyricsStyle(fontSize: 32, spacing: 34, margin: 24, anchor: 0.3)

    func scaled(by scale: CGFloat) -> LyricsStyle {
        var style = self
        style.fontSize = (fontSize * scale).rounded()
        style.spacing = (spacing * scale).rounded()
        return style
    }

    /// Cuánto se ven las líneas que no suenan. Con «Aumentar contraste», bastante más; con «Reducir transparencia», algo
    /// más. En claro hace falta más que en oscuro: negro al 32 % sobre blanco se queda en 2,2:1, y a una letra de este
    /// tamaño se le pide 3:1. En el panel, lo que se ve en Música; en claro queda un poco por debajo de eso.
    static func dimmed(_ contrast: ColorSchemeContrast, reduceTransparency: Bool = false, colorScheme: ColorScheme, isPanel: Bool = false) -> Double {
        if contrast == .increased { return 0.65 }
        if reduceTransparency { return 0.5 }
        // En partes del verso que suena, que tampoco llega a negro ni a blanco.
        if isPanel { return 0.435 / LyricsTuning.brightest(colorScheme) }
        return colorScheme == .light ? 0.45 : 0.32
    }
}

/// La letra de lo que suena, en el estado en que esté: la comparten el panel y la pantalla completa.
struct LyricsContent: View {
    let player: PlayerBarModel
    let root: RootModel
    let style: LyricsStyle
    /// Tapada: no sigue a la música.
    var isIdle = false

    @Environment(\.textScale) private var textScale
    // Aquí y no en la lista: allí, cada vuelta de la lista evaluaba otra vez todas las filas (152 al abrirla en
    // vez de 76, medido).
    @AppStorage(LyricsExtras.translationKey) private var showsTranslation = false
    @AppStorage(LyricsExtras.pronunciationKey) private var showsPronunciation = false
    @State private var stage = LyricsStage()
    /// Solo para volver a evaluar la vista cuando se vacía la lista que ya no se ve.
    @State private var emptied = 0

    var body: some View {
        let _ = BodyCount.add("LyricsContent")
        let _ = emptied
        let model = player.lyrics
        // Al cambiar de canción puede pasar un instante con la letra de la anterior.
        let state: LyricsState = model.entryID == player.nowPlaying?.id ? model.state : .loading
        let songs = stage.songs(showing: state, of: model.entryID, clock: player.nowPlaying?.clock, farthest: style.blur > 0 ? LyricsTuning.farthest : 0)
        // Aquí y no en el bucle: leído allí, si las canciones son las mismas y solo cambia cuál se ve, las filas no se
        // vuelven a evaluar, y la letra anterior se quedaba a la vista hasta vaciarse.
        let shown = stage.shown
        ZStack {
            // Dos listas que están siempre, y se turnan: la canción nueva entra en la que no se ve mientras la otra se
            // funde. Con una vista nueva para cada canción, cada cambio ponía y quitaba una lista que llega hasta debajo de
            // la barra de título, y la ventana esperaba al servidor de ventanas: ver `steadyDragRegion`.
            ForEach(songs.indices, id: \.self) { index in
                let isShown = index == shown
                LyricsScroller(player: player, root: root, song: songs[index], isShown: isShown, isIdle: isIdle, style: style.scaled(by: textScale), showsTranslation: showsTranslation, showsPronunciation: showsPronunciation)
                    .animation(style.crossfades ? Motion.replace : nil) { $0.opacity(isShown ? 1 : 0) }
                    .allowsHitTesting(isShown)
                    .accessibilityHidden(!isShown)
            }
            switch state {
            case .loading: LyricsLoading()
            case .unavailable: LyricsMessage(text: L10n.lyricsUnavailable.text)
            case .failed:
                LyricsMessage(text: L10n.lyricsFailed.text) {
                    Button { player.actions.showLyrics?() } label: { Text(verbatim: L10n.retry.text).prestoFont(.body) }
                }
            case .ready: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .steadyDragRegion()
        .environment(\.isLyricsPanel, style.isPanel)
        .onChange(of: model.entryID, initial: true) { root.lyricsAppeared(state) }
        .onChange(of: state.isReady) { root.lyricsAppeared(state) }
        .task(id: shown.map { songs[$0] }) {
            // Vaciarla quita decenas de capas de golpe. Bastante después del fundido: quien pasa varias canciones seguidas
            // no lo paga en cada una, porque la espera vuelve a empezar.
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, stage.emptyHidden() { emptied += 1 }
        }
    }
}

/// La letra de una canción, con su seguidor: viven lo que esté a la vista.
@MainActor
final class LyricsSong: Equatable {
    let entryID: String?
    let follower: LyricsFollower

    init(entryID: String?, lyrics: Lyrics, clock: PlaybackClock?, farthest: Int) {
        self.entryID = entryID
        follower = LyricsFollower(lyrics: lyrics, clock: clock, farthest: farthest)
    }

    nonisolated static func == (a: LyricsSong, b: LyricsSong) -> Bool { a === b }
}

/// Qué canción hay en cada una de las dos listas de la letra, y cuál se ve.
///
/// Se pone al día mientras se evalúa la vista, para que la letra salga ya en el primer fotograma. Por eso no se observa: nadie
/// la cambia desde fuera.
@MainActor
final class LyricsStage {
    private(set) var songs: [LyricsSong?] = [nil, nil]
    /// La lista que se ve. `nil`, ninguna: cargando, o sin letra.
    private(set) var shown: Int?
    private var last = 1

    func songs(showing state: LyricsState, of entryID: String?, clock: PlaybackClock?, farthest: Int = LyricsTuning.farthest) -> [LyricsSong?] {
        guard case .ready(let lyrics) = state else {
            shown = nil
            return songs
        }
        if let shown, songs[shown]?.entryID == entryID { return songs }
        // En la otra: la de ahora se está fundiendo.
        last = 1 - last
        shown = last
        songs[last] = LyricsSong(entryID: entryID, lyrics: lyrics, clock: clock, farthest: farthest)
        return songs
    }

    /// Suelta la letra que ya no se ve. `false` si no había ninguna.
    func emptyHidden() -> Bool {
        var hadAny = false
        for index in songs.indices where index != shown && songs[index] != nil {
            songs[index] = nil
            hadAny = true
        }
        return hadAny
    }
}

extension LyricsState {
    var isReady: Bool {
        if case .ready = self { true } else { false }
    }

    var isLoading: Bool {
        if case .loading = self { true } else { false }
    }
}

/// Solo enseña el indicador si la espera se nota.
private struct LyricsLoading: View {
    @State private var isSlow = false

    var body: some View {
        ZStack {
            Color.clear
            if isSlow { ProgressView().controlSize(.small) }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { isSlow = true }
        }
        .accessibilityElement()
        .accessibilityLabel(L10n.loading.text)
    }
}

private struct LyricsMessage<Actions: View>: View {
    let text: String
    @ViewBuilder var actions: Actions

    init(text: String, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.text = text
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 10) {
            Text(verbatim: text).prestoFont(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            actions
        }
        .padding(20)
    }
}

/// Una lista de la letra: las líneas de una canción y su scroll. Sin canción sigue estando, vacía.
private struct LyricsScroller: View {
    let player: PlayerBarModel
    let root: RootModel
    let song: LyricsSong?
    /// Si no, está vacía o se está fundiendo: la canción ya no la mueve.
    let isShown: Bool
    let isIdle: Bool
    let style: LyricsStyle
    let showsTranslation: Bool
    let showsPronunciation: Bool
    @PlayerClearance private var playerClearance
    /// Cuántas filas más se han montado ya, y de qué canción.
    @State private var grown: (song: ObjectIdentifier, rows: Int)?

    nonisolated fileprivate static let top: CGFloat = 24
    /// Las que se montan de primeras, contando desde la que suena: llenan el panel y la pantalla completa. Montar las 70 u 80
    /// de una canción de una vez paraba la app 160 ms justo al empezar a sonar (medido).
    private static let firstRows = 20
    private static let moreRows = 20

    private var follower: LyricsFollower? { song?.follower }

    /// Las filas montadas. Las que faltan van por debajo, así que al llegar no mueven nada.
    private var rowCount: Int {
        guard let song else { return 0 }
        let total = song.follower.lyrics.lines.count, more = grown?.song == ObjectIdentifier(song) ? grown?.rows ?? 0 : 0
        guard Self.firstRows + more < total else { return total }
        // Mirarlo solo mientras faltan: después, cada cambio de línea volvería a evaluar la lista.
        return min(total, (song.follower.scrollRequest?.line ?? 0) + Self.firstRows + more)
    }

    private func mountRest() async {
        guard let song else { return }
        // Pasado el cambio de canción.
        try? await Task.sleep(for: .milliseconds(500))
        var rows = 0
        while !Task.isCancelled, Self.firstRows + rows < song.follower.lyrics.lines.count {
            rows += Self.moreRows
            grown = (ObjectIdentifier(song), rows)
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    var body: some View {
        let _ = song == nil ? () : BodyCount.add("LyricsScroller")
        let canSeek = follower?.lyrics.timing != .unsynced && player.actions.seek != nil
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView {
                    // No es perezosa: al crear una fila en mitad de un desplazamiento corregía su altura
                    // y la letra saltaba (medido), y para moverla hay que saber dónde está cada línea.
                    // Son unas decenas de textos.
                    if let song, let follower {
                        LyricsStack(spacing: style.spacing, follower: follower) {
                            ForEach(follower.lyrics.lines.prefix(rowCount)) { line in
                                LyricRow(line: line, follower: follower, style: style, showsTranslation: showsTranslation, showsPronunciation: showsPronunciation, canSeek: canSeek) {
                                    seek(to: line.index)
                                }
                                .equatable()
                            }
                            if !follower.lyrics.songwriters.isEmpty, rowCount == follower.lyrics.lines.count {
                                Text(verbatim: L10n.writtenBy.text(follower.lyrics.songwriters.formatted(.list(type: .and).locale(L10n.locale))))
                                    .prestoFont(.callout)
                                    .foregroundStyle(.secondary)
                                    .modifier(RowMotion(glide: follower.glides[follower.lyrics.lines.count]))
                            }
                        }
                        .background { if !style.crossfades { FadesIn() } }
                        .padding(.horizontal, style.margin)
                        // Abajo sobra sitio para que la última línea pueda subir hasta donde se lee.
                        // Va como relleno y no como margen de contenido: en un margen, AppKit no
                        // entrega los clics, y ocuparía casi todo el panel.
                        .padding(.top, Self.top)
                        .padding(.bottom, follower.lyrics.timing != .unsynced ? proxy.size.height * (1 - style.anchor) : max(playerClearance, Self.top))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Otra canción, otras filas, y de golpe: lo que se funde es la lista entera.
                        .id(ObjectIdentifier(song))
                        .transition(.identity)
                    }
                }
                .scrollIndicators(.never)
                .onScrollPhaseChange { _, phase in
                    // Vale igual para el trackpad que para la rueda. Lo que mueve la canción es
                    // `.animating`, y la inercia, `.decelerating`.
                    switch phase {
                    case .interacting: follower?.userScrollBegan()
                    case .idle: follower?.scrollEnded()
                    default: break
                    }
                }
                .modifier(FollowsLyrics(song: song, scroller: scroller, anchor: style.anchor, scrollsWithKeys: isShown && !canSeek, height: proxy.size.height))
            }
        }
        // Sin tiempos se lee de arriba abajo, y el final no sube: apagado no se leería nunca.
        .modifier(LyricsFade(isOn: style.isPanel && follower?.lyrics.timing != .unsynced))
        .modifier(FollowsPlayback(player: player, root: root, song: isShown && !isIdle ? song : nil))
        .task(id: song) { await mountRest() }
    }

    private func seek(to line: Int) {
        guard let follower, let start = follower.start(ofLine: line), let duration = player.nowPlaying?.clock.duration else { return }
        follower.jump(to: line)
        // Un milisegundo dentro de la línea: el redondeo no puede dejarla en la anterior.
        player.seek(to: (start + 0.001) / duration)
    }
}

/// Le cuenta al seguidor de la canción que se ve por dónde va el reproductor. Va aparte porque el reloj cambia con cada aviso
/// del reproductor: leído en la lista, cada uno volvía a evaluar todas las filas.
private struct FollowsPlayback: ViewModifier {
    let player: PlayerBarModel
    let root: RootModel
    /// `nil` en la lista que no se ve.
    let song: LyricsSong?

    func body(content: Content) -> some View {
        content
            .onChange(of: song == nil ? nil : player.nowPlaying?.clock, initial: true) { update() }
            .onChange(of: root.isWindowVisible) { update() }
            .onChange(of: song) { old, _ in
                // La que se va se queda como está mientras se funde.
                old?.follower.stop()
                update()
            }
            .onDisappear { song?.follower.stop() }
    }

    private func update() {
        guard let song, let clock = player.nowPlaying?.clock else { return }
        song.follower.update(clock: clock, isVisible: root.isWindowVisible)
    }
}

/// Aclara desde cero el desplazamiento en el que aparece. Lo lleva el servidor de ventanas: a la app le cuesta un pintado, y
/// no uno por fotograma.
private struct FadesIn: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Fading() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Fading: NSView {
        override func viewDidMoveToWindow() {
            guard window != nil, !UIAutomation.disablesAnimations, let layer = enclosingScrollView?.layer else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.25
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            // El servidor puede pintar un fotograma antes de que empiece: sin esto, la letra se veía entera y luego desde cero.
            fade.fillMode = .backwards
            layer.add(fade, forKey: "presto.letra")
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// La letra se apaga poco a poco desde la mitad hasta el borde de abajo, como en Música: depende de la altura y no del verso,
/// así que dentro de uno mismo la segunda línea se ve menos que la primera. De arriba se ocupa el sistema.
///
/// Es una máscara fija: no se vuelve a pintar ni con cada verso ni con cada fotograma.
private struct LyricsFade: ViewModifier {
    let isOn: Bool

    @LyricsEffectsReader private var effects
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    /// El verso al que se llega con el teclado puede estar abajo del todo, y se tiene que leer.
    @FocusState private var hasFocus: Bool

    func body(content: Content) -> some View {
        let brightest = isOn && effects.isFaded && !usesVoiceOver && !hasFocus ? LyricsTuning.brightest(colorScheme) : nil
        content
            .focused($hasFocus)
            .mask {
                LinearGradient(stops: LyricsTuning.fade(from: brightest), startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            }
    }
}

/// Una columna que apunta dónde queda cada fila. Con `onGeometryChange` en las filas, todas volvían a
/// medirse en cada fotograma del recorrido.
private struct LyricsStack: Layout {
    let spacing: CGFloat
    let follower: LyricsFollower

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        let row = ProposedViewSize(width: proposal.width, height: nil)
        cache = subviews.map { $0.sizeThatFits(row) }
        return CGSize(width: proposal.width ?? cache.map(\.width).max() ?? 0, height: cache.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, cache.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        var y: CGFloat = 0
        var frames: [CGRect] = []
        for (subview, size) in zip(subviews, cache) {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), proposal: ProposedViewSize(width: bounds.width, height: size.height))
            frames.append(CGRect(x: 0, y: LyricsScroller.top + y, width: bounds.width, height: size.height))
            y += size.height + spacing
        }
        // SwiftUI no promete colocar en el hilo principal.
        if Thread.isMainThread {
            MainActor.assumeIsolated { placed(frames) }
        } else {
            DispatchQueue.main.async { [frames] in placed(frames) }
        }
    }

    @MainActor private func placed(_ frames: [CGRect]) {
        follower.place(frames)
        // En mitad de la colocación no se puede cambiar el estado: se corrige al acabar.
        if follower.isMisplaced { DispatchQueue.main.async { follower.realign() } }
    }

    func makeCache(subviews: Subviews) -> [CGSize] { [] }
}

/// Lleva la lista adonde pide el seguidor. Va aparte para que cada cambio de línea no vuelva a
/// montar la lista entera.
private struct FollowsLyrics: ViewModifier {
    let song: LyricsSong?
    let scroller: ScrollViewProxy
    let anchor: CGFloat
    /// Sin líneas que pulsar, el tabulador se para en la lista entera y se recorre con las flechas.
    let scrollsWithKeys: Bool
    /// El alto a la vista.
    let height: CGFloat

    private var follower: LyricsFollower? { song?.follower }

    /// Dos canciones pueden pedir lo mismo: cuenta también cuál lo pide.
    private struct Request: Equatable {
        let song: LyricsSong?
        let scroll: LyricsFollower.ScrollRequest?
    }

    @LyricsEffectsReader private var effects
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            // Sin interacciones, y no con `focusable(false)`: eso le quita el foco también a los versos de dentro.
            .focusable(interactions: scrollsWithKeys ? .activate : [])
            .onKeyPress(keys: LyricsKeys.all, phases: [.down, .repeat]) { press in
                guard scrollsWithKeys, let follower, let target = LyricsKeys.target(press.key, from: follower.contentOffset, height: follower.viewport.height) else { return .ignored }
                follower.userScrollBegan()
                follower.scrollEnded()
                withAnimation(effects.scroll) {
                    if target.isFinite { position.scrollTo(y: target) } else { position.scrollTo(edge: .bottom) }
                }
                return .handled
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { follower?.contentOffset = $1 }
            // Para ir con VoiceOver a la línea que suena. No se anuncia en cada cambio: taparía la música.
            .accessibilityRotor(L10n.currentLine.text) {
                ForEach(follower?.highlighted ?? [], id: \.self) { index in
                    AccessibilityRotorEntry(Text(verbatim: follower?.lyrics.lines[index].main.text ?? ""), id: index)
                }
            }
            .onChange(of: height) { follower?.viewport = (height, anchor) }
            .onChange(of: song, initial: true) { old, new in
                // Una canción nueva empieza en su sitio, y no en el de la que hubiera antes en esta lista.
                guard let new = new?.follower else { return }
                new.contentOffset = old?.follower.contentOffset ?? 0
                new.viewport = (height, anchor)
                if new.scrollRequest == nil { position.scrollTo(edge: .top) }
                new.appeared()
            }
            .onChange(of: Request(song: song, scroll: follower?.scrollRequest)) { _, new in
                guard let follower, let request = new.scroll else { return }
                guard request.isAnimated, effects.scroll != nil, let target = follower.offset(of: request.line) else {
                    return scroller.scrollTo(request.line, anchor: UnitPoint(x: 0, y: anchor))
                }
                // La lista va de golpe y las filas hacen el recorrido: ver `LyricsGlide`.
                follower.glide(to: target, line: request.line, isCascading: request.isCascading)
                position.scrollTo(y: target)
            }
    }
}

/// Las teclas con las que se recorre una letra sin tiempos, como en cualquier texto del sistema. El espacio no:
/// en toda la app reproduce y pausa, y el menú se lo queda antes de que llegue aquí.
enum LyricsKeys {
    static let all: Set<KeyEquivalent> = [.upArrow, .downArrow, .pageUp, .pageDown, .home, .end]
    private static let step: CGFloat = 60

    /// Adónde va la lista; infinito, al final. `nil` si la tecla no la mueve.
    static func target(_ key: KeyEquivalent, from offset: CGFloat, height: CGFloat) -> CGFloat? {
        // Al pasar página se repite un poco, para no perder el hilo.
        let page = max(step, height - step)
        return switch key {
        case .upArrow: max(0, offset - step)
        case .downArrow: offset + step
        case .pageUp: max(0, offset - page)
        case .pageDown: offset + page
        case .home: 0
        case .end: .infinity
        default: nil
        }
    }
}

/// Una línea, con la pausa instrumental que la preceda y la separación de estrofa.
///
/// Se compara sin `action`, que es un cierre nuevo cada vez: con él, cualquier vuelta de la lista evaluaba todas las filas,
/// también las de la canción que se va. Siempre hace lo mismo con la misma línea de la misma canción.
private struct LyricRow: View, Equatable {
    nonisolated static func == (a: LyricRow, b: LyricRow) -> Bool {
        a.follower === b.follower && a.line.index == b.line.index && a.style == b.style
            && a.showsTranslation == b.showsTranslation && a.showsPronunciation == b.showsPronunciation && a.canSeek == b.canSeek
    }

    let line: Lyrics.Line
    let follower: LyricsFollower
    let style: LyricsStyle
    let showsTranslation: Bool
    let showsPronunciation: Bool
    let canSeek: Bool
    let action: () -> Void

    @LyricsEffectsReader private var effects

    var body: some View {
        let _ = BodyCount.add("LyricRow")
        let isSynced = follower.lyrics.timing != .unsynced
        let look = follower.states[line.index].look
        let isActive = !isSynced || look.isHighlighted
        let isTrailing = line.isTrailing
        let alignment: HorizontalAlignment = isTrailing ? .trailing : .leading
        VStack(alignment: alignment, spacing: style.spacing) {
            if let gap = follower.interludes[line.index] {
                InterludeDots(line: line.index, gap: gap, follower: follower, shape: style.dots, fontSize: style.fontSize)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Group {
                let texts = VStack(alignment: alignment, spacing: 4) {
                    if !line.main.text.isEmpty { voice(line.main, isActive: isActive, isBackground: false) }
                    if let background = line.background { voice(background, isActive: isActive, isBackground: true) }
                }
                .multilineTextAlignment(isTrailing ? .trailing : .leading)
                .frame(maxWidth: .infinity, alignment: isTrailing ? .trailing : .leading)
                .contentShape(Rectangle())
                if canSeek {
                    // Un botón: responde al clic, al teclado y a VoiceOver.
                    Button(action: action) { texts }.buttonStyle(.plain).accessibilityHint(L10n.goToLine.text)
                } else {
                    // Sin tiempos no lleva a ninguna parte: un botón sería una parada del tabulador por línea.
                    texts.accessibilityElement(children: .ignore).accessibilityAddTraits(.isStaticText)
                }
            }
            // La línea entera y siempre igual, se esté rellenando o no.
            .accessibilityLabel(extras.spokenText(line))
            .accessibilityAddTraits(isSynced && isActive ? .isSelected : [])
        }
        // Las estrofas se separan algo más que las líneas. Lo que se funde al cambiar de línea es
        // solo la opacidad: la lista no se vuelve a montar.
        .padding(.top, startsSection ? style.spacing * style.sectionSpacing : 0)
        .modifier(RowMotion(glide: follower.glides[line.index], look: look, blur: effects.blur(distance: look.distance, style: style)))
    }

    private var extras: LyricsExtras { follower.extras.shown(translation: showsTranslation, pronunciation: showsPronunciation) }

    private var startsSection: Bool {
        line.index > 0 && follower.lyrics.lines[line.index - 1].section != line.section
    }

    /// Una voz y, debajo, cómo se pronuncia y qué quiere decir.
    @ViewBuilder private func voice(_ part: Lyrics.Part, isActive: Bool, isBackground: Bool) -> some View {
        let size = isBackground ? style.fontSize * 0.68 : style.fontSize
        let extraSize = max(11, (size * LyricsTuning.extraSize).rounded())
        text(part, isActive: isActive, isBackground: isBackground, size: size)
        if let pronunciation = extras.part(extras.pronunciation, line: line, isBackground: isBackground) {
            // Trae sus propios tiempos y se rellena a la vez. Palabra a palabra no: se cuentan las del original.
            text(pronunciation, isActive: isActive, isBackground: isBackground, size: extraSize, weight: .semibold, isSweptOnly: true)
        }
        if let translation = extras.part(extras.translation, line: line, isBackground: isBackground) {
            text(translation, isActive: isActive, isBackground: isBackground, size: extraSize, weight: .semibold)
        }
    }

    private func text(_ part: Lyrics.Part, isActive: Bool, isBackground: Bool, size: CGFloat, weight: Font.Weight = .bold, isSweptOnly: Bool = false) -> some View {
        // Sin sílabas (letra por líneas, o una línea suelta que no las trae) se enciende entera.
        let isSung = isActive && !part.syllables.isEmpty && (!isSweptOnly || effects.isAnimated)
        return Text(verbatim: part.text)
            // De golpe: el fundido entre encendida y apagada es el de la fila entera (`RowMotion`).
            .opacity(isSung ? 0 : isActive ? 1 : effects.dimmed)
            // Encima y no en su lugar: el tamaño de la línea sigue siendo el de este texto, que no
            // cambia. Si dependiera del que se anima, la lista entera se recolocaría en cada
            // fotograma (un tercio más de procesador, medido).
            .overlay(alignment: line.isTrailing ? .topTrailing : .topLeading) {
                if isSung {
                    SungText(part: part, follower: follower, line: line.index, isBackground: isBackground, size: size)
                        .transition(.identity)
                }
            }
            .font(.system(size: size, weight: weight))
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension Lyrics.Line {
    /// Va pegada a la derecha: la segunda voz, o la primera si se lee de derecha a izquierda. En esas letras las
    /// dos voces cambian de lado.
    var isTrailing: Bool { (voice == .second) != (main.text.isEmpty ? background?.text ?? "" : main.text).isRightToLeft }

    /// Lo que lee VoiceOver: la voz principal y, detrás, la de fondo.
    var spokenText: String { [main.text, background?.text ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") }
}

extension String {
    /// Por su primera letra con dirección propia, como el sistema al colocar un párrafo. Cuentan el hebreo, el
    /// árabe y los demás alfabetos de esos bloques; los números y los signos no deciden.
    var isRightToLeft: Bool {
        for scalar in unicodeScalars where scalar.properties.isAlphabetic {
            return switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
            default: false
            }
        }
        return false
    }
}
