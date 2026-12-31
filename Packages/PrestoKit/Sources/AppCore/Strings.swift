import Foundation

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

    /// El idioma de los textos, para que las cifras y las fechas vayan en el mismo. Con la región del usuario
    /// si es su idioma.
    static let locale: Locale = {
        let language = Bundle.module.preferredLocalizations.first ?? "en"
        return Locale.current.language.languageCode?.identifier == language ? .current : Locale(identifier: language)
    }()

    /// Texto con número: elige `clave.one` o `clave.other`. Con el idioma puesto, separa los millares:
    /// «1,240 songs», «12.345 canciones».
    static func count(_ key: String, _ value: Int, locale: Locale = locale) -> String {
        String(format: text(key + (value == 1 ? ".one" : ".other")), locale: locale, value)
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
