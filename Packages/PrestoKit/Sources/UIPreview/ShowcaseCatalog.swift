import AppKit
import PrestoUI

/// Los nombres del escaparate. Todo es inventado: artistas, discos, canciones, playlists y letra.
extension Showcase {
    struct Artist {
        var name: String
        /// Cuántas siluetas salen en su foto.
        var people = 1
    }

    struct Album {
        var title: String
        var artist: Int
        var genre: Int
        var year: Int
        var style: GeneratedArtwork.Style
        var palette: Int
        var lettering = Canvas.Lettering.none
        var design = NSFontDescriptor.SystemDesign.default

        var artistName: String { Showcase.artists[artist].name }
    }

    nonisolated static let artists = [
        Artist(name: "The Tin Comets", people: 4), Artist(name: "Night Tram", people: 2), Artist(name: "Mara Velloso"), Artist(name: "Velvet Cartographers", people: 3),
        Artist(name: "Southbound Herons", people: 3), Artist(name: "Cassia Bloom"), Artist(name: "Papaya Motel", people: 4), Artist(name: "Halden Ström"),
        Artist(name: "Static Orchard", people: 3), Artist(name: "Quiet Machinery", people: 2), Artist(name: "Olga Fern"), Artist(name: "Kobo Lane"),
    ]

    nonisolated static let genres = [
        text("Alternative", "Alternativa"), text("Electronic", "Electrónica"), "Pop", "Indie Rock", "Folk", "Jazz", text("Classical", "Clásica"), "Hip-Hop", "Ambient", "Soul",
        text("Latin", "Latina"), text("Dance", "Dance"),
    ]

    nonisolated static let albums = [
        Album(title: "Slow Satellites", artist: 0, genre: 0, year: 2026, style: .orbits, palette: 0, lettering: .top),
        Album(title: "Midnight Tramlines", artist: 1, genre: 1, year: 2025, style: .skyline, palette: 5),
        Album(title: "Salt & Neon", artist: 2, genre: 2, year: 2026, style: .sunset, palette: 2, lettering: .top, design: .rounded),
        Album(title: "Maps for Nowhere", artist: 3, genre: 3, year: 2024, style: .hills, palette: 8, lettering: .top, design: .serif),
        Album(title: "Low Tide Radio", artist: 4, genre: 4, year: 2023, style: .waves, palette: 1),
        Album(title: "Glass Garden", artist: 5, genre: 2, year: 2025, style: .bloom, palette: 9),
        Album(title: "Kitchen Disco", artist: 6, genre: 11, year: 2026, style: .quarters, palette: 4),
        Album(title: "The Long Way Up", artist: 7, genre: 6, year: 2022, style: .hills, palette: 6, lettering: .top, design: .serif),
        Album(title: "Orchard Noise", artist: 8, genre: 3, year: 2024, style: .stripes, palette: 7),
        Album(title: "Soft Engines", artist: 9, genre: 8, year: 2025, style: .glow, palette: 5, lettering: .bottom),
        Album(title: "Ten Small Suns", artist: 10, genre: 5, year: 2021, style: .dots, palette: 4),
        Album(title: "Concrete Palms", artist: 11, genre: 7, year: 2026, style: .sunset, palette: 3),
        Album(title: "Good Night, Machines", artist: 9, genre: 8, year: 2023, style: .ripples, palette: 9),
        Album(title: "Elevator Weather", artist: 0, genre: 0, year: 2024, style: .arcs, palette: 8),
        Album(title: "Blue Hour Club", artist: 1, genre: 1, year: 2023, style: .glow, palette: 9, lettering: .top, design: .rounded),
        Album(title: "Marigold", artist: 2, genre: 2, year: 2023, style: .bloom, palette: 4),
        Album(title: "North by Accident", artist: 3, genre: 3, year: 2022, style: .stripes, palette: 1),
        Album(title: "Paper Boats", artist: 4, genre: 4, year: 2025, style: .waves, palette: 6, lettering: .top, design: .serif),
        Album(title: "Overgrown Rooms", artist: 5, genre: 9, year: 2022, style: .dots, palette: 3),
        Album(title: "Motel Tropical", artist: 6, genre: 10, year: 2024, style: .sunset, palette: 9, lettering: .top),
        Album(title: "Nocturnes for Rain", artist: 7, genre: 6, year: 2024, style: .ripples, palette: 1),
        Album(title: "Feedback Flowers", artist: 8, genre: 3, year: 2026, style: .bloom, palette: 7),
        Album(title: "Warm Circuits", artist: 9, genre: 8, year: 2021, style: .quarters, palette: 9),
        Album(title: "After the Quartet", artist: 10, genre: 5, year: 2025, style: .arcs, palette: 7),
        Album(title: "Rooftop Arithmetic", artist: 11, genre: 7, year: 2024, style: .skyline, palette: 0),
        Album(title: "Second Moon", artist: 0, genre: 0, year: 2022, style: .hills, palette: 5),
        Album(title: "Overnight Parcel", artist: 1, genre: 1, year: 2021, style: .stripes, palette: 0),
        Album(title: "Peach Static", artist: 2, genre: 2, year: 2021, style: .glow, palette: 6),
        Album(title: "Atlas, Interrupted", artist: 3, genre: 3, year: 2026, style: .quarters, palette: 1),
        Album(title: "Harbor Lights Off", artist: 4, genre: 4, year: 2021, style: .orbits, palette: 8),
        Album(title: "Tender Hardware", artist: 5, genre: 9, year: 2024, style: .arcs, palette: 2),
        Album(title: "Pool Closed", artist: 6, genre: 11, year: 2022, style: .waves, palette: 5, lettering: .top, design: .rounded),
        Album(title: "Snow on Strings", artist: 7, genre: 6, year: 2026, style: .dots, palette: 5),
        Album(title: "Pocket Thunder", artist: 0, genre: 0, year: 2021, style: .ripples, palette: 4, lettering: .bottom),
        Album(title: "Ladders to the Sea", artist: 10, genre: 5, year: 2023, style: .waves, palette: 0),
        Album(title: "Sidewalk Opera", artist: 11, genre: 7, year: 2022, style: .stripes, palette: 2),
    ]

    nonisolated static let firstAlbumSongs = [
        "Launch Window", "Slow Satellites", "Tin Roof, Meteor Shower", "Borrowed Gravity", "Radio Silence, Please", "Paper Telescope",
        "The Dog Who Saw Saturn", "Orbit Me Home", "Small Hours, Big Sky", "Dust and Dial Tones", "Re-Entry", "Last Light on the Dish",
    ]

    nonisolated static let songs = [
        "Night Bus Choir", "Umbrella Season", "Copper Wire Heart", "Seven Missed Calls", "Lemon Tree Avenue", "All-Night Laundry", "Quiet Riot of Birds", "Static on the Stairs", "Hold the Elevator",
        "Swimming Pool in Winter", "Good Night, Operator", "Yellow Raincoat", "Cardboard Castles", "Half Past Forever", "The Neighbor’s Piano", "Tangerine Hour", "Slow Dance at the Depot",
        "Ghost of a Good Idea", "Second-Hand Thunder", "Window Seat", "Night Shift Lullaby", "Postcard from Tuesday", "Velcro Heart", "Dial-Up Romance", "Bicycles at Dawn", "Salt in the Radio", "Fold the Map",
        "Kites Without Strings", "Lighthouse Keeper’s Day Off", "Honey and Diesel", "Midnight at the Aquarium", "Footnotes", "Sunday Engine", "Plastic Flamingos", "Room for One More Moon",
        "Echoes in the Kitchen", "Borrowed Umbrella", "Marble Staircase", "Parallel Parking", "Fireflies on Mute", "Two Left Shoes", "The Night We Fixed the Clock", "Sugar on the Snare",
        "Weather Permitting", "Long Division", "Harbor Song", "Everything but the Drums",
    ]

    struct Playlist {
        var name: String
        var owner: String
    }

    nonisolated static let playlists = [
        Playlist(name: text("Night Drive", "Conducir de noche"), owner: "Alex Rivera"), Playlist(name: text("Sunday Kitchen", "Cocina de domingo"), owner: "Alex Rivera"),
        Playlist(name: text("Deep Focus", "Concentración"), owner: "Alex Rivera"), Playlist(name: text("Between Meetings", "Entre reuniones"), owner: "Alex Rivera"),
        Playlist(name: text("Morning Run", "Correr por la mañana"), owner: "Alex Rivera"), Playlist(name: text("Rainy Window", "Lluvia en la ventana"), owner: "Alex Rivera"),
        Playlist(name: text("Dinner with Friends", "Cena con amigos"), owner: "Alex Rivera"), Playlist(name: text("Road Trip ’26", "Viaje en coche ’26"), owner: "Alex Rivera"),
        Playlist(name: text("Vinyl Only", "Solo vinilos"), owner: "Alex Rivera"), Playlist(name: text("Favorite Songs", "Canciones favoritas"), owner: "Alex Rivera"),
    ]

    struct Mix {
        var name: String
        var badge: String
        var detail: String
    }

    nonisolated static let mixNames = [
        Mix(name: text("After Dark", "De noche"), badge: text("Made for You", "Hecho para ti"), detail: "Night Tram, The Tin Comets, Quiet Machinery, Kobo Lane"),
        Mix(name: text("Easy Morning", "Mañana tranquila"), badge: text("Made for You", "Hecho para ti"), detail: "Cassia Bloom, Southbound Herons, Olga Fern"),
        Mix(name: text("Keep Moving", "No pares"), badge: text("Updated Playlist", "Playlist actualizada"), detail: "Papaya Motel, Mara Velloso, Kobo Lane"),
        Mix(name: text("Slow Focus", "Concentración"), badge: text("Made for You", "Hecho para ti"), detail: "Quiet Machinery, Halden Ström"),
        Mix(name: text("Guitars, Loud", "Guitarras"), badge: text("Updated Playlist", "Playlist actualizada"), detail: "Static Orchard, Velvet Cartographers, The Tin Comets"),
        Mix(name: text("Best of 2026", "Lo mejor de 2026"), badge: text("Playlist", "Playlist"), detail: text("The year in songs that never happened.", "El año en canciones que nunca pasaron.")),
    ]

    // MARK: Letra

    private nonisolated static let verses: [[String]] = isSpanish ? [
        ["Salimos de la ciudad con las ventanillas bajadas", "contando cada luz que tiembla sobre el agua", "Dijiste que el cielo era tiempo prestado", "y yo guardé la parte del silencio"],
        ["Satélites lentos, girando sobre el tejado", "llevadme más alto, no me dejéis a un lado", "y si a la noche se le acaba el camino", "seguiremos el brillo"],
        ["La radio perdía una voz conocida", "Dibujaste la luna en el cristal con el dedo", "Nadie nos espera, nadie pregunta la hora", "y el mapa se quedó en casa"],
    ] : [
        ["We left the city with the windows down", "counting every light along the sound", "You said the sky was only borrowed time", "I said the quiet part was mine"],
        ["Slow satellites, turning over town", "carry me higher, never set me down", "and if the night runs out of road", "we’ll follow the glow"],
        ["The radio was losing someone’s voice", "You drew the moon in window steam", "Nobody’s waiting, nobody asks the hour", "we left the map at home"],
    ]

    /// Letra sincronizada por palabras, tan larga como la canción. `nil` si no se está enseñando el escaparate.
    nonisolated static func lyrics(duration: Int) -> String? {
        guard isOn else { return nil }
        return lyricsTTML(duration: duration)
    }

    nonisolated static func lyricsTTML(duration: Int) -> String {
        func time(_ ms: Int) -> String { String(format: "%d:%02d.%03d", ms / 60_000, ms / 1000 % 60, ms % 1000) }
        let order = [0, 1, 2, 1], lineLength = 4200
        var sections = "", start = 8000, stanza = 0
        while start + lineLength * 4 < duration - 4000 {
            var lines = ""
            for line in verses[order[stanza % order.count]] {
                let words = line.split(separator: " "), letters = words.reduce(0) { $0 + $1.count + 1 }
                var position = start
                let spans = words.map { word in
                    let length = (lineLength - 500) * (word.count + 1) / letters
                    defer { position += length }
                    return "<span begin=\"\(time(position))\" end=\"\(time(position + length - 20))\">\(word)</span>"
                }
                lines += "<p begin=\"\(time(start))\" end=\"\(time(start + lineLength - 300))\" ttm:agent=\"v1\">\(spans.joined(separator: " "))</p>"
                start += lineLength
            }
            sections += "<div>\(lines)</div>"
            stanza += 1
        }
        return """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" \
        xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" xml:lang="\(isSpanish ? "es" : "en")">\
        <head><metadata><ttm:agent type="person" xml:id="v1"/>\
        <iTunesMetadata><songwriters><songwriter>The Tin Comets</songwriter></songwriters></iTunesMetadata></metadata></head>\
        <body>\(sections)</body></tt>
        """
    }
}
