import Testing
@testable import PrestoUI

@Suite("Foco de las listas de canciones")
struct ListFocusTests {
    /// Veces que se pide el foco al pasar por estas selecciones, empezando sin él.
    private func requests(_ selections: [Int?]) -> Int {
        var isFocused = false, requests = 0
        for selection in selections {
            ListFocus.follow(selection: selection, isFocused: isFocused) {
                isFocused = true
                requests += 1
            }
        }
        return requests
    }

    @Test func seleccionarLoPideUnaVezYNoLoRepite() {
        #expect(requests([0]) == 1)
        #expect(requests([0, 1, 2, nil, 2]) == 1, "pedirlo otra vez con el foco puesto lo suelta y lo recupera")
    }

    @Test func sinSelecciónNoSePide() { #expect(requests([nil, nil]) == 0) }
}
