import SwiftUI
import Testing
@testable import PrestoUI

@Suite("Las líneas que se desplazan")
struct MarqueeRunTests {
    private func run(_ length: CGFloat, room: CGFloat = 200, isAllowed: Bool = true) -> MarqueeRun { MarqueeRun(text: "a", length: length, room: room, isAllowed: isAllowed) }

    @Test("Solo se mueve lo que no cabe, y nunca con «Reducir movimiento»")
    func movesOnlyWhenNeeded() {
        #expect(run(150).distance == nil && run(200).distance == nil && run(200.3).distance == nil, "cabe, o le sobra un redondeo")
        #expect(run(300).distance == 300 + MarqueeRun.gap)
        #expect(run(300, isAllowed: false).distance == nil)
        #expect(run(300, room: 0).distance == nil, "aún sin medir")
    }

    @Test("Siempre a la misma velocidad")
    func steadySpeed() {
        #expect(run(300).duration == Double((300 + MarqueeRun.gap) / MarqueeRun.speed) && run(150).duration == 0)
    }
}
