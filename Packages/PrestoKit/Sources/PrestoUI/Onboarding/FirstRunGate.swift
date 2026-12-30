import SwiftUI

/// La ventana principal: la app o, si aún no se puede entrar, la pantalla que dice por qué.
///
/// Mientras hay una pantalla, la app no se monta: no pide nada ni saca ningún diálogo del sistema.
public struct FirstRunGate<Content: View>: View {
    private let model: FirstRunModel
    private let content: () -> Content

    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: FirstRunModel, @ViewBuilder content: @escaping () -> Content) {
        self.model = model
        self.content = content
    }

    public var body: some View {
        ZStack {
            if let step = model.step {
                FirstRunScreen(step: step, model: model)
                    .id(step)
                    .transition(.opacity)
                    .animation(reduceMotion ? nil : .smooth, value: step)
                    .frame(minWidth: 760, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
                    .navigationTitle("Presto")
                    .modifier(TextSizing())
                    .background { TextSizeAlternateKey() }
            } else {
                content().overlay(alignment: .topTrailing) { LibrarySyncNotice(model: model) }
            }
        }
        .onAppear { model.start() }
        // Al volver de Ajustes del Sistema o de Música.
        .onChange(of: appearsActive) { _, isActive in if isActive { model.refresh() } }
        .onChange(of: model.isSignedOut) { _, isSignedOut in model.signedOutChanged(isSignedOut) }
        // Con VoiceOver, que se sepa que la pantalla ha cambiado.
        .onChange(of: model.step) { _, step in if let step { Announcer.post(step.title.text) } }
    }
}

/// El avance de la primera lectura de la biblioteca, arriba a la derecha, sin tapar el reproductor.
struct LibrarySyncNotice: View {
    let model: FirstRunModel

    @AppStorage(TextSize.key) private var textSize = TextSize.standard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let status = model.sync {
                notice(status)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.regularMaterial, in: .rect(cornerRadius: 14, style: .continuous))
                    .padding(12)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .smooth, value: model.sync == nil)
        .environment(\.textScale, TextSize.scale(textSize))
        .onChange(of: model.sync == nil) { _, isDone in if !isDone { Announcer.post(L10n.librarySyncing.text) } }
        .onChange(of: model.sync == .paused) { _, isPaused in if isPaused { Announcer.post(L10n.librarySyncPaused.text) } }
    }

    @ViewBuilder private func notice(_ status: LibrarySyncStatus) -> some View {
        switch status {
        case .reading(let part, let completed, let total):
            let detail = Self.detail(part, completed: completed, total: total)
            HStack(spacing: 10) {
                ProgressView(value: Double(min(completed, total)), total: Double(max(total, 1)))
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: L10n.librarySyncing.text).prestoFont(.subheadline.weight(.semibold))
                    Text(verbatim: detail).prestoFont(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.librarySyncing.text)
            .accessibilityValue(detail)
            .accessibilityAddTraits([.isStaticText, .updatesFrequently])
        case .paused:
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath").accessibilityHidden(true)
                Text(verbatim: L10n.librarySyncPaused.text).prestoFont(.subheadline)
                Button { model.retrySync() } label: { Text(verbatim: L10n.retry.text).prestoFont(.subheadline) }
            }
        }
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
