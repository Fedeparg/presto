import Observation
import Synchronization
import Testing
@testable import PrestoUI

@MainActor
@Suite("Marcas de favoritos")
struct FavoriteMarksTests {
    @Test func cancionesYArtistasNoSeConfunden() {
        let marks = FavoriteMarks()
        marks.set(track: "7", true)
        #expect(marks.isFavorite(track: "7") && !marks.isFavorite(artist: "7"))
        marks.set(artist: "8", true)
        marks.set(track: "7", false)
        #expect(!marks.isFavorite(track: "7") && marks.isFavorite(artist: "8") && !marks.isFavorite(track: "8"))
        marks.removeAll()
        #expect(!marks.isFavorite(artist: "8"))
    }

    @Test func soloSeEnteraQuienCambia() {
        let marks = FavoriteMarks()
        let changes = Mutex(0)
        withObservationTracking { _ = marks.isFavorite(track: "1") } onChange: { changes.withLock { $0 += 1 } }
        // Poner lo que ya había no repinta.
        marks.set(track: "1", false)
        #expect(changes.withLock { $0 } == 0)
        marks.set(track: "1", true)
        #expect(changes.withLock { $0 } == 1)
    }
}
