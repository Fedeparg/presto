import SwiftUI
import Synchronization
import Testing
@testable import PrestoUI

/// Lo que une la ventana con el modelo de la primera ejecución, en una ventana que no se llega a enseñar.
@MainActor
@Suite("Primera ejecución: lo que nota la ventana", .alone)
struct FirstRunGateTests {
    /// Lo que se sabe del permiso, que se pregunta desde otro hilo.
    final class System: Sendable {
        private let state = Mutex((permission: FirstRunPermission.authorized, checks: 0))
        private let answered = DispatchSemaphore(value: 0)
        private let isStuck: Bool
        /// - Parameter isStuck: no contesta hasta `reply()`, salvo en el hilo principal: la prueba se colgaría en vez de fallar.
        init(isStuck: Bool = false) { self.isStuck = isStuck }
        func reply() { answered.signal() }
        var checks: Int { state.withLock { $0.checks } }
        func set(_ permission: FirstRunPermission) { state.withLock { $0.permission = permission } }
        func check() -> FirstRunPermission {
            state.withLock { $0.checks += 1 }
            if isStuck, !Thread.isMainThread { answered.wait() }
            return state.withLock { $0.permission }
        }
    }

    /// La ventana y el Mac de mentira, que se cambian desde fuera como lo haría el sistema.
    @MainActor
    @Observable
    final class Scene {
        var isActive = false
        @ObservationIgnored let system: System
        /// Lo que habría dicho VoiceOver. Se apunta aquí: los avisos de verdad son de todo el proceso, y los
        /// oirían las pruebas que van a la vez.
        @ObservationIgnored var heard: [String] = []
        @ObservationIgnored var hasConnected = true
        @ObservationIgnored var problem: ConnectionProblem?
        @ObservationIgnored var canSync = false
        @ObservationIgnored var connections = 0
        @ObservationIgnored var builds = 0
        @ObservationIgnored let session = AccountSession(defaults: .temporary())
        @ObservationIgnored private(set) lazy var model: FirstRunModel = FirstRunModel(session: session, probes: FirstRunProbes(
            permission: { [system] in system.check() },
            requestPermission: { .authorized }, hasConnected: { self.hasConnected },
            connect: {
                self.connections += 1
                if self.problem == nil { self.hasConnected = true }
                return self.problem
            },
            canPlayCatalog: { true },
            retrySync: {
                if self.canSync { self.model.sync = nil }
                return self.canSync
            }
        ))

        init(system: System = System()) { self.system = system }
    }

    private struct Window: View {
        let scene: Scene

        var body: some View {
            FirstRunGate(model: scene.model, announce: { scene.heard.append($0) }) { content }.modifier(Activation(scene: scene))
        }

        private var content: some View {
            scene.builds += 1
            return Text(verbatim: "La app")
        }
    }

    /// Aparte, como lo cambia el sistema: sin repasar la ventana entera.
    private struct Activation: ViewModifier {
        let scene: Scene
        func body(content: Content) -> some View { content.environment(\.appearsActive, scene.isActive) }
    }

    private func mounted(_ scene: Scene) async -> Mounted {
        let mounted = Mounted(Window(scene: scene))
        // Lo que se mira al abrir, ya mirado: lo siguiente es de lo que haga la prueba.
        #expect(await mounted.until { scene.system.checks == 1 })
        await scene.model.settle()
        return mounted
    }

    /// Lo que se lee o se pulsa en la ventana, y la rueda de «Conectando».
    private func shown(_ window: Mounted) -> [String] {
        window.elements.filter { ["AXButton", "AXStaticText", "AXHeading", "AXProgressIndicator", "AXBusyIndicator"].contains($0.role) }.map { "\($0.role) \($0.label)" }
    }

    /// La ventana sale igual, con el fondo y nada más, y la app no se monta. Al contestar sale lo que toca, sin pasar por otra cosa.
    @Test func mientrasNoSeSabeElPermisoLaVentanaSaleVacía() async {
        let scene = Scene(system: System(isStuck: true))
        scene.hasConnected = false
        scene.system.set(.notDetermined)
        let window = Mounted(Window(scene: scene), isAccessible: true)
        defer { window.close() }
        #expect(await window.until { scene.system.checks == 1 })
        await window.settle(20)
        #expect(scene.model.isUndecided && scene.builds == 0 && shown(window).isEmpty && scene.heard.isEmpty, "\(shown(window))")

        scene.system.reply()
        #expect(await window.until { scene.model.step == .welcome && !shown(window).isEmpty })
        #expect(await window.until { scene.heard == [FirstRunStep.welcome.title.text] })
        #expect(scene.builds == 0 && scene.connections == 0)
    }

    @Test func alVolverALaVentanaSeCompruebaSolo() async {
        let scene = Scene(), window = await mounted(scene)
        defer { window.close() }
        #expect(scene.model.step == nil)
        scene.system.set(.denied)
        scene.isActive = true
        #expect(await window.until { scene.model.step == .permissionDenied })

        scene.isActive = false
        await window.settle()
        scene.system.set(.authorized)
        scene.isActive = true
        #expect(await window.until { scene.model.step == nil })
    }

    @Test func cerrarYAbrirLaSesiónDesdeAjustesLlegaAlModelo() async {
        let scene = Scene(), window = await mounted(scene)
        defer { window.close() }
        scene.model.sync = .paused
        scene.session.signOut()
        #expect(await window.until { scene.model.sync == nil }, "lo de la sesión cerrada se olvida")
        #expect(scene.model.step == .signedOut)

        scene.hasConnected = false
        scene.session.signIn()
        #expect(await window.until { scene.connections == 1 && scene.model.step == nil }, "y al volver a entrar se conecta")
    }

    /// En pantalla no cambia nada, así que con VoiceOver hay que decirlo. Volver a la ventana no es pedirlo.
    @Test func reintentarSinÉxitoSeDiceOtraVez() async {
        let scene = Scene()
        scene.hasConnected = false
        scene.problem = .offline
        let window = Mounted(Window(scene: scene))
        defer { window.close() }
        let offline = FirstRunStep.offline.title.text
        #expect(await window.until { scene.heard == [offline] })
        scene.isActive = true
        #expect(await window.until { scene.connections == 2 })
        await scene.model.settle()
        await window.settle()
        #expect(scene.heard == [offline])

        FirstRunAction.retry.perform(scene.model, open: OpenURLAction { _ in .handled })
        #expect(await window.until { scene.heard == [offline, offline] })

        // Sin permiso no se llega a conectar.
        scene.system.set(.denied)
        FirstRunAction.retry.perform(scene.model, open: OpenURLAction { _ in .handled })
        let denied = FirstRunStep.permissionDenied.title.text
        #expect(await window.until { scene.heard.last == denied })
        await scene.model.settle()
        FirstRunAction.checkAgain.perform(scene.model, open: OpenURLAction { _ in .handled })
        #expect(await window.until { scene.heard == [offline, offline, denied, denied] })
    }

    @Test func reintentarLaSincronizaciónSinÉxitoTambién() async {
        let scene = Scene(), window = await mounted(scene)
        defer { window.close() }
        let paused = L10n.librarySyncPaused.text
        scene.model.sync = .paused
        #expect(await window.until { scene.heard.last == paused })
        let before = scene.heard
        scene.model.retrySync()
        #expect(await window.until { scene.heard == before + [paused] })

        scene.canSync = true
        scene.model.retrySync()
        #expect(await window.until { scene.model.sync == nil })
        await window.settle()
        #expect(scene.heard == before + [paused])
    }

    /// Construir la app crea sus modelos y lee la barra lateral del disco.
    @Test func irYVolverALaVentanaNoVuelveAConstruirLaApp() async {
        let scene = Scene(), window = await mounted(scene)
        defer { window.close() }
        let before = scene.builds
        for round in 2...6 {
            scene.isActive = true
            #expect(await window.until { scene.system.checks == round }, "se ha notado que ha vuelto")
            await scene.model.settle()
            scene.isActive = false
            await window.settle(2)
        }
        #expect(before > 0 && scene.builds == before)
    }
}
