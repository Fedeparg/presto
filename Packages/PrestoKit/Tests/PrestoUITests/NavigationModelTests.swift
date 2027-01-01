import Observation
import Testing
@testable import PrestoUI

@MainActor
struct NavigationModelTests {
    private let album = Route.album(id: "1", library: false)
    private let artist = Route.artist(id: "2", library: false)

    @Test func startsAtTheSectionWithNoHistory() {
        let navigation = NavigationModel(section: .radio)
        #expect(navigation.current.route == .radio)
        #expect(navigation.section == .radio)
        #expect(!navigation.canGoBack)
        #expect(!navigation.canGoForward)
        #expect(!navigation.goBack())
        #expect(!navigation.goForward())
    }

    @Test func goesBackAndForwardToTheSameEntries() {
        let navigation = NavigationModel()
        let home = navigation.current
        navigation.open(album)
        let albumEntry = navigation.current
        navigation.open(artist)
        #expect(navigation.goBack())
        #expect(navigation.current == albumEntry)
        #expect(navigation.goBack())
        #expect(navigation.current == home)
        #expect(!navigation.canGoBack)
        #expect(navigation.goForward())
        #expect(navigation.current == albumEntry)
        #expect(navigation.canGoForward)
    }

    @Test func openingDiscardsForwardHistory() {
        let navigation = NavigationModel()
        navigation.open(album)
        navigation.goBack()
        navigation.open(artist)
        #expect(!navigation.canGoForward)
        #expect(navigation.entries.map(\.route) == [.home, artist])
    }

    @Test func openingTheCurrentRouteDoesNothing() {
        let navigation = NavigationModel()
        navigation.open(album)
        #expect(!navigation.open(album))
        #expect(navigation.entries.count == 2)
    }

    @Test func revisitingARouteCreatesADifferentEntry() {
        let navigation = NavigationModel()
        navigation.open(album)
        navigation.open(artist)
        navigation.open(album)
        #expect(Set(navigation.entries.map(\.id)).count == 4)
    }

    @Test func selectingASectionResetsTheStack() {
        let navigation = NavigationModel()
        navigation.open(album)
        #expect(navigation.section == .home)
        #expect(navigation.select(section: .libraryAlbums))
        #expect(navigation.entries.map(\.route) == [.libraryAlbums])
        #expect(!navigation.canGoBack)
    }

    /// SwiftUI puede ponerse al día en mitad del cambio: entonces se pide la página actual con la pila a medias.
    @Test(arguments: [false, true]) func theCurrentEntryExistsDuringTheWholeChange(restarts: Bool) {
        let model = NavigationModel(section: .home)
        model.open(.search)
        model.open(.libraryAlbums)
        var seen: [Int] = []
        @MainActor func watch<Value>(_ path: KeyPath<NavigationModel, Value>) {
            withObservationTracking { _ = model[keyPath: path] } onChange: {
                MainActor.assumeIsolated { seen.append(model.entries.indices.contains(model.index) ? 1 : 0) }
            }
        }
        watch(\.entries)
        watch(\.index)
        if restarts { model.restart(section: .librarySongs) } else { model.select(section: .librarySongs) }
        #expect(seen == [1, 1])
        #expect(model.current.route == .librarySongs)
    }

    @Test func selectingTheSameSectionReturnsToItsRoot() {
        let navigation = NavigationModel()
        #expect(!navigation.select(section: .home))
        navigation.open(album)
        #expect(navigation.select(section: .home))
        #expect(navigation.current.route == .home)
        #expect(!navigation.canGoBack)
    }

    @Test func historyIsBoundedAndKeepsTheSection() {
        let navigation = NavigationModel()
        for index in 0..<250 { navigation.open(.album(id: "\(index)", library: false)) }
        #expect(navigation.entries.count == NavigationModel.maximumEntries)
        #expect(navigation.section == .home)
        #expect(navigation.current.route == .album(id: "249", library: false))
    }
}
