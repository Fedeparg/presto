import Foundation
import Testing
@testable import MusicAPI

/// Los conciertos, con respuestas inventadas que tienen la forma de las de verdad.
@Suite("Conciertos en la API")
struct ConcertTests {
    @Test func laFilaTraeSoloLosConciertosQueSePuedenEnseñar() throws {
        let row = try #require(APIRequest.homeConcerts(zone: "gcpv").decode(try fixture("me-home-concerts")).data.first)
        #expect(row.title == "Concerts" && row.concerts.map(\.id) == ["ce.00000001", "ce.00000002", "ce.00000003"])
        let first = row.concerts[0], venue = try #require(first.venues?.data.first)
        #expect(first.start == Date(timeIntervalSince1970: 1_799_607_600) && first.timeZone?.identifier == "Asia/Tokyo")
        #expect(first.artists?.data.first?.name == "Ana Ruiz")
        #expect(venue.name == "Sala Farola" && venue.city == "Puerto Claro" && venue.address == "Calle del Faro, 12")
        // De la sala puede no saberse nada más que el nombre, y del concierto, ni la fecha.
        #expect(row.concerts[1].venues?.data.first?.city == nil)
        #expect(row.concerts[2].start == nil && row.concerts[2].venues == nil)
    }

    @Test func sinConciertosCercaLaFilaLlegaVacía() throws {
        // Lo que contesta Apple entonces es el enlace a su web, como en Inicio sin ubicación.
        let rows = try MusicAPIDecoder.decode(Page<ConcertRow>.self, from: try fixture("me-home")).data
        #expect(try #require(rows.first { $0.title == "Concerts" }).concerts.isEmpty)
        #expect(try MusicAPIDecoder.decode(Page<Recommendation>.self, from: try fixture("me-home")).data.map(\.isConcertRow) == [false, false, true, false, false, false])
    }

    @Test func laFichaTraeLasEntradasYDeQuiénSonLosDatos() throws {
        let request = APIRequest.catalogConcert(id: "ce.00000001")
        let concert = try #require(try request.decode(try fixture("concert-detail")).data.first)
        #expect(concert.tickets.map(\.vendor) == ["Entradas Ejemplo", "Taquilla Insegura", "Archivo", nil] && concert.providers == ["Agenda Ejemplo"])
        #expect(request.path == "/v1/catalog/{storefront}/concerts/ce.00000001" && !request.requiresUserToken)
        #expect(!request.cacheKey.contains(APIParameter.zone))
    }

    @Test func soloLaFilaLlevaLaZona() {
        let request = APIRequest.homeConcerts(zone: "gcpv", timeZone: .gmt)
        #expect(request[APIParameter.zone] == "gcpv" && request["types"] == "concerts" && request["timezone"] == "+00:00")
        #expect(APIRequest.home()[APIParameter.zone] == nil && APIRequest.home()["types"]?.contains("concerts") == false)
    }
}
