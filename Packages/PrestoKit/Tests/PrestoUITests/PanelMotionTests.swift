import CoreGraphics
import Testing
@testable import PrestoUI

/// Al abrir un panel caben más filas y al cerrarlo sobran: se mueven con las demás.
struct PanelMotionTests {
    /// Una rejilla de dos por dos, con sus textos, que pasa de carátulas de 184 a otras de 128.
    private let grid = Siblings(pairs: [0, 1].flatMap { row in
        [0, 1].flatMap { column -> [(Siblings.Frame, Siblings.Frame)] in
            let (x, y) = (CGFloat(column), CGFloat(row))
            return [
                ((CGPoint(x: 34 + x * 208, y: y * 246), CGSize(width: 184, height: 184)), (CGPoint(x: 34 + x * 154, y: y * 190), CGSize(width: 128, height: 128))),
                ((CGPoint(x: 34 + x * 208, y: 190 + y * 246), CGSize(width: 90, height: 30)), (CGPoint(x: 34 + x * 154, y: 134 + y * 190), CGSize(width: 90, height: 30))),
            ]
        }
    })

    @Test func aNewRowComesFromWhereItWouldHaveBeen() throws {
        let artwork = try #require(grid.guess(CGPoint(x: 188, y: 380), CGSize(width: 128, height: 128), isBack: true))
        #expect(artwork.position == CGPoint(x: 242, y: 492) && artwork.scale == 184.0 / 128)
        let text = try #require(grid.guess(CGPoint(x: 34, y: 514), CGSize(width: 70, height: 30), isBack: true))
        #expect(text.position == CGPoint(x: 34, y: 682) && text.scale == 1)
    }

    @Test func aRowThatNoLongerFitsLeavesWithTheRest() throws {
        let artwork = try #require(grid.guess(CGPoint(x: 242, y: 492), CGSize(width: 184, height: 184), isBack: false))
        #expect(artwork.position == CGPoint(x: 188, y: 380) && artwork.scale == 128.0 / 184)
    }

    @Test func nothingAlikeIsNotGuessed() {
        #expect(grid.guess(.zero, CGSize(width: 300, height: 12), isBack: true) == nil)
    }
}
