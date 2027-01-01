import Foundation
import Testing
@testable import AppCore
@testable import PrestoUI

/// Los textos de los dos módulos, leídos de sus ficheros.
@Suite("Nombres y claves de los textos")
struct LocalizationTests {
    private static let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")

    private func texts(_ module: String, _ language: String) throws -> [String: String] {
        let file = Self.sources.appending(path: "\(module)/Resources/\(language).lproj/Localizable.strings")
        return try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: String])
    }

    private func code(of module: String) throws -> String {
        let files = FileManager.default.enumerator(at: Self.sources.appending(path: module), includingPropertiesForKeys: nil)
        return try (files?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    /// La barra lateral pone sus nombres y AppCore, el título de cada página: el mismo sitio se llama igual.
    @Test(arguments: ["en", "es"]) func cadaSecciónSeLlamaIgualEnLaBarraYEnSuPágina(_ language: String) throws {
        let sidebar = try texts("PrestoUI", language), pages = try texts("AppCore", language)
        for (section, page) in [
            (L10n.search, "page.search"), (.home, "page.home"), (.browse, "page.browse"), (.radio, "page.radio"), (.recentlyAdded, "page.recentlyAdded"),
            (.artists, "page.artists"), (.albums, "page.albums"), (.songs, "page.songs"), (.allPlaylists, "page.allPlaylists"), (.musicVideos, "page.musicVideos"),
            (.madeForYou, "page.madeForYou"), (.pins, "page.pins"), (.libraryMix, "mix.title"),
        ] {
            #expect(sidebar[section.rawValue] == pages[page] && pages[page] != nil, "\(page)")
        }
    }

    /// Como los llama Música en español, también en singular: «Videoclip», nunca «Vídeo musical».
    @Test func losVideoclipsSeLlamanComoEnMúsica() throws {
        #expect(try texts("AppCore", "es")["kind.musicVideo"] == "Videoclip" && texts("AppCore", "en")["kind.musicVideo"] == "Music Video")
        for module in ["AppCore", "PrestoUI"] {
            for (key, text) in try texts(module, "es") { #expect(!text.localizedCaseInsensitiveContains("vídeo musical") && !text.localizedCaseInsensitiveContains("vídeos musicales"), "\(key)") }
        }
    }

    /// Una cosa, un nombre: Música dice «ilustración», y así estaba ya en el minirreproductor.
    @Test func lasIlustracionesTienenUnSoloNombre() throws {
        for module in ["AppCore", "PrestoUI"] {
            for (key, text) in try texts(module, "es") { #expect(!text.localizedCaseInsensitiveContains("carátula"), "\(key)") }
            for (key, text) in try texts(module, "en") { #expect(!text.localizedCaseInsensitiveContains("animated"), "\(key)") }
        }
    }

    /// La orden, la pregunta, el aviso y el error de una misma acción usan el mismo verbo. «Quitar» queda para
    /// la cola, como en Música, y para lo elegido, que no se borra de ningún sitio. «Trasladar», para las carpetas.
    @Test func eliminarSeDiceIgualDePrincipioAFin() throws {
        let spanish = try texts("PrestoUI", "es").merging(texts("AppCore", "es")) { $1 }
        for (key, text) in spanish where !["queue.remove", "status.removedFromQueue", "selection.remove"].contains(key) {
            #expect(text.firstMatch(of: /(?i)\b(quit(ar|ado|ada|arla)|quítala)\b/) == nil, "\(key)")
        }
        let english = try texts("PrestoUI", "en").merging(texts("AppCore", "en")) { $1 }
        for key in ["menu.removeFromLibrary", "dialog.confirmRemove", "selection.confirmRemove", "edit.remove", "settings.library.footer", "status.removedFromLibrary"] {
            #expect(english[key]?.localizedCaseInsensitiveContains("delete") == true && english[key]?.localizedCaseInsensitiveContains("remove") == false, "\(key)")
        }
        for key in ["menu.moveToFolder", "menu.moveToNamedFolder", "edit.moveFolder", "edit.movePlaylist", "edit.folderNotEmpty"] { #expect(spanish[key]?.localizedCaseInsensitiveContains("traslad") == true, "\(key)") }
    }

    /// Las cifras llegan ya escritas, con `%@`: con `%d` saldría cualquier número. Y las comillas, las españolas.
    @Test func losHuecosYLasComillasSonLosDeSiempre() throws {
        for module in ["AppCore", "PrestoUI"] {
            for language in ["en", "es"] {
                for (key, text) in try texts(module, language) { #expect(!text.contains(/%(\d\$)?[^@\d ]/), "\(key)") }
            }
            for (key, text) in try texts(module, "es") { #expect(!text.contains(/[“”]/), "\(key)") }
        }
    }

    /// El título de una pantalla vacía o de un error, siempre igual: sin punto y, en inglés, con mayúsculas de título,
    /// como los del sistema. Las palabras cortas («on», «for», «to») van en minúscula.
    @Test func losTítulosDePantallaVaciaOErrorSeEscribenIgual() throws {
        let keys: [L10n] = [.loadFailed, .emptyPage, .emptySongs, .emptyAlbums, .emptyArtists, .emptyPlaylist, .searchNoResults, .videoFailed, .lyricsUnavailable, .lyricsFailed, .queueEmpty]
        let english = try texts("PrestoUI", "en"), spanish = try texts("PrestoUI", "es")
        for key in keys.map(\.rawValue) + english.keys.filter({ $0.hasPrefix("firstRun.") && $0.hasSuffix(".title") }) {
            let title = try #require(english[key]), translated = try #require(spanish[key])
            #expect(!title.hasSuffix(".") && !translated.hasSuffix("."), "\(key)")
            for word in title.split(separator: " ") where word.count > 3 { #expect(word.first?.isLowercase == false, "\(key): «\(word)»") }
        }
    }

    /// Las mayúsculas las pone el distintivo: la misma palabra va dentro de frases y la lee VoiceOver.
    @Test func ningúnTextoVaEnMayúsculas() throws {
        for module in ["AppCore", "PrestoUI"] {
            for language in ["en", "es"] {
                for (key, text) in try texts(module, language) where !["info.upc", "info.done"].contains(key) {
                    #expect(text != text.uppercased() || text == text.lowercased(), "\(key)")
                }
            }
        }
    }

    /// Lo que Música llama de una manera, aquí se llama igual. Sacado de sus propios textos en español.
    @Test func seUsanLasPalabrasDeMúsica() throws {
        let names = [
            "action.pause": "Pausa", "queue.clear": "Borrar", "queue.remove": "Quitar de la cola", "lyrics.unavailable": "La letra no está disponible", "lyrics.writtenBy": "Autoría: %@",
            "miniPlayer.notPlaying": "No se reproduce nada", "status.explicit": "Contenido explícito", "status.playing": "Reproduciendo", "status.live": "En directo",
            "action.volumeUp": "Aumentar volumen", "action.volumeMaximum": "Ajustar volumen al máximo", "info.label": "Discográfica", "info.added": "Fecha de inclusión",
            "menu.moveToFolder": "Trasladar a carpeta", "info.modified": "Fecha de modificación", "info.released": "Fecha de lanzamiento", "info.audio.hiResLossless": "Alta resolución sin pérdida",
        ]
        let screens = try texts("PrestoUI", "es"), pages = try texts("AppCore", "es")
        for (key, name) in names { #expect(screens[key] == name, "\(key)") }
        #expect(pages["artist.topSongs"] == "Top canciones" && pages["search.topResults"] == "Resultados principales")
    }

    /// Lo que en inglés se llama igual, en español también. Salvo dos palabras que en español son dos.
    @Test func loMismoNoSeTraduceDeDosManeras() throws {
        var spanish: [String: Set<String>] = [:]
        for module in ["AppCore", "PrestoUI"] {
            let english = try texts(module, "en"), translated = try texts(module, "es")
            // El menú «Nueva» crea una playlist; la sección «New» es «Novedades».
            for (key, text) in english where !["menu.new", "status.favorite", "column.favorite"].contains(key) { spanish[text, default: []].insert(translated[key] ?? "") }
        }
        for (text, translations) in spanish { #expect(translations.count == 1, "\(text): \(translations.sorted())") }
    }

    /// La región cuenta si el idioma de los textos es el del usuario. `rg` es la que se elige aparte en Ajustes del Sistema.
    @Test(arguments: [
        ("en", "en_US", "12,345"), ("en", "en_ES", "12.345"), ("en", "en_US@rg=eszzzz", "12.345"), ("es", "es_ES", "12.345"), ("es", "es_MX", "12,345"),
        ("en", "de_DE", "12,345"), ("es", "en_US", "12.345"),
    ])
    func losMillaresSiguenLaRegiónDelUsuario(_ language: String, _ user: String, _ expected: String) {
        let locale = TextLocale.locale(for: language, current: Locale(identifier: user))
        #expect(12_345.formatted(.number.locale(locale)) == expected)
        #expect(Strings.count("count.songs", 12_345, locale: locale).hasPrefix(expected + " "))
    }

    /// El pie de una página lo pone AppCore, y la selección o la búsqueda, PrestoUI: la misma cantidad se escribe igual.
    @Test func lasCifrasSiguenLaMismaReglaEnLosDosMódulos() {
        #expect(Strings.locale == TextLocale.locale(for: Strings.language) && L10n.locale == TextLocale.locale(for: L10n.language))
    }

    @Test func noSobraNiFaltaNingunaClave() throws {
        for module in ["AppCore", "PrestoUI"] { #expect(try Set(texts(module, "es").keys) == Set(texts(module, "en").keys)) }
        #expect(try Set(texts("PrestoUI", "es").keys) == Set(L10n.allCases.map(\.rawValue)))
        let code = try code(of: "AppCore")
        for key in try texts("AppCore", "es").keys {
            // Las que llevan número terminan en `.one` y `.other`.
            let name = key.replacing(/\.(one|other)$/, with: "")
            #expect(code.contains("\"\(name)\""), "\(key) no se usa")
        }
    }
}
