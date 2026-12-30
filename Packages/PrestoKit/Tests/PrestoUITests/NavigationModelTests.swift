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
