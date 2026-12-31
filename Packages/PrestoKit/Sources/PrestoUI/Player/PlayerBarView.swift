import SwiftUI

/// Coloca la cápsula flotante sobre la página. Está siempre, suene algo o no, como en Música.
struct PlayerBarOverlay: View {
    let player: PlayerBarModel
    let root: RootModel
    var margin: CGFloat = 24

    static let maximumWidth: CGFloat = 700
    static let bottomMargin: CGFloat = 20

    /// En una página estrecha, lo que se quita de los lados es para el título de la canción.
    static func margin(pageWidth: CGFloat) -> CGFloat { pageWidth < 560 ? 12 : 24 }

    var body: some View {
        PlayerBarView(player: player, root: root)
            .frame(maxWidth: Self.maximumWidth)
            .padding(.horizontal, margin)
            .padding(.bottom, Self.bottomMargin)
    }
}

/// Cápsula del reproductor: transporte a la izquierda, canción en el centro, paneles a la derecha.
///
/// Cada parte recibe solo los valores que pinta: al pausar o saltar, las demás no se tocan.
///
/// Sin nada cargado son las mismas vistas con los valores vacíos, no otra disposición: así la
/// primera canción solo rellena los huecos y no mueve nada.
struct PlayerBarView: View {
    let player: PlayerBarModel
    let root: RootModel

    /// Con el tamaño de texto normal; crece con él.
    nonisolated static let height: CGFloat = 52

    /// Crecen los títulos, que son dos líneas; los iconos se quedan como están, que si no la cápsula no
    /// cabría en una ventana pequeña.
    nonisolated static func height(textScale: CGFloat) -> CGFloat { (height + 32 * (textScale - 1)).rounded() }

    @Environment(\.textScale) private var textScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = BodyCount.add("PlayerBarView")
        let now = player.nowPlaying
        HStack(spacing: 12) {
            TransportControls(player: player, isPlaying: now?.isPlaying == true, isLive: now?.isLive == true, isShuffled: now?.isShuffled == true, repeatMode: now?.repeatMode ?? .off)
            PlayingSong(player: player, root: root, song: now.map(PlayingSong.Song.init))
            PanelControls(player: player, root: root, canOpenLyrics: player.canOpenLyrics, canOpenQueue: now != nil || player.summary.hasQueue)
        }
        // Abrir el volumen aparta los botones de al lado.
        .animation(PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion), value: root.isVolumeExpanded)
        .padding(.horizontal, 12)
        .frame(height: Self.height(textScale: textScale))
        .modifier(CapsuleSurface())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.controlsMenu.text)
    }
}

/// Fondo de la cápsula: cristal del sistema. Con «Reducir transparencia», opaco: el sistema solo
/// promete adaptar los componentes estándar, y esta superficie es de la app.
struct CapsuleSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(.background.secondary, in: .capsule)
                .overlay { Capsule().strokeBorder(.separator, lineWidth: 1) }
        } else {
            content.floatingGlass(.capsule)
        }
    }
}

/// Botón de la cápsula. Sin acción sale desactivado.
struct PlayerButton: View {
    let label: L10n
    let symbol: String
    let size: CGFloat
    var isOn = false
    var isDimmed = false
    /// El icono bota al pulsarlo. Para los que no cambian de aspecto, como «siguiente».
    var bounces = false
    /// Se queda encendido o apagado, y `value` dice cómo está.
    var isToggle = false
    var value = ""
    var hint = ""
    let action: PlayerBarActions.Action?

    static let width: CGFloat = 30

    @State private var presses = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isOnTintedGlass) private var isOnTintedGlass

    var body: some View {
        let isStill = reduceMotion || UIAutomation.disablesAnimations
        Button {
            if bounces, !isStill { presses += 1 }
            action?()
        } label: {
            Image(systemName: symbol)
                // Sin `symbolEffectsRemoved`: con él, el icono se queda a veces en el anterior.
                .contentTransition(isStill ? .opacity : .symbolEffect(.replace))
                .symbolEffect(.bounce, value: presses)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isOn && !isOnTintedGlass ? AnyShapeStyle(Color.accentColor) : !isOn && isDimmed && contrast == .standard ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .frame(width: Self.width, height: 34)
                .background {
                    // El color no puede ser la única señal de que está encendido.
                    if isOn, differentiateWithoutColor || isOnTintedGlass { RoundedRectangle(cornerRadius: 8).fill(.quaternary) }
                }
                .contentShape(Rectangle())
                .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .animation(PlayerMotion.control, value: symbol)
        .animation(PlayerMotion.control, value: isOn)
        .animation(PlayerMotion.control, value: action == nil)
        .help(label.text)
        .accessibilityLabel(label.text)
        .accessibilityValue(value)
        .accessibilityHint(hint)
        .accessibilityAddTraits(isToggle ? .isToggle : [])
    }
}

struct TransportControls: View {
    let player: PlayerBarModel
    let isPlaying: Bool
    let isLive: Bool
    let isShuffled: Bool
    let repeatMode: NowPlaying.RepeatDisplay
    var spacing: CGFloat = 4

    /// Lo que ocupan los cinco botones, sin los huecos.
    static let buttonsWidth = 5 * PlayerButton.width

    var body: some View {
        let _ = BodyCount.add("TransportControls")
        HStack(spacing: spacing) {
            PlayerButton(label: .shuffle, symbol: "shuffle", size: 12, isOn: isShuffled, isDimmed: true, isToggle: true, value: PlayerSpeech.toggle(isShuffled), action: player.canToggleShuffle ? player.toggleShuffle : nil)
            PlayerButton(label: .previous, symbol: "backward.fill", size: 16, bounces: true, action: player.canGoPrevious ? player.previous : nil)
            PlayerButton(label: isPlaying ? .pause : .play, symbol: isPlaying ? "pause.fill" : "play.fill", size: 20, action: player.canTogglePlayPause ? player.togglePlayPause : nil)
            PlayerButton(label: .next, symbol: "forward.fill", size: 16, bounces: true, action: player.canGoNext ? player.next : nil)
            PlayerButton(label: .repeatMode, symbol: repeatMode == .one ? "repeat.1" : "repeat", size: 12, isOn: repeatMode != .off, isDimmed: true, isToggle: true, value: PlayerSpeech.repeatMode(repeatMode), action: player.canCycleRepeat ? player.cycleRepeat : nil)
        }
    }
}

private struct PanelControls: View {
    let player: PlayerBarModel
    let root: RootModel
    let canOpenLyrics: Bool
    let canOpenQueue: Bool

    var body: some View {
        let _ = BodyCount.add("PanelControls")
        // Lo que ya está abierto siempre se puede cerrar, aunque la música se haya acabado.
        HStack(spacing: 6) {
            PlayerButton(label: .lyrics, symbol: "quote.bubble", size: 15, isOn: root.isLyricsVisible, isToggle: true, value: PlayerSpeech.toggle(root.isLyricsVisible), action: canOpenLyrics || root.isLyricsVisible ? root.toggleLyrics : nil)
            PlayerButton(label: .queue, symbol: "list.bullet", size: 15, isOn: root.isQueueVisible, isToggle: true, value: PlayerSpeech.toggle(root.isQueueVisible), action: canOpenQueue || root.isQueueVisible ? root.toggleQueue : nil)
            // Hoy nadie la da: ver «AirPlay» en `docs/fases/fase-8-reproductor.md`.
            if let showOutput = player.actions.showOutput {
                PlayerButton(label: .output, symbol: "airplay.audio", size: 15, action: showOutput)
            }
            VolumeControl(player: player, root: root)
        }
    }
}

/// Carátula, títulos y línea de progreso. Con el ratón sobre la línea, o al arrastrarla,
/// los tiempos ocupan el sitio del artista.
private struct PlayingSong: View {
    let player: PlayerBarModel
    let root: RootModel
    /// `nil` si no hay nada cargado: hueco de la carátula y nada más.
    let song: Song?

    /// Lo que se pinta de la canción.
    struct Song: Equatable {
        let id: String
        let title: String
        let subtitle: String
        /// Lo que dice VoiceOver: qué es y cómo está.
        let spoken: String
        let status: String
        let artwork: ArtworkSpec?
        let isLoading: Bool
        let isLive: Bool
        /// Hay algo que enseñar en su «…».
        let hasMenu: Bool
        let clock: PlaybackClock

        init(_ now: NowPlaying) {
            id = now.id
            title = now.title
            subtitle = [now.artist, now.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ")
            spoken = PlayerSpeech.song(title: now.title, artist: now.artist, album: now.album)
            status = PlayerSpeech.status(isPlaying: now.isPlaying, isLoading: now.isLoading, isLive: now.isLive)
            artwork = now.artwork
            isLoading = now.isLoading && now.isPlaying
            isLive = now.isLive
            hasMenu = SongMenuItems.row(now, isExplicit: false) != nil
            clock = now.clock
        }
    }

    @State private var scrub = PlaybackScrub()
    @State private var isHoveringLine = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = BodyCount.add("PlayingSong")
        HStack(spacing: 8) {
            // Lo que cambia se pone encima de lo que había y se funden, sin mover nada. Sin canción, la carátula y
            // el «…» conservan su sitio sin verse: así la primera no mueve nada al llegar.
            // Como en Música: la carátula lleva al minirreproductor.
            Button { openWindow(id: MiniPlayerScene.id) } label: {
                ZStack {
                    ArtworkView(song?.artwork, side: 34, cornerRadius: 4)
                        .id(song?.artwork)
                        .transition(.opacity)
                }
                .overlay { if song?.isLoading == true { LoadingVeil() } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(song == nil)
            .help(L10n.miniPlayer.text)
            .accessibilityLabel(L10n.miniPlayer.text)
            .opacity(song == nil ? 0 : 1)
            ZStack(alignment: .leading) {
                // Sin canción también ocupa su sitio, para que VoiceOver diga que no suena nada.
                Color.clear
                if let song {
                    titles(of: song)
                        .id(song.id)
                        .transition(PlayerMotion.songTransition(reduceMotion: reduceMotion))
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(song?.spoken ?? PlayerSpeech.song(title: nil))
            .accessibilityValue(song?.status ?? "")
            if song?.isLive == true { LiveBadge() }
            SongMenuButton(player: player, root: root, song: song?.hasMenu == true ? song?.id : nil)
                .opacity(song == nil ? 0 : 1)
        }
        .padding(.bottom, 2)
        .frame(maxHeight: .infinity)
        .overlay {
            if song == nil {
                // VoiceOver ya lo dice en el sitio del título.
                Text(verbatim: L10n.notPlaying.text).prestoFont(.callout).foregroundStyle(Self.quiet(contrast)).lineLimit(1).accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .animation(PlayerMotion.song, value: song?.id)
        .animation(PlayerMotion.song, value: song?.isLoading)
        .overlay(alignment: .bottom) {
            if let song, !song.isLive {
                PlaybackSlider(player: player, song: song.id, clock: song.clock, scrub: $scrub, isHovering: isHoveringLine, isVisible: root.isWindowVisible && !root.isLyricsFullScreen)
                    .onHover { isHoveringLine = $0 }
                    .onDisappear {
                        // La canción se ha acabado con el ratón encima o a medio arrastrar.
                        isHoveringLine = false
                        scrub = PlaybackScrub()
                    }
            }
        }
    }

    /// Algo más apagado que el título, como en Música. Con `.secondary` quedaría por debajo del contraste mínimo
    /// sobre el cristal claro.
    static func quiet(_ contrast: ColorSchemeContrast) -> Color { .primary.opacity(contrast == .increased ? 1 : 0.8) }

    private func titles(of song: Song) -> some View {
        let dragged = scrub.dragged(in: song.id)
        let showsTimes = song.clock.duration != nil && (dragged != nil || isHoveringLine)
        return VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: song.title).prestoFont(.callout.weight(.semibold))
            ZStack(alignment: .leading) {
                if showsTimes {
                    PlaybackTimes(clock: song.clock, dragged: dragged, isVisible: root.isWindowVisible, rollsDigits: true)
                } else {
                    Text(verbatim: song.subtitle).prestoFont(.callout).foregroundStyle(Self.quiet(contrast))
                }
            }
            .animation(PlayerMotion.control, value: showsTimes)
        }
    }
}

/// Se ha pedido reproducir y aún no suena. El velo oscuro sale en el mismo fotograma; el
/// indicador que gira, solo si la espera se nota, para que no parpadee en cada canción.
private struct LoadingVeil: View {
    @State private var isSlow = false

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.black.opacity(0.45))
            .overlay {
                if isSlow { ProgressView().controlSize(.small).environment(\.colorScheme, .dark) }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled { isSlow = true }
            }
            // El indicador es una vista de AppKit: sin esto se queda los clics de la carátula.
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct LiveBadge: View {
    var body: some View {
        Text(verbatim: L10n.live.text)
            .textCase(.uppercase)
            .prestoFont(.caption2.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay { Capsule().strokeBorder(.secondary, lineWidth: 1) }
            .fixedSize()
            // Ya lo dice la canción.
            .accessibilityHidden(true)
    }
}

/// Tiempo transcurrido y restante. Se repinta una vez por segundo.
struct PlaybackTimes: View {
    static let font = Font.callout.monospacedDigit()

    let clock: PlaybackClock
    let dragged: Double?
    let isVisible: Bool
    /// Las cifras ruedan al cambiar. Solo donde los tiempos se ven un momento: es una animación
    /// por segundo.
    var rollsDigits = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(PlaybackSchedule(clock: clock, step: 1, isVisible: isVisible && dragged == nil)) { context in
            // Al parar el reloj la última fecha puede ser antigua: con él parado da igual cuál sea.
            if let labels = clock.labels(at: max(context.date, clock.date), fraction: dragged) {
                HStack {
                    Text(verbatim: labels.elapsed).contentTransition(.numericText())
                    Spacer()
                    Text(verbatim: labels.remaining).contentTransition(.numericText(countsDown: true))
                }
                // Al arrastrar, las cifras van con el ratón.
                .animation(rollsDigits && dragged == nil ? PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion) : nil, value: labels.elapsed)
            }
        }
        .prestoFont(Self.font)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

/// Progreso de la canción: una línea fina, como en Música, y el deslizador del sistema en su sitio cuando el
/// ratón pasa por encima, se arrastra o llega el teclado. El salto se envía al soltar. Es lo único de la barra que
/// se repinta mientras suena, dos veces por segundo.
struct PlaybackSlider: View {
    let player: PlayerBarModel
    /// Identificador de lo que suena: un arrastre solo vale para la canción en la que empezó.
    let song: String
    let clock: PlaybackClock
    @Binding var scrub: PlaybackScrub
    let isHovering: Bool
    let isVisible: Bool

    /// Con el teclado también hace falta ver dónde está el tirador.
    @FocusState private var isFocused: Bool

    var body: some View {
        let canSeek = player.actions.seek != nil && clock.duration != nil
        let dragged = scrub.dragged(in: song)
        let isInUse = canSeek && (isHovering || isFocused || dragged != nil)
        TimelineView(PlaybackSchedule(clock: clock, step: 0.5, isVisible: isVisible && dragged == nil)) { context in
            let _ = BodyCount.add("PlaybackLine")
            let progress = dragged ?? clock.progress(at: max(context.date, clock.date))
            // La canción se mira en el momento, no al pintar: puede cambiar justo antes de soltar.
            Slider(value: Binding { progress } set: { seek(scrub.change(to: $0, in: player.nowPlaying?.id)) }, in: 0...1) {
                Text(verbatim: L10n.playbackPosition.text)
            } onEditingChanged: {
                seek(scrub.editingChanged($0, in: player.nowPlaying?.id))
            }
            .playbackPositionAccessibility(clock: clock, at: max(context.date, clock.date), dragged: dragged, step: player.step)
            .thinLineWhenIdle(progress: progress, isInUse: isInUse)
        }
        .focused($isFocused)
        .labelsHidden()
        .controlSize(.mini)
        .tint(.primary)
        .allowsHitTesting(canSeek)
    }

    private func seek(_ target: Double?) {
        if let target { player.seek(to: target) }
    }
}

extension View {
    /// Un deslizador del sistema que mientras no se usa se ve como una línea fina, con el tirador escondido. Sigue
    /// siendo él quien recibe los clics y lo que lee VoiceOver.
    func thinLineWhenIdle(progress: Double, isInUse: Bool) -> some View {
        sliderThumbVisibility(isInUse ? .visible : .hidden)
            // Transparente del todo no recibiría el ratón ni existiría para VoiceOver.
            .opacity(isInUse ? 1 : 0.02)
            // Aunque vaya detrás, la línea se quedaría con los clics.
            .background { ThinProgressLine(progress: progress).opacity(isInUse ? 0 : 1).allowsHitTesting(false) }
            .animation(PlayerMotion.control, value: isInUse)
    }
}

/// Lo que se ve del progreso mientras no se usa. El deslizador del sistema más pequeño tiene la línea del doble de
/// gruesa, y no se puede cambiar.
struct ThinProgressLine: View {
    let progress: Double

    static let height: CGFloat = 2

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Blanco o negro, y no `.primary`: sobre el cristal sale a la mitad, y lo reproducido no destacaría del resto.
        let color: Color = colorScheme == .dark ? .white : .black
        Capsule().fill(color.opacity(contrast == .increased ? 0.45 : 0.25))
            .overlay { Filled(progress: progress).fill(color) }
            .frame(height: Self.height)
            .accessibilityHidden(true)
    }

    struct Filled: Shape {
        let progress: Double

        /// Al empezar es un punto y no un trozo de línea a medio redondear.
        func path(in rect: CGRect) -> Path {
            let width = min(max(rect.width * progress, rect.height), rect.width)
            return Path(roundedRect: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height), cornerRadius: rect.height / 2)
        }
    }
}

extension View {
    /// Lo que VoiceOver dice y hace con la posición de la canción o del vídeo: igual en la barra, en el
    /// minirreproductor, en la letra a pantalla completa y en la ventana de vídeo. Va en el deslizador, dentro de su `TimelineView`: así se oye el mismo
    /// segundo que se ve. El nombre no va aquí: el de la barra ya sale del texto del propio deslizador, y con dos
    /// se oiría repetido.
    /// - Parameter step: avanza, o retrocede si es negativo, tantos pasos de `PlaybackClock.stepLength`.
    func playbackPositionAccessibility(clock: PlaybackClock, at date: Date, dragged: Double?, step: @escaping (Double) -> Void) -> some View {
        accessibilityValue(Text(clock.spokenPosition(at: date, fraction: dragged), format: PlayerPositionFormat()))
            // El paso del sistema es una décima parte de la canción.
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Decide cuándo salta la canción mientras se usa el deslizador: una sola vez, al soltar, y solo si
/// sigue sonando la canción en la que empezó el arrastre.
struct PlaybackScrub: Equatable {
    /// Lo que sonaba al empezar a arrastrar.
    private var song: String?
    private(set) var isEditing = false
    private var position: Double?

    /// Parte de la canción bajo el ratón, o `nil` si no se está arrastrando o ya suena otra.
    func dragged(in song: String?) -> Double? { isEditing && self.song == song ? position : nil }

    /// El deslizador ha cambiado de valor. Devuelve adónde saltar, si toca ya: un cambio que no es
    /// de un arrastre (el teclado) no tiene un «soltar» que esperar.
    mutating func change(to value: Double, in song: String?) -> Double? {
        guard isEditing else { return value }
        position = self.song == song ? value : nil
        return nil
    }

    /// Empieza o acaba el arrastre. Devuelve adónde saltar.
    mutating func editingChanged(_ isEditing: Bool, in song: String?) -> Double? {
        let target = dragged(in: song)
        self = PlaybackScrub()
        if isEditing { (self.isEditing, self.song) = (true, song) }
        return isEditing ? nil : target
    }
}
