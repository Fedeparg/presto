import Foundation

/// Un dato del panel de información: su nombre y su valor, ya escritos.
struct InfoField: Hashable, Identifiable {
    enum Key: Hashable, CaseIterable {
        case kind, artist, composer, curator, album, track, disc, trackCount, duration, genre, released, rating, audio
        case inLibrary, favorite, added, modified
        case albumReleased, label, copyright, upc
        case link
    }

    let key: Key
    let label: String
    let value: String
    /// Lo que se oye, si leído tal cual se entendería otra cosa.
    var spoken: String?
    var id: Key { key }
}

/// Un grupo de datos, con su título si lo tiene.
struct InfoSection: Hashable, Identifiable {
    enum Kind: Hashable { case details, library, release, link }

    let kind: Kind
    let title: String?
    let fields: [InfoField]
    var id: Kind { kind }
}

/// Qué se enseña de algo, y cómo se escribe. Lo que no se sabe no sale: ni la fila ni el grupo.
enum InfoFields {
    static func sections(for info: ItemInfo, locale: Locale = L10n.locale, timeZone: TimeZone = .current) -> [InfoSection] {
        var details: [InfoField] = [], library: [InfoField] = [], release: [InfoField] = [], link: [InfoField] = []
        func add(_ key: InfoField.Key, _ label: L10n, _ value: String?, spoken: String? = nil, to fields: inout [InfoField]) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
            fields.append(InfoField(key: key, label: label.text, value: value, spoken: spoken))
        }

        add(.kind, .infoKind, kind(of: info).text, to: &details)
        if info.kind == .playlist {
            add(.curator, .infoCurator, info.artist, to: &details)
        } else {
            add(.artist, .columnArtist, info.artist, to: &details)
        }
        let isTrack = info.kind == .song || info.kind == .musicVideo
        if isTrack {
            add(.composer, .infoComposer, info.composer, to: &details)
            add(.album, .columnAlbum, info.album, to: &details)
            add(.track, .infoTrack, position(info.trackNumber, of: info.trackCount, locale: locale), to: &details)
            add(.disc, .infoDisc, info.discNumber.flatMap { $0 > 0 ? number($0, locale) : nil }, to: &details)
        } else {
            add(.trackCount, .songs, info.trackCount.flatMap { $0 > 0 ? number($0, locale) : nil }, to: &details)
        }
        let duration = info.durationMs.flatMap { $0 > 0 ? $0 : nil }
        // «4:07» se leería como una hora.
        add(.duration, .infoDuration, duration.map(DurationText.format(milliseconds:)), spoken: duration.map(TrackSpeech.spoken(milliseconds:)), to: &details)
        add(.genre, .infoGenre, info.genre, to: &details)
        add(.released, .infoReleased, info.releaseDate.flatMap { releaseDate($0, locale: locale) }, to: &details)
        // Solo si lo es: de lo que no lleva la marca no se sabe si es apto o si nadie lo ha clasificado.
        add(.rating, .infoRating, info.isExplicit ? L10n.explicit.text : nil, to: &details)
        add(.audio, .infoAudio, audio(info.audioTraits), to: &details)

        add(.inLibrary, .inLibrary, info.isInLibrary.map(yesNo), to: &library)
        add(.favorite, .isFavorite, info.isFavorite.map(yesNo), to: &library)
        add(.added, .infoAdded, info.dateAdded.map { date($0, locale: locale, timeZone: timeZone) }, to: &library)
        add(.modified, .infoModified, info.lastModified.map { date($0, locale: locale, timeZone: timeZone) }, to: &library)

        // Con la suya delante, la del álbum solo confundiría.
        if info.releaseDate == nil { add(.albumReleased, .infoReleased, info.albumReleaseDate.flatMap { releaseDate($0, locale: locale) }, to: &release) }
        add(.label, .infoLabel, info.recordLabel, to: &release)
        add(.copyright, .infoCopyright, info.copyright, to: &release)
        add(.upc, .infoUPC, info.upc, to: &release)

        add(.link, .infoLink, info.link?.absoluteString, to: &link)

        return [
            InfoSection(kind: .details, title: nil, fields: details),
            InfoSection(kind: .library, title: L10n.library.text, fields: library),
            InfoSection(kind: .release, title: L10n.infoRelease.text, fields: release),
            InfoSection(kind: .link, title: L10n.infoAppleMusic.text, fields: link),
        ].filter { !$0.fields.isEmpty }
    }

    static func kind(of info: ItemInfo) -> L10n {
        switch info.kind {
        case .song: .infoSong
        case .musicVideo: .infoMusicVideo
        case .album: info.isSingle ? .infoSingle : info.isCompilation ? .infoCompilation : .infoAlbum
        case .playlist: .infoPlaylist
        }
    }

    /// «3» o, si se sabe cuántas hay, «3 de 12».
    static func position(_ number: Int?, of count: Int?, locale: Locale) -> String? {
        guard let number, number > 0 else { return nil }
        guard let count, count >= number else { return self.number(number, locale) }
        return L10n.positionOf.text(self.number(number, locale), self.number(count, locale))
    }

    /// `2025-11-07` como «7 de noviembre de 2025»; `2025`, tal cual. `nil` si no es una fecha.
    static func releaseDate(_ text: String, locale: Locale) -> String? {
        if let day = try? Date(text, strategy: .iso8601.year().month().day()) {
            // Se lee en hora universal: con la del usuario podría salir el día anterior.
            return day.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale, timeZone: .gmt))
        }
        return text.count == 4 && text.allSatisfy(\.isNumber) ? text : nil
    }

    static func date(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale, timeZone: timeZone))
    }

    /// Lo mejor que tiene, con el nombre que le da Apple. `lossy-stereo` lo tiene todo y no se dice; con Dolby
    /// Atmos sobra «audio espacial», y con la alta resolución, «sin pérdida». Son nombres: van con comas, sin «y».
    static func audio(_ traits: [String]) -> String? {
        let traits = Set(traits)
        var names: [L10n] = []
        if traits.contains("atmos") { names.append(.infoAtmos) } else if traits.contains("spatial") { names.append(.infoSpatial) }
        if traits.contains("hi-res-lossless") { names.append(.infoHiResLossless) } else if traits.contains("lossless") { names.append(.infoLossless) }
        return names.isEmpty ? nil : names.map(\.text).joined(separator: ", ")
    }

    private static func yesNo(_ value: Bool) -> String { (value ? L10n.infoYes : .infoNo).text }

    private static func number(_ value: Int, _ locale: Locale) -> String { value.formatted(.number.grouping(.never).locale(locale)) }
}
