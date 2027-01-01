import SwiftUI

typealias MiniPlayerFocus = FocusState<MiniPlayerControl?>.Binding

/// Título, y artista y álbum, de lo que suena; o que no suena nada.
struct MiniPlayerText: View {
    let now: NowPlaying?
    /// Encima de la ilustración, algo mayor.
    var isLarge = false
    /// Ampliado, guarda siempre el hueco de un título de dos líneas: la ventana no cambia con cada canción.
    var reservesHeight = false

    @Environment(\.textScale) private var textScale
    @TextScaled private var fullHeight = 48
    @State private var isWaitLong = false

    private var isLoading: Bool { now?.isLoading == true && now?.isPlaying == true }
    private var isWaiting: Bool { isLoading && isWaitLong }

    var body: some View {
        let _ = BodyCount.add("MiniPlayerText")
        VStack(alignment: .leading, spacing: isLarge ? 1 : 0) {
            title
                .prestoFont(isLarge ? .title2.weight(.medium) : .headline)
                .foregroundStyle(now == nil ? .secondary : .primary)
                // Encima del final de la línea, que se funde debajo: si le quitara ancho, el título volvería a empezar a
                // moverse al salir la señal y otra vez al irse.
                .mask {
                    HStack(spacing: 0) {
                        Color.black
                        if isWaiting {
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                            Color.clear.frame(width: 18)
                        }
                    }
                }
                .overlay(alignment: .trailing) { if isWaiting { LoadingSign() } }
            MarqueeText(text: now.map(Self.byline) ?? " ")
                .prestoFont(isLarge ? .title3 : .subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: reservesHeight && textScale > 1 ? fullHeight : nil, alignment: .leading)
        .help(now.map { [$0.title, Self.byline($0)].filter { !$0.isEmpty }.joined(separator: "\n") } ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(Self.spoken(now))
        // Que es en directo ya va en el nombre.
        .accessibilityValue(now.map { PlayerSpeech.status(isPlaying: $0.isPlaying, isLoading: $0.isLoading, isLive: false) } ?? "")
        .noticesLongWait(isLoading, isLong: $isWaitLong)
    }

    /// Ampliado, en dos líneas: se lee mejor que en marcha.
    @ViewBuilder private var title: some View {
        let title = now?.title ?? L10n.notPlaying.text
        if textScale > 1 {
            // Todo el ancho, como la que se desplaza: la señal de carga va al final de la línea, y no del texto.
            Text(verbatim: title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            MarqueeText(text: title)
        }
    }

    /// «Artista — álbum», como en Música. En una emisora, que es en directo.
    static func byline(_ now: NowPlaying) -> String { joined([now.artist, now.isLive ? L10n.live.text : now.album]) }

    private static func joined(_ parts: [String?]) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ")
    }

    /// Lo que dice VoiceOver: también el álbum, que no cabe en pantalla.
    static func spoken(_ now: NowPlaying?) -> String {
        guard let now else { return L10n.notPlaying.text }
        return [now.title, now.artist, now.album, now.isLive ? L10n.live.text : nil].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Botón con un símbolo. Encendido lleva un fondo además del color.
struct MiniPlayerButton: View {
    let label: L10n
    let symbol: String
    var look = MiniPlayerSymbolLook()
    var isOn = false
    /// Lo que VoiceOver dice de cómo está.
    var value = ""
    let control: MiniPlayerControl
    let focus: MiniPlayerFocus
    let action: PlayerBarActions.Action?

    var body: some View {
        Button { action?() } label: { MiniPlayerSymbol(name: symbol, look: look, isOn: isOn) }
            .buttonStyle(.plain)
            .disabled(action == nil)
            .focused(focus, equals: control)
            .help(label.text)
            .accessibilityLabel(label.text)
            .accessibilityValue(value)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Cómo es el símbolo de un botón.
struct MiniPlayerSymbolLook: Equatable {
    var font = Font.body
    var size = CGSize(width: 26, height: 26)
    /// Encima de la ilustración crece lo mismo que la ventana. En la fila pequeña, lo mismo que el texto.
    var growsWithWindow = false
    /// Más apagado que los demás mientras no está encendido.
    var isQuiet = false
    /// Sobre un círculo tenue.
    var hasCircle = false

    /// Las medidas de Música, tomadas de una captura.
    static let play = large(33, CGSize(width: 44, height: 36))
    static let skip = large(23, CGSize(width: 44, height: 36))
    static let order = large(16.5, CGSize(width: 36, height: 32), weight: .semibold, isQuiet: true)
    static let corner = large(16.5, CGSize(width: 36, height: 32))
    static let circle = large(14, CGSize(width: 26, height: 26), hasCircle: true)

    private static func large(_ points: CGFloat, _ size: CGSize, weight: Font.Weight = .medium, isQuiet: Bool = false, hasCircle: Bool = false) -> Self {
        Self(font: .system(size: points, weight: weight), size: size, growsWithWindow: true, isQuiet: isQuiet, hasCircle: hasCircle)
    }
}

private struct MiniPlayerSymbol: View {
    let name: String
    var look = MiniPlayerSymbolLook()
    var isOn = false

    var body: some View { Image(systemName: name).symbolReplaceTransition().modifier(MiniPlayerSymbolFrame(look: look, isOn: isOn)) }
}

/// El tamaño, el color y el fondo de un símbolo, sea o no de un botón nuestro.
struct MiniPlayerSymbolFrame: ViewModifier {
    let look: MiniPlayerSymbolLook
    var isOn = false

    @Environment(\.textScale) private var textScale
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let scale = look.growsWithWindow ? MiniPlayerMetrics(textScale: textScale).growth : textScale
        content
            .font(scale == 1 ? look.font : look.font.scaled(by: scale))
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : !isEnabled ? AnyShapeStyle(.tertiary) : look.isQuiet ? AnyShapeStyle(.white.opacity(MiniPlayerInk(contrast).quietSymbol)) : AnyShapeStyle(.primary))
            .frame(width: (look.size.width * scale).rounded(), height: (look.size.height * scale).rounded())
            .background {
                if look.hasCircle {
                    Circle().fill(.white.opacity(MiniPlayerInk(contrast).circle))
                } else if isOn {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.18))
                }
            }
            .contentShape(.rect)
            .contentShape(.focusEffect, look.hasCircle ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 8)))
    }
}

/// Anterior, reproducir y siguiente. Con `order`, a los lados van aleatorio y repetir, como en la cápsula.
struct MiniPlayerTransport: View {
    /// El orden de la cola de lo que suena.
    struct Order: Equatable {
        var isShuffled = false
        var repeatMode = NowPlaying.RepeatDisplay.off
    }

    let player: PlayerBarModel
    let isPlaying: Bool
    var order: Order?
    /// Encima de la ilustración.
    var isLarge = false
    let focus: MiniPlayerFocus

    @Environment(\.textScale) private var textScale

    var body: some View {
        let _ = BodyCount.add("MiniPlayerTransport")
        let skip: MiniPlayerSymbolLook = isLarge ? .skip : .init(font: .title3), play: MiniPlayerSymbolLook = isLarge ? .play : .init(font: .title)
        HStack(spacing: isLarge ? 14 * MiniPlayerMetrics(textScale: textScale).growth : (12 * textScale).rounded()) {
            if let order {
                MiniPlayerButton(
                    label: .shuffle, symbol: "shuffle", look: .order, isOn: order.isShuffled, value: PlayerSpeech.toggle(order.isShuffled),
                    control: .shuffle, focus: focus, action: player.canToggleShuffle ? player.toggleShuffle : nil
                )
                Spacer(minLength: 0)
            }
            MiniPlayerButton(label: .previous, symbol: "backward.fill", look: skip, control: .previous, focus: focus, action: player.canGoPrevious ? player.previous : nil)
            MiniPlayerButton(label: isPlaying ? .pause : .play, symbol: isPlaying ? "pause.fill" : "play.fill", look: play, control: .playPause, focus: focus, action: player.canTogglePlayPause ? player.togglePlayPause : nil)
            MiniPlayerButton(label: .next, symbol: "forward.fill", look: skip, control: .next, focus: focus, action: player.canGoNext ? player.next : nil)
            if let order {
                Spacer(minLength: 0)
                MiniPlayerButton(
                    label: .repeatMode, symbol: order.repeatMode == .one ? "repeat.1" : "repeat", look: .order, isOn: order.repeatMode != .off,
                    value: PlayerSpeech.repeatMode(order.repeatMode), control: .repeatMode, focus: focus, action: player.canCycleRepeat ? player.cycleRepeat : nil
                )
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Por dónde va la canción. Es lo único que se repinta mientras suena, una vez por segundo.
/// El salto se envía al soltar.
///
/// No recibe el modelo de la ventana: SwiftUI retiene los cierres del deslizador después de cerrarla.
struct MiniPlayerProgress: View {
    let player: PlayerBarModel
    let isVisible: Bool
    let clock: PlaybackClock
    /// Encima de la ilustración: más gruesa y con los tiempos debajo.
    var isLarge = false
    let focus: MiniPlayerFocus

    @State private var scrub = PlaybackScrub()
    @State private var isHovering = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let ink = MiniPlayerInk(contrast)
        let canSeek = player.actions.seek != nil && clock.duration != nil
        let dragged = scrub.dragged(in: player.nowPlaying?.id)
        // Como en la cápsula: el tirador solo sale cuando se va a usar.
        let isInUse = canSeek && (isHovering || focus.wrappedValue == .progress || dragged != nil)
        TimelineView(PlaybackSchedule(clock: clock, step: 1, isVisible: isVisible && dragged == nil)) { context in
            let _ = BodyCount.add("MiniPlayerProgress")
            // Con el reloj parado la última fecha puede ser antigua.
            let date = max(context.date, clock.date)
            let labels = clock.labels(at: date, fraction: dragged)
            VStack(spacing: isLarge ? 6 : 2) {
                Slider(value: Binding { dragged ?? clock.progress(at: date) } set: { seek(to: scrub.change(to: $0, in: player.nowPlaying?.id)) }) {
                    seek(to: scrub.editingChanged($0, in: player.nowPlaying?.id))
                }
                .controlSize(.mini)
                .labelsHidden()
                .thinLineWhenIdle(progress: dragged ?? clock.progress(at: date), isInUse: isInUse, line: isLarge ? ProgressLineStyle(height: 5, played: ink.played, unplayed: ink.unplayed) : .thin, animation: PlayerMotion.control)
                .modifier(HoverReader(isHovering: $isHovering))
                .focused(focus, equals: .progress)
                .accessibilityLabel(L10n.playbackPosition.text)
                .playbackPositionAccessibility(clock: clock, at: date, dragged: dragged, step: player.step)
                if isLarge {
                    HStack {
                        Text(verbatim: labels?.elapsed ?? " ")
                        Spacer()
                        Text(verbatim: labels?.remaining ?? " ")
                    }
                    .prestoFont(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(ink.times))
                    .accessibilityHidden(true)
                }
            }
        }
        .disabled(!canSeek)
    }

    private func seek(to fraction: Double?) {
        if let fraction { player.seek(to: fraction) }
    }
}

/// El altavoz abre a su lado el deslizador, como en la ventana principal.
struct MiniPlayerVolume: View {
    let model: MiniPlayerModel
    let focus: MiniPlayerFocus

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let player = model.player
        if let volume = player.volume {
            let _ = BodyCount.add("MiniPlayerVolume")
            HStack(spacing: 2) {
                if model.isVolumeExpanded {
                    Slider(value: Binding { player.volume ?? volume } set: { player.setVolume($0) }, in: 0...1)
                        .controlSize(.mini)
                        .labelsHidden()
                        .frame(width: 64)
                        .accessibilityLabel(L10n.volume.text)
                }
                MiniPlayerButton(label: .volume, symbol: VolumeControl.symbol(for: volume), look: .corner, isOn: model.isVolumeExpanded, control: .volume, focus: focus) {
                    withAnimation(reduceMotion ? nil : Motion.appear) { model.isVolumeExpanded.toggle() }
                }
                .accessibilityValue(PlayerSpeech.volume(volume))
            }
        }
    }
}

struct MiniPlayerPanelButton: View {
    let model: MiniPlayerModel
    let panel: MiniPlayerPanel
    let focus: MiniPlayerFocus

    private var toggle: PlayerBarActions.Action? {
        guard model.canToggle(panel) else { return nil }
        return { model.toggle(panel) }
    }

    var body: some View {
        let isOn = model.panel == panel
        MiniPlayerButton(
            label: panel.title, symbol: panel == .queue ? "list.bullet" : isOn ? "quote.bubble.fill" : "quote.bubble", look: .corner, isOn: isOn,
            control: panel == .queue ? .queue : .lyrics, focus: focus, action: toggle
        )
    }
}

/// Vuelve a la ventana principal, esté como esté. El mismo dibujo que el de venir, al revés.
struct MiniPlayerReturnButton: View {
    var look = MiniPlayerSymbolLook()
    let focus: MiniPlayerFocus

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        MiniPlayerButton(label: .switchFromMiniPlayer, symbol: "pip.exit", look: look, control: .mainWindow, focus: focus) {
            MiniPlayerCommand.swap.perform(isOpen: true, open: openWindow, dismiss: dismissWindow)
        }
    }
}

/// La cápsula de arriba a la derecha, en la barra de herramientas del sistema, que le pone el cristal.
struct MiniPlayerCorner: ToolbarContent {
    let model: MiniPlayerModel
    let focus: MiniPlayerFocus

    var body: some ToolbarContent {
        ToolbarSpacer(.flexible)
        ToolbarItem(placement: .primaryAction) { MiniPlayerCornerButtons(model: model, focus: focus) }
    }
}

private struct MiniPlayerCornerButtons: View {
    let model: MiniPlayerModel
    let focus: MiniPlayerFocus

    var body: some View {
        let _ = BodyCount.add("MiniPlayerCorner")
        let shown = MiniPlayerContents(layout: .artwork, player: model.player).corner(isVolumeExpanded: model.isVolumeExpanded)
        HStack(spacing: 0) {
            ForEach(shown, id: \.self) { control in
                switch control {
                case .mainWindow: MiniPlayerReturnButton(look: .corner, focus: focus)
                case .lyrics: MiniPlayerPanelButton(model: model, panel: .lyrics, focus: focus)
                case .queue: MiniPlayerPanelButton(model: model, panel: .queue, focus: focus)
                case .output: MiniPlayerButton(label: .output, symbol: "airplay.audio", look: .corner, control: .output, focus: focus, action: model.player.actions.showOutput)
                case .volume: MiniPlayerVolume(model: model, focus: focus)
                default: EmptyView()
                }
            }
        }
        // Sin esto, la barra de herramientas les pone a todos la etiqueta del primero.
        .accessibilityElement(children: .contain)
        .foregroundStyle(.white, .white.opacity(0.8), .white.opacity(0.4))
        .tint(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// Marca como favorita la canción que suena. No sale si no se puede marcar ni lo es.
struct MiniPlayerStar: View {
    let model: MiniPlayerModel
    let now: NowPlaying
    let focus: MiniPlayerFocus

    /// Una emisora no se marca, y sin permiso para cambiar la biblioteca solo sale si ya lo está.
    static func isShown(_ model: MiniPlayerModel, _ now: NowPlaying?) -> Bool {
        guard let now, MiniPlayerContents(layout: .artwork, player: model.player).controls.contains(.favorite), let root = model.songs(),
              let favorites = root.source.favorites, let row = SongMenuItems.row(now, isExplicit: false) else { return false }
        return root.source.canEditLibrary || favorites.isFavorite(track: row.id)
    }

    var body: some View {
        let _ = BodyCount.add("MiniPlayerStar")
        if let root = model.songs(), let favorites = root.source.favorites, let row = SongMenuItems.row(now, isExplicit: false) {
            let isFavorite = favorites.isFavorite(track: row.id), canEdit = root.source.canEditLibrary
            ZStack {
                if canEdit || isFavorite {
                    FavoriteStar(isFavorite: isFavorite, canEdit: canEdit) { root.source.editLibrary(.setFavorite($0), on: .track(row, route: .home)) }
                        .modifier(MiniPlayerSymbolFrame(look: .circle))
                        .focused(focus, equals: .favorite)
                }
            }
            .onChange(of: row.id, initial: true) { root.source.loadFavorite(of: row, at: 0, in: .home) }
        }
    }
}

/// El botón Más: lo que no cabe en el tamaño pequeño y la propia ventana.
struct MiniPlayerMore: View {
    let model: MiniPlayerModel
    let layout: MiniPlayerLayout
    let focus: MiniPlayerFocus

    @AppStorage(MiniPlayerSettings.hidesArtworkKey) private var hidesArtwork = false
    @AppStorage(MiniPlayerSettings.staysOnTopKey) private var staysOnTop = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let _ = BodyCount.add("MiniPlayerMore")
        let player = model.player
        let extra = MiniPlayerContents(layout: layout, player: player).menuControls
        Menu {
            if let root = model.songs(), let now = player.nowPlaying, let row = SongMenuItems.row(now, isExplicit: player.queue.current?.isExplicit == true) {
                LibraryMenuItems(target: .track(row, route: .home), root: root, isInPlace: true)
                Divider()
            }
            Button((hidesArtwork ? L10n.showLargeArtwork : .hideLargeArtwork).text) { hidesArtwork.toggle() }
            Divider()
            if !extra.isEmpty {
                ForEach([MiniPlayerPanel.lyrics, .queue], id: \.self) { panel in
                    Toggle(panel.title.text, isOn: Binding { model.panel == panel } set: { _ in model.toggle(panel) })
                        .disabled(!model.canToggle(panel))
                }
                if extra.contains(.output), let showOutput = player.actions.showOutput { Button(L10n.output.text) { showOutput() } }
                if extra.contains(.volume) {
                    Button(L10n.volumeUp.text) { player.changeVolume(steps: 1) }
                    Button(L10n.volumeDown.text) { player.changeVolume(steps: -1) }
                }
                Divider()
            }
            // Con la ilustración grande son botones.
            if extra.contains(.shuffle) {
                PlaybackOrderMenu(player: player)
                Divider()
            }
            Toggle(L10n.miniPlayerOnTop.text, isOn: $staysOnTop)
            Button(L10n.switchFromMiniPlayer.text) { MiniPlayerCommand.swap.perform(isOpen: true, open: openWindow, dismiss: dismissWindow) }
        } label: {
            MiniPlayerSymbol(name: "ellipsis", look: layout == .artwork ? .circle : .init())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .focused(focus, equals: .more)
        .help(L10n.more.text)
        .accessibilityLabel(L10n.more.text)
    }
}

/// Las órdenes de los controles como acciones de la ilustración, para VoiceOver, Control por voz y
/// Acceso total por teclado mientras no se ven.
struct MiniPlayerActions: View {
    let model: MiniPlayerModel

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let player = model.player
        if player.canTogglePlayPause { Button((player.summary.isPlaying ? L10n.pause : .play).text) { player.togglePlayPause() } }
        if player.canGoNext { Button(L10n.next.text) { player.next() } }
        if player.canGoPrevious { Button(L10n.previous.text) { player.previous() } }
        ForEach(MiniPlayerPanel.allCases, id: \.self) { panel in
            if model.canToggle(panel) { Button(panel.title.text) { model.toggle(panel) } }
        }
        Button(L10n.switchFromMiniPlayer.text) { MiniPlayerCommand.swap.perform(isOpen: true, open: openWindow, dismiss: dismissWindow) }
    }
}
