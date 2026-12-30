import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
struct MiniPlayerModelTests {
    @Test func releases() {
        weak var weakModel: MiniPlayerModel?
        do { let m = MiniPlayerModel(player: PlayerBarModel()); weakModel = m; m.close() }
        #expect(weakModel == nil)
    }
}
