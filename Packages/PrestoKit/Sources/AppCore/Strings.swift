import Foundation

/// Textos que pone AppCore: títulos de página, pies y errores. Las traducciones
/// están en `Resources/<idioma>.lproj`.
enum Strings {
    static func text(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    }

    /// Texto con número: elige `clave.one` o `clave.other`.
    static func count(_ key: String, _ value: Int) -> String {
        String(format: text(key + (value == 1 ? ".one" : ".other")), value)
    }

    /// «12 canciones, 43 minutos» o «30 canciones, 1 hora, 12 minutos».
    static func footnote(songs: Int, milliseconds: Int) -> String {
        var parts = [count("count.songs", songs)]
        let minutes = Int((Double(milliseconds) / 60_000).rounded())
        if minutes >= 60 { parts.append(count("count.hours", minutes / 60)) }
        if minutes % 60 > 0 || minutes == 0 { parts.append(count("count.minutes", minutes % 60)) }
        return parts.joined(separator: ", ")
    }
}
