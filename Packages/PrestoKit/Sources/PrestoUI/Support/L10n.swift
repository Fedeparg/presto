import Foundation

/// Textos de la interfaz. Las traducciones están en `Resources/<idioma>.lproj`.
enum L10n: String, CaseIterable {
    case search = "section.search"
    case home = "section.home"
    case browse = "section.browse"
    case radio = "section.radio"
    case library = "section.library"
    case recentlyAdded = "section.recentlyAdded"
    case artists = "section.artists"
    case albums = "section.albums"
    case songs = "section.songs"
    case playlists = "section.playlists"
    case allPlaylists = "section.allPlaylists"
    case pins = "section.pins"
    case musicVideos = "section.musicVideos"
    case madeForYou = "section.madeForYou"
    case account = "account.unnamed"
    case opensSettings = "account.opensSettings"

    case back = "navigation.back"
    case forward = "navigation.forward"
    case navigationMenu = "navigation.menu"
    case controlsMenu = "controls.menu"

    case play = "action.play"
    case pause = "action.pause"
    case shuffle = "action.shuffle"
    case repeatMode = "action.repeat"
    case previous = "action.previous"
    case next = "action.next"
    case libraryMix = "action.libraryMix"
    case libraryMixHelp = "action.libraryMix.help"
    case more = "action.more"
    case lyrics = "action.lyrics"
    case queue = "action.queue"
    case output = "action.output"
    case volume = "action.volume"
    case volumeUp = "action.volumeUp"
    case volumeDown = "action.volumeDown"
    case volumeMaximum = "action.volumeMaximum"
    case volumeMinimum = "action.volumeMinimum"
    case playNext = "action.playNext"
    case playLast = "action.playLast"
    case addToFavorites = "action.addToFavorites"
    case removeFromFavorites = "action.removeFromFavorites"
    case goToArtist = "action.goToArtist"
    case goToItsArtist = "menu.goToArtist"
    case goToAlbum = "menu.goToAlbum"
    case showAlbumInLibrary = "menu.showAlbumInLibrary"
    case showInAppleMusic = "menu.showInAppleMusic"
    case share = "menu.share"
    case shareSong = "menu.share.song"
    case shareAlbum = "menu.share.album"
    case sharePlaylist = "menu.share.playlist"
    case shareArtist = "menu.share.artist"
    case shareStation = "menu.share.station"
    case shareVideo = "menu.share.video"
    case shareWith = "menu.shareWith"
    case copyLink = "menu.copyLink"
    case songMenu = "menu.song"
    case playNamed = "action.playNamed"
    case retry = "action.retry"
    case openPrestoSettings = "action.openPrestoSettings"
    case openSystemSettings = "action.openSystemSettings"
    case openMusic = "action.openMusic"
    case scrollLeft = "action.scrollLeft"
    case scrollRight = "action.scrollRight"

    case columnTitle = "column.title"
    case columnArtist = "column.artist"
    case columnAlbum = "column.album"
    case columnTime = "column.time"
    case columnGenre = "column.genre"
    case columnFavorite = "column.favorite"
    case columnPlays = "column.plays"

    case history = "queue.history"
    /// Lleva el nombre del álbum o playlist.
    case queueFrom = "queue.from"
    case queueEmpty = "queue.empty"
    case clearQueue = "queue.clear"
    case removeFromQueue = "queue.remove"
    case autoplay = "queue.autoplay"
    case autoplayNote = "queue.autoplayNote"
    case moveUp = "queue.moveUp"
    case moveDown = "queue.moveDown"
    case artworkOf = "artwork.of"

    case lyricsUnavailable = "lyrics.unavailable"
    case lyricsFailed = "lyrics.failed"
    /// Lleva los nombres de quienes la escribieron.
    case writtenBy = "lyrics.writtenBy"
    case fullScreenLyrics = "lyrics.fullScreen"
    case closeFullScreen = "lyrics.closeFullScreen"
    case lyricsExtras = "lyrics.extras"
    case showTranslation = "lyrics.showTranslation"
    case showPronunciation = "lyrics.showPronunciation"

    /// Lo que solo dice VoiceOver.
    case on = "accessibility.on"
    case off = "accessibility.off"
    case repeatAll = "accessibility.repeatAll"
    case repeatOne = "accessibility.repeatOne"
    /// «3 de 12». Lleva dónde se está y el total: el puesto de una canción, o el tiempo transcurrido.
    case positionOf = "accessibility.positionOf"

    case loading = "status.loading"
    case loadFailed = "status.loadFailed"
    case showingSaved = "status.showingSaved"
    /// Rejilla sin nada dentro.
    case emptyPage = "status.empty"
    case updating = "status.updating"
    case explicit = "status.explicit"
    /// One of the most played songs of its album.
    case isPopular = "status.popular"
    case playbackPosition = "status.playbackPosition"
    case playing = "status.playing"
    case paused = "status.paused"
    case live = "status.live"
    case isFavorite = "status.favorite"
    case addedToFavorites = "status.addedToFavorites"
    case removedFromFavorites = "status.removedFromFavorites"
    case unavailable = "status.unavailable"
    case inLibrary = "status.inLibrary"

    case songAlbumNotFound = "notice.albumNotFound"
    case songArtistNotFound = "notice.artistNotFound"
    case addToLibrary = "menu.addToLibrary"
    case removeFromLibrary = "menu.removeFromLibrary"
    case addToPlaylist = "menu.addToPlaylist"
    case newPlaylist = "menu.newPlaylist"
    case removeFromPlaylist = "menu.removeFromPlaylist"
    case renamePlaylist = "menu.renamePlaylist"
    case deletePlaylist = "menu.deletePlaylist"
    case playlistName = "dialog.playlistName"
    case newPlaylistTitle = "dialog.newPlaylist"
    case renameTitle = "dialog.rename.title"
    case create = "dialog.create"
    case rename = "dialog.rename"
    case delete = "dialog.delete"
    case cancel = "dialog.cancel"
    case confirmRemove = "dialog.confirmRemove"
    case confirmDeletePlaylist = "dialog.confirmDeletePlaylist"

    case miniPlayer = "miniPlayer.title"
    case switchToMiniPlayer = "miniPlayer.switchTo"
    case switchFromMiniPlayer = "miniPlayer.switchFrom"
    case miniPlayerOnTop = "miniPlayer.onTop"
    case showLargeArtwork = "miniPlayer.showArtwork"
    case hideLargeArtwork = "miniPlayer.hideArtwork"
    case notPlaying = "miniPlayer.notPlaying"

    case debugPanel = "debug.panel"
    case debugSample = "debug.sample"

    case reload = "menu.reload"
    case increaseTextSize = "menu.increaseTextSize"
    case decreaseTextSize = "menu.decreaseTextSize"
    case actualTextSize = "menu.actualTextSize"
    /// Lleva el tamaño, en tanto por ciento.
    case textSizeAnnouncement = "accessibility.textSize"
    case seekForward = "menu.seekForward"
    case seekBackward = "menu.seekBackward"
    case goToLine = "accessibility.goToLine"
    case currentLine = "accessibility.currentLine"
    case debugApp = "debug.app"
    case debugAudio = "debug.audio"
    case debugTotal = "debug.total"
    case debugNoSamples = "debug.noSamples"
    case debugFailures = "debug.failures"

    case searchPrompt = "search.prompt"
    case searchClear = "search.clear"
    case searchSuggestions = "search.suggestions"
    case searchSuggestionsFailed = "search.suggestionsFailed"
    /// Cómo se llama el selector de ámbito para VoiceOver.
    case searchScope = "search.scope"
    case searchYourLibrary = "search.yourLibrary"
    case searchLibraryPrompt = "search.libraryPrompt"
    /// Llevan cuántos resultados hay.
    case searchCount = "search.count"
    case searchCountOrMore = "search.countOrMore"
    case searchCatalog = "search.catalog"
    case searchSeeAll = "search.seeAll"
    case searchFailed = "search.failed"
    /// Lleva lo buscado.
    case searchNoResults = "search.noResults"
    case searchNoResultsHint = "search.noResultsHint"
    case searchRecent = "search.recent"
    case searchRecentClear = "search.recent.clear"
    case searchRecentClearTitle = "search.recent.clear.title"
    case searchRecentClearMessage = "search.recent.clear.message"
    case searchRecentClearConfirm = "search.recent.clear.confirm"
    case kindArtist = "kind.artist"
    case kindStation = "kind.station"

    /// Nombre de la ventana de vídeo.
    case video = "video.window"
    case videoStaysOnTop = "video.staysOnTop"
    case videoFullScreen = "video.fullScreen"
    case videoExitFullScreen = "video.exitFullScreen"
    case videoFailed = "video.failed"
    case openInMusic = "video.openInMusic"

    // Ajustes.
    case settingsText = "settings.text"
    case settingsTextSize = "settings.textSize"
    case settingsTextShortcuts = "settings.textSize.shortcuts"
    case settingsArtwork = "settings.artwork"
    case animatedArtwork = "settings.artwork.animated"
    case animatedArtworkFooter = "settings.artwork.footer"
    case libraryEditing = "settings.library.editing"
    case libraryEditingFooter = "settings.library.footer"
    case settingsWindows = "settings.windows"
    case videoOnTop = "settings.windows.videoOnTop"
    /// Lleva el nombre de la variable.
    case lockedByVariable = "settings.lock.variable"
    case lockedUnattended = "settings.lock.unattended"
    case accountFooter = "settings.account.footer"
    case noAccount = "settings.account.none"
    case noAccountFooter = "settings.account.none.footer"
    case signedOut = "settings.account.signedOut"
    case signedOutFooter = "settings.account.signedOut.footer"
    case signIn = "settings.account.signIn"
    case signOut = "settings.account.signOut"
    case confirmSignOut = "settings.account.signOut.confirm"
    case signOutTitle = "settings.account.signOut.title"
    case signOutMessage = "settings.account.signOut.message"

    // La primera ejecución.
    case firstRunContinue = "firstRun.continue"
    case firstRunCheckAgain = "firstRun.checkAgain"
    case firstRunConnecting = "firstRun.connecting"
    case firstRunWelcomeTitle = "firstRun.welcome.title"
    case firstRunWelcomeMessage = "firstRun.welcome.message"
    case firstRunDeniedTitle = "firstRun.denied.title"
    case firstRunDeniedMessage = "firstRun.denied.message"
    case firstRunRestrictedTitle = "firstRun.restricted.title"
    case firstRunRestrictedMessage = "firstRun.restricted.message"
    case firstRunSignedOutMessage = "firstRun.signedOut.message"
    case firstRunNoSessionTitle = "firstRun.noSession.title"
    case firstRunNoSessionMessage = "firstRun.noSession.message"
    case firstRunPrivacyTitle = "firstRun.privacy.title"
    case firstRunPrivacyMessage = "firstRun.privacy.message"
    case firstRunOfflineTitle = "firstRun.offline.title"
    case firstRunOfflineMessage = "firstRun.offline.message"
    case firstRunUnavailableTitle = "firstRun.unavailable.title"
    case firstRunUnavailableMessage = "firstRun.unavailable.message"
    case firstRunNoSubscriptionTitle = "firstRun.noSubscription.title"
    case firstRunNoSubscriptionMessage = "firstRun.noSubscription.message"
    case firstRunNoSubscriptionNoStoreMessage = "firstRun.noSubscription.noStoreMessage"
    case librarySyncing = "librarySync.title"
    /// Lleva qué se está leyendo, cuánto va y cuánto hay.
    case librarySyncDetail = "librarySync.detail"
    case librarySyncPaused = "librarySync.paused"

    // Menús y Dock, con los nombres de Música.
    case repeatChoiceOff = "menu.repeat.off"
    case repeatChoiceAll = "menu.repeat.all"
    case repeatChoiceOne = "menu.repeat.one"
    case goToCurrentSong = "menu.goToCurrentSong"
    case nowPlayingMenu = "menu.nowPlayingSong"
    case newMenu = "menu.new"
    case playlistFromSelection = "menu.playlistFromSelection"
    case nowPlaying = "dock.nowPlaying"
    case openInNewWindow = "nowPlaying.newWindow"

    // La barra de menús, como la de Música.
    case showArtistInLibrary = "menu.showArtistInLibrary"
    case showInPlaylist = "menu.showInPlaylist"
    /// Lleva el nombre de la playlist. Solo lo dice VoiceOver.
    case showInNamedPlaylist = "menu.showInNamedPlaylist"
    case newPlaylistItem = "menu.newPlaylistItem"
    case stop = "menu.stop"
    case nextTrack = "menu.nextTrack"
    case previousTrack = "menu.previousTrack"
    case shuffleOn = "menu.shuffle.on"
    case showQueue = "menu.showQueue"
    case hideQueue = "menu.hideQueue"
    case showLyrics = "menu.showLyrics"
    case hideLyrics = "menu.hideLyrics"
    case accountMenu = "menu.account"
    case accountSettings = "menu.accountSettings"
    case prestoHelp = "menu.help"
    case keyboardShortcuts = "menu.keyboardShortcuts"

    // Ajustes: fundido entre canciones.
    case settingsPlayback = "settings.playback"
    case crossfade = "settings.playback.crossfade"
    case crossfadeDuration = "settings.playback.crossfade.duration"
    case crossfadeFooter = "settings.playback.crossfade.footer"

    // Varias canciones elegidas a la vez.
    case selectionOne = "selection.one"
    /// Lleva cuántas.
    case selectionMany = "selection.many"
    case selectionNone = "selection.none"
    /// Lo que VoiceOver ofrece en cada fila en vez del ⌘clic.
    case selectionAdd = "selection.add"
    case selectionRemove = "selection.remove"
    /// Lleva cuántas.
    case confirmRemoveSeveral = "selection.confirmRemove"

    // «Obtener información».
    case getInfo = "info.get"
    case infoDone = "info.done"
    case infoLinkCopied = "info.linkCopied"
    case infoKind = "info.kind"
    case infoSong = "info.kind.song"
    case infoMusicVideo = "info.kind.musicVideo"
    case infoAlbum = "info.kind.album"
    case infoSingle = "info.kind.single"
    case infoCompilation = "info.kind.compilation"
    case infoPlaylist = "info.kind.playlist"
    case infoCurator = "info.curator"
    case infoTrack = "info.track"
    case infoDisc = "info.disc"
    case infoDuration = "info.duration"
    case infoGenre = "info.genre"
    case infoReleased = "info.released"
    case infoRating = "info.rating"
    case infoAudio = "info.audio"
    case infoAtmos = "info.audio.atmos"
    case infoSpatial = "info.audio.spatial"
    case infoLossless = "info.audio.lossless"
    case infoHiResLossless = "info.audio.hiResLossless"
    case infoAdded = "info.added"
    case infoModified = "info.modified"
    case infoRelease = "info.release"
    case infoLabel = "info.label"
    case infoCopyright = "info.copyright"
    case infoUPC = "info.upc"
    case infoAppleMusic = "info.appleMusic"
    case infoLink = "info.link"
    case infoYes = "info.yes"
    case infoNo = "info.no"

    // Barra lateral: fijados, carpetas y arrastrar.
    case pinSong = "menu.pin.song"
    case pinAlbum = "menu.pin.album"
    case pinPlaylist = "menu.pin.playlist"
    case pinArtist = "menu.pin.artist"
    case pinVideo = "menu.pin.video"
    case unpinSong = "menu.unpin.song"
    case unpinAlbum = "menu.unpin.album"
    case unpinPlaylist = "menu.unpin.playlist"
    case unpinArtist = "menu.unpin.artist"
    case unpinVideo = "menu.unpin.video"
    case moveToFolder = "menu.moveToFolder"
    /// Con su nombre, donde no puede haber un submenú.
    case moveToNamedFolder = "menu.moveToNamedFolder"
    case newFolder = "menu.newFolder"
    case newFolderInside = "menu.newFolderInside"
    case outOfFolder = "menu.outOfFolder"
    case deleteFolder = "menu.deleteFolder"
    case folderNotEmpty = "menu.folderNotEmpty"
    case newPlaylistFolder = "menu.newPlaylistFolder"
    case sidebarItem = "menu.sidebarItem"
    case newFolderTitle = "dialog.newFolderTitle"
    case renameFolderTitle = "dialog.renameFolderTitle"
    case folderName = "dialog.folderName"
    case confirmDeleteFolder = "dialog.confirmDeleteFolder"
    case draggedSongs = "drag.songs"

    // «Sugerir menos».
    case suggestLess = "action.suggestLess"
    case undoSuggestLess = "action.undoSuggestLess"
    case isSuggestedLess = "status.suggestedLess"
    /// Lo que VoiceOver dice cuando Apple lo acepta.
    case suggestLessOn = "status.suggestLessOn"
    case suggestLessOff = "status.suggestLessOff"

    // Emisoras.
    case createStation = "action.createStation"
    /// Lleva su nombre: «Emisora de …». Solo lo dice VoiceOver.
    case stationPlaying = "status.stationPlaying"

    // Créditos de una canción, en «Obtener información».
    case infoComposer = "info.composer"
    case credits = "info.credits"
    case creditsPerformers = "info.credits.performers"
    case creditsWriters = "info.credits.writers"
    case creditsProduction = "info.credits.production"
    case creditsEmpty = "info.credits.empty"

    // Lo que se le dice a VoiceOver al cumplirse una orden.
    case addedToLibrary = "status.addedToLibrary"
    case removedFromLibrary = "status.removedFromLibrary"
    case addedToPlaylist = "status.addedToPlaylist"
    case removedFromPlaylist = "status.removedFromPlaylist"
    case playlistCreated = "status.playlistCreated"
    case playlistRenamed = "status.playlistRenamed"
    case pinned = "status.pinned"
    case unpinned = "status.unpinned"
    case folderCreated = "status.folderCreated"
    case folderRenamed = "status.folderRenamed"
    case folderDeleted = "status.folderDeleted"
    case moved = "status.moved"
    case queuedNext = "status.queuedNext"
    case queuedLast = "status.queuedLast"
    case queuedSeveralNext = "status.queuedSeveralNext"
    case queuedSeveralLast = "status.queuedSeveralLast"
    case queuePosition = "status.queuePosition"
    case removedFromQueue = "status.removedFromQueue"
    case queueCleared = "status.queueCleared"

    // Fase 9: artistas.
    /// La primera fila de Artistas, y la página que abre.
    case allArtists = "artists.all"

    // Páginas de álbum, de playlist y listas de la biblioteca: ordenar, buscar y lo que falta.
    case sortBy = "list.sortBy"
    case sortAscending = "list.ascending"
    case sortDescending = "list.descending"
    case sortPlaylistOrder = "list.playlistOrder"
    case sortName = "list.name"
    /// Lleva el criterio y el sentido.
    case findInPage = "list.find"
    /// Lleva el nombre de la sección.
    case findIn = "list.findIn"
    case findInAlbum = "list.findInAlbum"
    case findInPlaylist = "list.findInPlaylist"
    /// Lleva cuántas hay.
    case findResults = "list.results"
    case descriptionShowAll = "detail.showAll"
    /// Lleva el número del disco.
    case discNumber = "detail.disc"
    case trackNumber = "detail.trackNumber"
    case emptySongs = "status.emptySongs"
    case emptyAlbums = "status.emptyAlbums"
    case emptyArtists = "status.emptyArtists"
    case emptyPlaylist = "status.emptyPlaylist"
    case emptyPlaylistHint = "status.emptyPlaylistHint"
    case emptyLibraryHint = "status.emptyLibraryHint"

    // Reproductor, cola y minirreproductor de la fase 9.
    case volumeHint = "player.volume.hint"
    case alreadyPlayed = "queue.alreadyPlayed"

    // Conciertos: Ajustes y la página de cada uno.
    case settingsConcerts = "settings.concerts"
    case concertsUseLocation = "settings.concerts.useLocation"
    case concertsCity = "settings.concerts.city"
    case concertsCityPrompt = "settings.concerts.city.prompt"
    case concertsCityHint = "settings.concerts.city.hint"
    case concertsChooseCity = "settings.concerts.city.choose"
    case concertsForgetCity = "settings.concerts.city.forget"
    case concertsCityOne = "settings.concerts.city.one"
    case concertsCityMany = "settings.concerts.city.many"
    case concertsCityNotFound = "settings.concerts.city.notFound"
    case concertsCityFailed = "settings.concerts.city.failed"
    case concertsFooter = "settings.concerts.footer"
    case locationInUse = "settings.concerts.inUse"
    case locationInUsePlace = "settings.concerts.inUse.place"
    case locationOverCity = "settings.concerts.overCity"
    case locationOverCityPlace = "settings.concerts.overCity.place"
    case locationPlace = "settings.concerts.place"
    case locationUnnamed = "settings.concerts.place.unnamed"
    case locationLooking = "settings.concerts.looking"
    case locationFailed = "settings.concerts.failed"
    case locationFailedCity = "settings.concerts.failed.city"
    case locationUndecided = "settings.concerts.undecided"
    case locationUndecidedCity = "settings.concerts.undecided.city"
    case locationDenied = "settings.concerts.denied"
    case locationDeniedCity = "settings.concerts.denied.city"
    case allowLocation = "settings.concerts.allow"
    case concertDate = "concert.date"
    case concertPlace = "concert.place"
    case concertTickets = "concert.tickets"
    case concertTicketsHint = "concert.tickets.hint"
    case opensInBrowser = "concert.browser"
    case concertWebPage = "concert.webPage"
    case concertSource = "concert.source"
    case concertIsPast = "concert.past"

    case updateWindow = "updates.window"
    case checkForUpdates = "updates.menu"
    case updateChecking = "updates.checking"
    case updateNone = "updates.none"
    case updateInstalled = "updates.installed"
    case updateAvailable = "updates.available"
    case updateAvailableDetail = "updates.available.detail"
    case updateNotes = "updates.notes"
    case updatePermission = "updates.permission"
    case updateCutsMusic = "updates.cutsMusic"
    case updateSkip = "updates.skip"
    case updateWhenQuitting = "updates.whenQuitting"
    case updateNow = "updates.now"
    case updatePreparing = "updates.preparing"
    case updateReady = "updates.ready"
    case updateReadyDetail = "updates.ready.detail"
    case updateForget = "updates.forget"
    case updateReopen = "updates.reopen"
    case updateClose = "updates.close"
    case updateFailed = "updates.failed"
    case updateStillInstalled = "updates.failed.installed"
    case updateDownloadPage = "updates.downloadPage"
    case updateDevelopment = "updates.development"
    case updateNoKey = "updates.noKey"
    case updateUnavailableDetail = "updates.unavailable.detail"
    case updateOpensWindow = "updates.opensWindow"
    case settingsUpdates = "settings.updates"
    case updateAutomatic = "settings.updates.automatic"
    case updateAutomaticFooter = "settings.updates.footer"

    /// Paquete con las traducciones de todos los idiomas.
    static var bundle: Bundle { .module }

    /// Traducción del idioma preferido del usuario. Se elige aquí y no se deja al sistema
    /// porque este solo ofrece los idiomas que declare la app, y un ejecutable suelto
    /// como UIPreview no declara ninguno.
    private static let localized: Bundle = {
        let language = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: Locale.preferredLanguages).first
        return language.flatMap { bundle.path(forResource: $0, ofType: "lproj") }.flatMap(Bundle.init(path:)) ?? bundle
    }()

    var text: String { Self.localized.localizedString(forKey: rawValue, value: nil, table: nil) }

    static let language = localized.bundleURL.pathExtension == "lproj" ? localized.bundleURL.deletingPathExtension().lastPathComponent : "en"
    /// Para las cifras, las fechas y las duraciones.
    static let locale = TextLocale.locale(for: language)

    /// «50 %» o «50%», según el idioma de los textos.
    static func percent(_ fraction: Double) -> String { fraction.formatted(.percent.precision(.fractionLength(0)).locale(locale)) }

    /// Textos con un hueco (`%@`).
    func text(_ argument: String) -> String { String(format: text, argument) }

    /// Textos con dos huecos (`%1$@`, `%2$@`).
    func text(_ first: String, _ second: String) -> String { String(format: text, first, second) }
}

/// Cómo se escriben las cifras, las fechas y las duraciones que van dentro de los textos.
public enum TextLocale {
    /// El idioma de los textos, con la región del usuario si es también el suyo: en inglés y en España, «1.240
    /// songs». En otro idioma, su región no dice nada de este. Una sola regla para toda la app: con dos, la misma
    /// cantidad salía de dos maneras.
    public static func locale(for language: String, current: Locale = .current) -> Locale {
        current.language.languageCode?.identifier == language ? current : Locale(identifier: language)
    }
}
