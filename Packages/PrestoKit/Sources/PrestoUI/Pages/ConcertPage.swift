import SwiftUI

/// Un concierto: quién, cuándo y dónde, y las entradas, que se compran en el navegador. Presto no vende nada ni
/// enseña la página de quien las vende.
struct ConcertPage: View {
    let concert: ConcertDetail
    let page: PageModel

    @Environment(\.pageBreakpoints) private var breakpoints
    @Environment(\.textScale) private var textScale
    @Environment(\.appearsActive) private var isActive

    var body: some View {
        let measures = breakpoints.detailHeader
        let isStacked = measures.isStacked, alignment: HorizontalAlignment = isStacked ? .center : .leading
        let stack = isStacked ? AnyLayout(VStackLayout(alignment: .center, spacing: 18)) : AnyLayout(HStackLayout(alignment: .top, spacing: DetailHeaderLayout.spacing))
        PageScrollView(page: page) {
            stack {
                ArtworkView(concert.artwork, side: measures.artworkSide, cornerRadius: 6, placeholder: MediaCard.Shape.circle.placeholder)
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                    .artworkAccessibility(of: concert.title)
                VStack(alignment: alignment, spacing: 0) {
                    title.prestoFont((isStacked ? Font.title : .largeTitle).bold()).prestoLineLimit(3).minimumScaleFactor(0.7)
                    if let event = concert.event {
                        Text(verbatim: event).prestoFont(.title3).foregroundStyle(PageInk.secondary).prestoLineLimit(3).padding(.top, 2)
                    }
                    facts.padding(.top, 18)
                    if concert.isPast {
                        Text(verbatim: L10n.concertIsPast.text).prestoFont(.body).foregroundStyle(PageInk.secondary).padding(.top, 18)
                    }
                    actions.padding(.top, 22)
                    if let source = concert.source {
                        Text(verbatim: L10n.concertSource.text(source)).prestoFont(.subheadline).foregroundStyle(PageInk.secondary).padding(.top, 18)
                    }
                }
                .multilineTextAlignment(isStacked ? .center : .leading)
                .frame(maxWidth: .infinity, alignment: isStacked ? .center : .leading)
            }
            .padding(.horizontal, PageLayout.detailMargin)
            .padding(.bottom, 26)
        }
    }

    /// El nombre lleva a la página del artista. Con varios, solo es el título: Apple casi nunca manda más de uno.
    @ViewBuilder private var title: some View {
        if concert.artists.count == 1, let artist = concert.artists.first {
            HeaderLink(title: concert.title, name: artist.name, route: artist.route).accessibilityAddTraits(.isHeader)
        } else {
            Text(verbatim: concert.title).accessibilityAddTraits(.isHeader)
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let date = concert.date { Fact(symbol: "calendar", title: .concertDate, text: date) }
            if concert.venue != nil || concert.address != nil {
                Fact(symbol: "mappin.and.ellipse", title: .concertPlace, text: concert.venue ?? concert.address ?? "", detail: concert.venue == nil ? nil : concert.address)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { tickets; webPage }
            VStack(spacing: 10) { tickets; webPage }
        }
    }

    @ViewBuilder private var tickets: some View {
        let label = Label { Text(verbatim: L10n.concertTickets.text).prestoFont(.body) } icon: { Image(systemName: "ticket") }
        switch concert.tickets.count {
        case 0: EmptyView()
        case 1:
            Link(destination: concert.tickets[0].address) { label }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help(L10n.concertTicketsHint.text(concert.tickets[0].vendor))
        case _ where textScale == 1:
            Menu { vendors } label: { label }
                .menuStyle(.button)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .fixedSize()
                .help(L10n.opensInBrowser.text)
        default:
            // El menú con el borde del sistema no hace caso del tamaño de la letra, como en Buscar.
            Menu { vendors } label: {
                HStack(spacing: 8) {
                    label
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .prestoFont(.body)
                .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .capsule)
                .contentShape(.capsule)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L10n.opensInBrowser.text)
        }
    }

    private var vendors: some View {
        ForEach(concert.tickets, id: \.self) { ticket in Link(destination: ticket.address) { Text(verbatim: ticket.vendor) } }
    }

    @ViewBuilder private var webPage: some View {
        if let address = concert.webPage {
            Link(destination: address) { Text(verbatim: L10n.concertWebPage.text).prestoFont(.body) }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .help(L10n.opensInBrowser.text)
        }
    }
}

/// Un dato con su símbolo. VoiceOver dice antes qué es.
private struct Fact: View {
    let symbol: String
    let title: L10n
    let text: String
    var detail: String?

    @TextScaled private var symbolWidth = 22.0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(PageInk.secondary).frame(width: symbolWidth)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: text)
                if let detail { Text(verbatim: detail).prestoFont(.callout).foregroundStyle(PageInk.secondary) }
            }
            .multilineTextAlignment(.leading)
            .textSelection(.enabled)
        }
        .prestoFont(.body)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.text)
        .accessibilityValue([text, detail].compactMap(\.self).joined(separator: ", "))
    }
}
