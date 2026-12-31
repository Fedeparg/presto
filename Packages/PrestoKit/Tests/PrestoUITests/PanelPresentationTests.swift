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

    // MARK: Dice que está abierta y no se ve

    @Test func anOpenColumnOutOfTheWindowIsDoubted() {
        var panel = PanelPresentation()
        panel.want(true)
        let first = panel.report(true, isOffWindow: true)
        #expect(first == .doubtful)
        // Lo que venga después es del mismo lío, y no el usuario cerrándola.
        let late = panel.report(false, isOffWindow: true)
        #expect(late == .outdated)
        panel.insist()
        #expect(panel.isPresented)
    }

    /// Cerrarla y abrirla sin esperar entre medias es lo que la deja escondida.
    @Test func itIsClosedAndOnlyOpenedOnceItHasAnswered() {
        var panel = PanelPresentation()
        panel.want(true)
        _ = panel.report(true, isOffWindow: true)
        panel.check(isOffWindow: true)
        panel.insist()
        #expect(!panel.isPresented)
        let answer = panel.report(false, isOffWindow: true)
        #expect(answer == .outdated)
        panel.insist()
        #expect(panel.isPresented)
        // Si tampoco así se ve, no se insiste más hasta la próxima orden.
        let second = panel.report(true, isOffWindow: true)
        #expect(second == .nothing)
        panel.want(false)
        panel.want(true)
        let next = panel.report(true, isOffWindow: true)
        #expect(next == .doubtful)
    }

    @Test func itOnlyNeededTime() {
        var panel = PanelPresentation()
        panel.want(true)
        _ = panel.report(true, isOffWindow: true)
        panel.check(isOffWindow: false)
        #expect(panel == opened())
    }

    @Test func aNewOrderForgetsTheDoubt() {
        var panel = PanelPresentation()
        panel.want(true)
        _ = panel.report(true, isOffWindow: true)
        panel.want(false)
        panel.want(true)
        let ordered = panel
        panel.check(isOffWindow: true)
        #expect(panel == ordered && panel.isPresented)
    }
}
