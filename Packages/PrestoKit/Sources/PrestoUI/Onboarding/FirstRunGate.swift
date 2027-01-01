import SwiftUI

/// La ventana principal: la app o, si aún no se puede entrar, la pantalla que dice por qué.
///
/// Mientras hay una pantalla, la app no se monta: no pide nada ni saca ningún diálogo del sistema.
public struct FirstRunGate<Content: View>: View {
    private let model: FirstRunModel
    private let announce: (String) -> Void
    private let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: FirstRunModel, @ViewBuilder content: @escaping () -> Content) {
        self.init(model: model, announce: { Announcer.post($0) }, content: content)
    }

    /// - Parameter announce: lo que hay que decir con VoiceOver.
    init(model: FirstRunModel, announce: @escaping (String) -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.model = model
        self.announce = announce
        self.content = content
    }

    public var body: some View {
        ZStack {
            if model.isUndecided || model.step != nil {
                // Sin saber qué toca, solo el fondo. Lo primero que sale no se anima: es lo que había que ver desde el principio.
                ZStack {
                    if let step = model.step {
                        FirstRunScreen(step: step, model: model)
                            .id(step)
                            .transition(.opacity)
                            .animation(reduceMotion ? nil : .smooth, value: step)
                    }
                }
                .frame(minWidth: 760, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
                .navigationTitle("Presto")
                .modifier(TextSizing())
                .background { TextSizeAlternateKey() }
            } else {
                content().modifier(LibrarySyncToolbar(model: model, announce: announce))
            }
        }
        .modifier(FirstRunWatch(model: model, announce: announce))
    }
}

/// Lo que pasa alrededor de la ventana y el modelo tiene que saber. Como modificador, volver a la ventana lo
/// repasa a él y no vuelve a construir la app, que lee la barra lateral del disco.
private struct FirstRunWatch: ViewModifier {
    let model: FirstRunModel
    let announce: (String) -> Void

    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content
            // Con el primer fotograma ya pintado: abrir no espera a lo que tarde el sistema en contestar.
            .onAppear { AfterCommit.run { [model] in model.start() } }
            // Al volver de Ajustes del Sistema o de Música.
            .onChange(of: appearsActive) { _, isActive in if isActive { model.refresh() } }
            .onChange(of: model.isSignedOut) { _, isSignedOut in model.signedOutChanged(isSignedOut) }
            // Con VoiceOver, que se sepa que la pantalla ha cambiado.
            .onChange(of: model.step) { old, step in
                // «Conectando», si es lo primero que sale, no es un cambio.
                if let step, old != nil || step != .connecting { announce(step.title.text) }
            }
            // Ni que se ha vuelto a mirar y sigue igual: se dice otra vez lo que pasa.
            .onChange(of: model.failedRetries) { if let step = model.step { announce(step.title.text) } }
    }
}

/// Lo que hay en la ventana la ocupa entera y de la barra de herramientas solo deja lo suyo: la letra a
/// pantalla completa.
struct CoversToolbar: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Pone el aviso en la barra de herramientas mientras hay algo que contar. Como modificador, cada avance
/// lo repinta a él y no vuelve a construir la app.
private struct LibrarySyncToolbar: ViewModifier {
    let model: FirstRunModel
    let announce: (String) -> Void

    @State private var isCovered = false

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(CoversToolbar.self) { isCovered = $0 }
            .toolbar {
                if model.sync != nil, !isCovered {
                    ToolbarItem(placement: .primaryAction) { LibrarySyncNotice(model: model) }
                }
            }
            .onChange(of: model.sync == nil) { _, isDone in if !isDone { announce(L10n.librarySyncing.text) } }
            .onChange(of: model.sync == .paused) { _, isPaused in if isPaused { announce(L10n.librarySyncPaused.text) } }
            .onChange(of: model.failedSyncRetries) { announce(L10n.librarySyncPaused.text) }
    }
}

/// El avance de la primera lectura de la biblioteca. Va en la barra de herramientas, donde no tapa nada de
/// la página ni del panel. Con el tamaño de letra del sistema, como el resto de la barra: no crece en alto.
struct LibrarySyncNotice: View {
    let model: FirstRunModel

    var body: some View {
        if let status = model.sync { notice(status).padding(.horizontal, 6) }
    }

    @ViewBuilder private func notice(_ status: LibrarySyncStatus) -> some View {
        switch status {
        case .reading(let part, let completed, let total):
            let detail = Self.detail(part, completed: completed, total: total)
            HStack(spacing: 8) {
                ProgressView(value: Double(min(completed, total)), total: Double(max(total, 1)))
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                // Siempre con el mismo ancho: si cambiara con cada página leída, AppKit recolocaría la barra, y al cambiar
                // de canción la ventana esperaría al servidor de ventanas. Ver `steadyDragRegion`.
                ZStack(alignment: .leading) {
                    ForEach(Self.widest(total: total), id: \.self) { Text(verbatim: $0).hidden() }
                    Text(verbatim: detail)
                }
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
            }
            .help(L10n.librarySyncing.text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.librarySyncing.text)
            .accessibilityValue(detail)
            .accessibilityAddTraits([.isStaticText, .updatesFrequently])
        case .paused:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath").accessibilityHidden(true)
                Text(verbatim: L10n.librarySyncPaused.text).font(.subheadline).lineLimit(1)
                Button(L10n.retry.text) { model.retrySync() }
            }
        }
    }

    /// Lo que puede llegar a ocupar, con cualquiera de las partes. Las bibliotecas de menos de diez mil canciones reservan
    /// todas lo mismo.
    static func widest(total: Int) -> [String] {
        var digits = 9_999
        while digits < total { digits = digits * 10 + 9 }
        return LibrarySyncStatus.Part.allCases.filter { $0 != .playlistTracks }.map { detail($0, completed: digits, total: digits) }
    }

    /// «Canciones: 1200 de 3050».
    static func detail(_ part: LibrarySyncStatus.Part, completed: Int, total: Int) -> String {
        let name: L10n = switch part {
        case .albums: .albums
        case .playlists, .playlistTracks: .playlists
        case .artists: .artists
        case .songs: .songs
        }
        func number(_ value: Int) -> String { value.formatted(.number.locale(L10n.locale)) }
        return String(format: L10n.librarySyncDetail.text, name.text, number(min(completed, total)), number(total))
    }
}
