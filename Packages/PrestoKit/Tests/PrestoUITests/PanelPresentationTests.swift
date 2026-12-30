import Testing
@testable import PrestoUI

struct PanelPresentationTests {
    /// Abierta y quieta: se pidió y la columna ya ha contestado.
    private func opened() -> PanelPresentation {
        var panel = PanelPresentation()
        panel.want(true)
        _ = panel.report(true)
        return panel
    }

    @Test func aLateAnswerDoesNotCloseAPanelJustReopened() {
        var panel = opened()
        panel.want(false)
        panel.want(true)
        let late = panel.report(false)
        #expect(late == .outdated)
        panel.insist()
        #expect(panel.isPresented)
        let settled = panel.report(true)
        #expect(settled == .nothing && panel == opened())
    }

    @Test func aLateAnswerDoesNotLeaveAClosedPanelOpen() {
        var panel = PanelPresentation()
        panel.want(true)
        panel.want(false)
        let late = panel.report(true)
        // El sistema tiene que ver el cambio: primero lo que ha dicho y luego lo que toca.
        #expect(late == .outdated && panel.isPresented)
        panel.insist()
        #expect(!panel.isPresented)
    }

    @Test func theUserCanCloseIt() {
        var panel = opened()
        let report = panel.report(false)
        #expect(report == .closedByUser && !panel.isPresented)
        panel.want(false)
        #expect(!panel.isPresented)
        panel.want(true)
        #expect(panel.isPresented)
    }
}
