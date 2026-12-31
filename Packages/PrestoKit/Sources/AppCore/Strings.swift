import Foundation
import PrestoUI

/// Textos que pone AppCore: títulos de página, pies y errores. Las traducciones
/// están en `Resources/<idioma>.lproj`.
enum Strings {
    static func text(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    }

    /// Título de una fila de resultados. Las que son una sección de la app se llaman como ella.
    static func searchSection(_ id: String) -> String {
        switch id {
        case "topResults": text("search.topResults")
        case "artists": text("page.artists")
        case "albums": text("page.albums")
        case "songs": text("page.songs")
        case "playlists": text("search.playlists")
        case "stations": text("search.stations")
        case "music-videos": text("page.musicVideos")
        // Solo llegan los tipos que se piden.
        default: ""
        }
    }

    static let language = Bundle.module.preferredLocalizations.first ?? "en"
    /// Para las cifras y las fechas, con la misma regla que la interfaz.
    static let locale = TextLocale.locale(for: language)

    /// Texto con número: elige `clave.one` o `clave.other`. El número se da ya escrito, con los
    /// millares separados: `%d` no haría caso de la región elegida aparte del idioma en Ajustes del Sistema.
    static func count(_ key: String, _ value: Int, locale: Locale = locale) -> String {
        String(format: text(key + (value == 1 ? ".one" : ".other")), value.formatted(.number.locale(locale)))
    }

    /// «12 canciones, 43 minutos» o «30 canciones, 1 hora, 12 minutos».
    static func footnote(songs: Int, milliseconds: Int) -> String {
        var parts = [count("count.songs", songs)]
        let minutes = Int((Double(milliseconds) / 60_000).rounded())
        if minutes >= 60 { parts.append(count("count.hours", minutes / 60)) }
        if minutes % 60 > 0 || minutes == 0 { parts.append(count("count.minutes", minutes % 60)) }
        return parts.joined(separator: ", ")
    }

    /// El comienzo de ese día en hora universal.
    static func day(_ text: String) -> Date? { try? Date(text, strategy: .iso8601.year().month().day()) }

    /// `2025-11-07` como «7 de noviembre de 2025», en el idioma en que está la app. `nil` si la
    /// fecha no trae el día.
    static func releaseDate(_ text: String, style: Date.FormatStyle.DateStyle = .long) -> String? {
        guard let date = day(text) else { return nil }
        // La fecha se lee en hora universal; con la del usuario podría salir el día anterior.
        return date.formatted(Date.FormatStyle(date: style, time: .omitted, locale: locale, timeZone: .gmt))
    }
}
