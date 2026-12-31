import SwiftUI

/// Panel de solo lectura con lo que se sabe de una canción, un vídeo, un álbum o una playlist. Todo con
/// componentes del sistema: un formulario agrupado, con cada dato en su fila y el texto seleccionable.
struct InfoPanel: View {
    let model: InfoModel

    @Environment(\.textScale) private var textScale

    var body: some View {
        if let info = model.item {
            let sections = InfoFields.sections(for: info)
            Form {
                Section { InfoHeader(info: info) }
                ForEach(sections) { section in
                    // Antes que la edición y el enlace: es lo que más se busca de una canción.
                    if section.id == sections.first(where: { $0.kind == .release || $0.kind == .link })?.id { InfoCredits(model: model) }
                    Section {
                        ForEach(section.fields) { InfoRow(field: $0) }
                        if section.kind == .link {
                            Button { model.copyLink() } label: { Label(L10n.copyLink.text, systemImage: "link").prestoFont(.body) }
                        }
                    } header: {
                        if let title = section.title { Text(verbatim: title).prestoFont(.headline).accessibilityAddTraits(.isHeader) }
                    }
                }
                if !sections.contains(where: { $0.kind == .release || $0.kind == .link }) { InfoCredits(model: model) }
            }
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: Self.width(textScale: textScale))
            .frame(minHeight: 260, idealHeight: Self.idealHeight(rows: sections.reduce(0) { $0 + $1.fields.count }, sections: sections.count, hasCredits: model.credits != .none, textScale: textScale), maxHeight: Self.maximumHeight)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { model.close() } label: { Text(verbatim: L10n.infoDone.text).prestoFont(.body) }
                }
            }
            .onExitCommand { model.close() }
        }
    }

    /// Crece la mitad que el texto, como Ajustes: los valores largos pasan a otra línea.
    static func width(textScale: CGFloat) -> CGFloat { (460 * (1 + (textScale - 1) / 2)).rounded() }

    /// Con la barra del botón, la hoja mide 665 al 100 % y 680 al 200 %: cabe en la pantalla más baja, la de 800 puntos.
    static let maximumHeight: CGFloat = 600

    /// Lo que mide el formulario, con las medidas tomadas de una captura, para que la hoja nazca a su tamaño: una
    /// hoja no pregunta por el contenido de una lista. Si se queda corta, se desplaza.
    /// Los créditos cuentan siempre lo mismo, estén o no: la hoja no cambia de tamaño cuando llegan.
    static func idealHeight(rows: Int, sections: Int, hasCredits: Bool = false, textScale: CGFloat) -> CGFloat {
        let header: CGFloat = 174, row: CGFloat = 37, section: CGFloat = 56, link: CGFloat = 37, credits: CGFloat = hasCredits ? 56 + 3 * 52 : 0
        return min(maximumHeight, ((header + CGFloat(rows) * row + CGFloat(sections - 1) * section + link + credits) * (1 + (textScale - 1) * 0.7)).rounded())
    }
}

/// La carátula, el título y quién lo firma.
private struct InfoHeader: View {
    let info: ItemInfo

    @TextScaled private var side = 96.0

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            // Un vídeo es apaisado.
            ArtworkView(info.artwork, size: CGSize(width: info.kind == .musicVideo ? (side * 16 / 9).rounded() : side, height: side), placeholder: placeholder)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: info.title)
                    .prestoFont(.title2.weight(.semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let artist = info.artist {
                    Text(verbatim: artist)
                        .prestoFont(.title3)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }

    private var placeholder: String {
        switch info.kind {
        case .song, .album: "music.note"
        case .musicVideo: "music.note.tv"
        case .playlist: "music.note.list"
        }
    }
}

/// Un dato: su nombre a un lado y su valor al otro. VoiceOver los lee juntos, como una sola cosa.
private struct InfoRow: View {
    let field: InfoField

    var body: some View {
        LabeledContent {
            Text(verbatim: field.value)
                .prestoFont(.body)
                .textSelection(.enabled)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        } label: {
            Text(verbatim: field.label).prestoFont(.body)
        }
        .accessibilityElement(children: .ignore)
        // Sin decir qué es, VoiceOver lo da por algo desconocido.
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(field.label)
        .accessibilityValue(field.value)
    }
}
