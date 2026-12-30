import Foundation
import Testing
@testable import PrestoUI

@Suite("Doble clic")
struct DoubleTapTests {
    /// Qué toques, dados en estos segundos, completan un doble clic.
    private func doubles(_ seconds: Double...) -> [Bool] {
        var detector = DoubleTapDetector()
        return seconds.map { detector.tap(on: "A", at: $0, within: 0.5) }
    }

    @Test func dosToquesSeguidosSonUnDobleClic() {
        #expect(doubles(0, 0.45) == [false, true])
    }

    @Test func dosToquesSeparadosSonDosClics() {
        // El segundo puede empezar a su vez un doble clic.
        #expect(doubles(0, 0.6, 0.8) == [false, false, true])
    }

    @Test func elTercerToqueNoRepiteElDobleClic() {
        #expect(doubles(0, 0.1, 0.2) == [false, true, false])
    }

    @Test func unClicEnOtraFilaCortaElDobleClic() {
        var detector = DoubleTapDetector()
        func taps(_ rows: String) -> [Bool] { rows.enumerated().map { detector.tap(on: $1, at: Double($0) * 0.1, within: 0.5) } }
        #expect(taps("ABA") == [false, false, false])
        detector = DoubleTapDetector()
        #expect(taps("ABB") == [false, false, true])
        detector = DoubleTapDetector()
        #expect(taps("ABAA") == [false, false, false, true])
    }

    @Test func siElRelojRetrocedeNoCuenta() {
        #expect(doubles(0, -10) == [false, false])
    }
}
