import SwiftUI

/// Tarjeta de un concierto: la foto del artista con el día en una hoja de calendario, como en Música, y debajo
/// quién, en qué sala y en qué ciudad. Como las demás, su altura se sabe sin medirla.
struct ConcertCardView: View {
    let card: MediaCard
    let concert: ConcertSummary
    let side: CGFloat

    @Environment(\.textScale) private var textScale

    private static let lineHeight: CGFloat = 16
    private static let textGap: CGFloat = 8

    private static func textHeight(textScale: CGFloat) -> CGFloat { (3 * lineHeight * CGFloat(MediaCardView.lines(textScale: textScale)) * textScale).rounded() }
    static func height(side: CGFloat, textScale: CGFloat) -> CGFloat { side + textGap + textHeight(textScale: textScale) }

    var body: some View {
        let _ = BodyCount.add("ConcertCardView")
        CardLink(card: card) {
            VStack(alignment: .leading, spacing: Self.textGap) {
                ArtworkView(card.artwork, size: CGSize(width: side, height: side), placeholder: MediaCard.Shape.circle.placeholder, loadSize: MediaCard.Shape.square.size(width: ArtworkStep.size(side)))
                    .overlay(alignment: .topLeading) {
                        if let day = concert.day, let month = concert.month { CalendarLeaf(day: day, month: month).padding(8) }
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: card.title).foregroundStyle(.primary).layoutPriority(1)
                    if let venue = concert.venue { Text(verbatim: venue).foregroundStyle(PageInk.secondary) }
                    if let detail = concert.detail { Text(verbatim: detail).foregroundStyle(PageInk.secondary) }
                }
                .prestoFont(.callout)
                .lineLimit(MediaCardView.lines(textScale: textScale))
                .multilineTextAlignment(.leading)
                .frame(width: side, alignment: .topLeading)
                .frame(minHeight: Self.textHeight(textScale: textScale), alignment: .top)
            }
            .contentShape(Rectangle())
            // La hoja y las líneas de debajo, por separado, no dicen el día de la semana con su mes: se lee la
            // fecha entera, que va en el subtítulo.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([card.title, card.subtitle].compactMap(\.self).joined(separator: ", "))
        }
        .modifier(CardHelp(card: card))
    }
}

/// El día y el mes, como en el icono de Calendario. Sobre una foto cualquiera, así que lleva su propio fondo.
struct CalendarLeaf: View {
    let day: String
    let month: String

    @TextScaled private var width = 42.0
    @TextScaled private var monthSize = 10.0
    @TextScaled private var daySize = 20.0

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: month).font(.system(size: monthSize, weight: .semibold)).foregroundStyle(.red)
            Text(verbatim: day).font(.system(size: daySize, weight: .semibold)).monospacedDigit().foregroundStyle(.primary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.vertical, 4)
        .padding(.horizontal, 3)
        .frame(width: width)
        .background(.background, in: .rect(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}
