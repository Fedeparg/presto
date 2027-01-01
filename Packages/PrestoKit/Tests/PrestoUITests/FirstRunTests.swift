import Foundation
import PreferencesTestSupport
import SwiftUI
import Synchronization
import Testing
@testable import PrestoUI

/// Un Mac y una cuenta de mentira, y lo que se les ha pedido.
@MainActor
private final class Mac {
    /// Se pregunta fuera del hilo principal, como al sistema.
    private struct Permission {
        var value = FirstRunPermission.authorized
        var onMain = 0, offMain = 0
        /// El sistema no contesta hasta `reply()`.
        var isStuck = false
    }
    private let answered = DispatchSemaphore(value: 0)
    func getStuck() { system.withLock { $0.isStuck = true } }
    func reply() {
        system.withLock { $0.isStuck = false }
        answered.signal()
    }
    private let system = Mutex(Permission())
    var permission: FirstRunPermission {
        get { system.withLock { $0.value } }
        set { system.withLock { $0.value = newValue } }
    }
    /// Cuántas veces se ha preguntado por él, parando la interfaz y sin pararla.
    var permissionChecks: (onMain: Int, offMain: Int) { system.withLock { ($0.onMain, $0.offMain) } }
    /// Lo que contesta el usuario al diálogo del sistema.
    var answer = FirstRunPermission.authorized
    var hasConnected = false
    var problem: ConnectionProblem?
    var canPlay: Bool? = true
    var permissionRequests = 0, connections = 0, readies = 0
    /// Mientras esté, conectar no acaba.
    var isHeld = false

    private let name = ScratchPreferences.name()
    private(set) lazy var session = AccountSession(defaults: UserDefaults(suiteName: name)!)

    deinit { UserDefaults.standard.removePersistentDomain(forName: name) }

    func model() -> FirstRunModel {
        FirstRunModel(session: session, probes: FirstRunProbes(
            permission: {
                let isMain = Thread.isMainThread
                let isStuck = self.system.withLock {
                    if isMain { $0.onMain += 1 } else { $0.offMain += 1 }
                    return $0.isStuck
                }
                // En el principal no se espera: la prueba tiene que fallar, no quedarse colgada.
                if isStuck, !isMain { self.answered.wait() }
                return self.system.withLock { $0.value }
            },
            requestPermission: {
                self.permissionRequests += 1
                self.permission = self.answer
                return self.answer
            },
            hasConnected: { self.hasConnected },
            connect: {
                self.connections += 1
                while self.isHeld { await Task.yield() }
                if self.problem == nil { self.hasConnected = true }
                return self.problem
            },
            canPlayCatalog: { self.canPlay },
            becameReady: { self.readies += 1 }
        ))
    }

    /// El modelo ya en la pantalla que toque, como al aparecer la ventana.
    func opened() async -> FirstRunModel {
        let model = model()
        model.start()
        await model.settle()
        return model
    }
}

@MainActor
@Suite("Primera ejecución: estados", .alone)
struct FirstRunTests {
    @Test func unMacNuevoVeLaBienvenidaYNoSeLePideNadaHastaPulsar() async {
        let mac = Mac()
        mac.permission = .notDetermined
        let model = await mac.opened()
        model.refresh()
        await model.settle()
        #expect(model.step == .welcome && mac.permissionRequests == 0 && mac.connections == 0)

        model.requestPermission()
        await model.settle()
        #expect(model.step == nil && mac.permissionRequests == 1 && mac.connections == 1 && mac.readies == 1)
    }

    @Test func quienYaHaEntradoNoEsperaNiPideNada() async {
        let mac = Mac()
        mac.hasConnected = true
        let model = mac.model()
        #expect(model.step == nil, "en el primer fotograma")
        model.start()
        model.refresh()
        await model.settle()
        #expect(model.step == nil && mac.connections == 0 && mac.permissionRequests == 0 && !model.isBusy)
    }

    /// Consultarlo le cuesta al sistema más de un fotograma, cada vez.
    @Test func quienYaHaEntradoNoParaLaInterfazParaMirarElPermiso() async {
        let mac = Mac()
        mac.hasConnected = true
        let model = mac.model()
        #expect(mac.permissionChecks == (0, 0), "al crear el modelo, antes del primer fotograma")
        model.start()
        await model.settle()
        #expect(mac.permissionChecks == (0, 1), "con la ventana ya a la vista")
        model.refresh()
        await model.settle()
        model.sessionClosed()
        await model.settle()
        #expect(mac.permissionChecks == (0, 3))
    }

    /// La primera vez tampoco se para: mientras el sistema no contesta no se sabe qué toca, y el modelo lo dice.
    @Test(arguments: [(FirstRunPermission.notDetermined, FirstRunStep.welcome), (.denied, .permissionDenied), (.restricted, .permissionRestricted)])
    func sinNadaGuardadoNoSeEsperaASaberElPermiso(permission: FirstRunPermission, step: FirstRunStep) async {
        let mac = Mac()
        mac.getStuck()
        mac.permission = permission
        let model = mac.model()
        #expect(model.isUndecided && model.step == nil && mac.permissionChecks.onMain == 0)
        model.start()
        model.refresh()
        #expect(await eventually { mac.permissionChecks == (0, 1) }, "ya se está preguntando, una vez")
        #expect(model.isUndecided && model.step == nil && !model.isBusy)
        mac.reply()
        await model.settle()
        #expect(model.step == step && !model.isUndecided)
        #expect(mac.permissionChecks == (0, 1) && mac.connections == 0 && mac.permissionRequests == 0 && mac.readies == 0)
    }

    /// Con permiso pero sin nada guardado se conecta con la ventana ya a la vista, conteste antes o después.
    @Test(arguments: [true, false])
    func conPermisoYSinNadaGuardadoSeConectaConLaVentanaALaVista(answersFirst: Bool) async {
        let mac = Mac()
        mac.getStuck()
        let model = mac.model()
        if !answersFirst { model.start() }
        mac.reply()
        await model.settle()
        if answersFirst {
            #expect(model.step == .connecting && mac.connections == 0)
            model.start()
            await model.settle()
        }
        #expect(model.step == nil && !model.isUndecided && mac.connections == 1 && mac.readies == 1 && mac.permissionChecks.onMain == 0)
    }

    /// Cerrar la sesión y volver a abrirla sin que el sistema haya contestado: al contestar se sigue.
    @Test func laSesiónSePuedeCerrarYAbrirSinSaberElPermiso() async {
        let mac = Mac()
        mac.getStuck()
        let model = mac.model()
        model.start()
        mac.session.signOut()
        model.signedOutChanged(true)
        #expect(model.step == .signedOut && !model.isUndecided)
        model.signIn()
        #expect(model.step == .connecting)
        mac.reply()
        await model.settle()
        #expect(model.step == nil && mac.connections == 1 && mac.permissionChecks.onMain == 0)
    }

    @Test func sinPermisoYConAlgoGuardadoSeDiceNadaMásAbrir() async {
        let mac = Mac()
        mac.hasConnected = true
        mac.permission = .denied
        #expect(await mac.opened().step == .permissionDenied)
    }

    /// Volver a la ventana y pulsar enseguida: lo pulsado no se pierde porque aún se esté mirando el permiso.
    @Test func continuarNoSePierdeSiSeEstabaMirandoElPermiso() async {
        let mac = Mac()
        mac.permission = .notDetermined
        let model = await mac.opened()
        model.refresh()
        model.requestPermission()
        #expect(model.isBusy)
        await model.settle()
        #expect(model.step == nil && mac.permissionRequests == 1 && !model.isBusy)
    }

    /// En pantalla no cambia nada: si no se cuenta, nadie sabe que se ha vuelto a mirar.
    @Test(arguments: [(FirstRunPermission.denied, nil), (.authorized, ConnectionProblem.offline)])
    func reintentarSinÉxitoSeCuenta(permission: FirstRunPermission, problem: ConnectionProblem?) async {
        let mac = Mac()
        mac.permission = permission
        mac.problem = problem
        let model = await mac.opened()
        model.refresh()
        await model.settle()
        #expect(model.failedRetries == 0, "nadie lo ha pedido")
        model.refresh(isAsked: true)
        #expect(model.isBusy)
        await model.settle()
        #expect(model.failedRetries == 1 && !model.isBusy)
        mac.permission = .authorized
        mac.problem = nil
        model.refresh(isAsked: true)
        await model.settle()
        #expect(model.failedRetries == 1 && model.step == nil)
    }

    @Test(arguments: [(FirstRunPermission.denied, FirstRunStep.permissionDenied), (.restricted, .permissionRestricted)])
    func sinPermisoSeExplicaYAlTenerloSeEntra(permission: FirstRunPermission, step: FirstRunStep) async {
        let mac = Mac()
        mac.permission = permission
        let model = await mac.opened()
        model.refresh()
        await model.settle()
        #expect(model.step == step && mac.connections == 0)

        mac.permission = .authorized
        model.refresh()
        await model.settle()
        #expect(model.step == nil && mac.readies == 1)
    }

    @Test func alRecuperarElPermisoConAlgoGuardadoNoSeEsperaALaRed() async {
        let mac = Mac()
        mac.permission = .denied
        mac.hasConnected = true
        mac.problem = .offline
        let model = await mac.opened()
        mac.permission = .authorized
        model.refresh()
        await model.settle()
        #expect(model.step == nil && mac.connections == 0 && mac.readies == 1)
    }

    @Test func decirQueNoEnElDiálogoLlevaALaExplicación() async {
        let mac = Mac()
        mac.permission = .notDetermined
        mac.answer = .denied
        let model = await mac.opened()
        model.requestPermission()
        await model.settle()
        #expect(model.step == .permissionDenied && mac.connections == 0)
    }

    @Test(arguments: [
        (ConnectionProblem.noSession, FirstRunStep.noSession), (.privacyNotAccepted, .privacy), (.offline, .offline),
        (.serviceUnavailable, .unavailable), (.permissionDenied, .permissionDenied),
    ])
    func cadaFalloTieneSuPantallaYReintentarReintenta(problem: ConnectionProblem, step: FirstRunStep) async {
        let mac = Mac()
        mac.problem = problem
        let model = await mac.opened()
        #expect(model.step == step && mac.readies == 0)

        mac.isHeld = true
        model.refresh(isAsked: true)
        #expect(model.step == step && model.isBusy, "la pantalla se queda mientras se reintenta")
        model.refresh()
        mac.isHeld = false
        await model.settle()
        #expect(mac.connections == 2, "una cosa cada vez")

        mac.problem = nil
        model.refresh()
        await model.settle()
        #expect(model.step == nil && mac.connections == 3 && mac.readies == 1 && !model.isBusy)
    }

    @Test(arguments: [ConnectionProblem.offline, .serviceUnavailable])
    func conAlgoGuardadoUnFalloDeRedNoTapaLaApp(problem: ConnectionProblem) async {
        let mac = Mac()
        mac.hasConnected = true
        let model = await mac.opened()
        model.sessionClosed()
        await model.settle()
        mac.problem = problem
        model.refresh()
        await model.settle()
        #expect(model.step == nil)
    }

    @Test func sinSuscripciónSeDiceUnaVezYSePuedeSeguir() async {
        let mac = Mac()
        mac.canPlay = false
        let model = await mac.opened()
        #expect(model.step == .noSubscription)
        model.continueWithoutSubscription()
        model.refresh()
        await model.settle()
        #expect(model.step == nil && mac.readies == 1 && mac.connections == 1)
    }

    @Test func sinSuscripciónAppleContestaMalYAunAsíSeDiceLoQuePasa() async {
        let mac = Mac()
        mac.problem = .serviceUnavailable
        mac.canPlay = false
        let model = await mac.opened()
        #expect(model.step == .noSubscription)
        model.continueWithoutSubscription()
        model.refresh()
        await model.settle()
        #expect(model.step == nil, "no vuelve a taparse por lo mismo")
    }

    @Test func siNoSeSabeLaSuscripciónNoSeMolesta() async {
        let mac = Mac()
        mac.canPlay = nil
        #expect(await mac.opened().step == nil)
    }

    @Test func siLaSesiónDelMacSeCierraSaleSuPantallaYAlVolverSeEntra() async {
        let mac = Mac()
        mac.hasConnected = true
        let model = await mac.opened()
        model.sessionClosed()
        await model.settle()
        #expect(model.step == .noSession)
        mac.hasConnected = false
        model.refresh()
        await model.settle()
        #expect(model.step == nil && mac.connections == 1 && mac.readies == 1)
    }

    @Test func quitarElPermisoConLaAppAbiertaSeNotaAlVolverAElla() async {
        let mac = Mac()
        mac.hasConnected = true
        let model = await mac.opened()
        mac.permission = .denied
        model.refresh()
        await model.settle()
        #expect(model.step == .permissionDenied)
    }

    @Test func cerrarLaSesiónEnPrestoYVolverAIniciarla() async {
        let mac = Mac()
        mac.hasConnected = true
        let model = await mac.opened()
        model.sync = .paused
        mac.session.signOut()
        model.signedOutChanged(true)
        mac.hasConnected = false
        #expect(model.step == .signedOut && model.sync == nil)
        model.sessionClosed()
        model.refresh()
        await model.settle()
        #expect(model.step == .signedOut && mac.connections == 0)

        model.signIn()
        #expect(model.step == .connecting)
        await model.settle()
        #expect(model.step == nil && !mac.session.isSignedOut && mac.connections == 1 && mac.readies == 1)
    }

    @Test func abrirConLaSesiónCerradaNoConecta() async {
        let mac = Mac()
        mac.session.signOut()
        let model = await mac.opened()
        #expect(model.step == .signedOut && mac.connections == 0)
    }

    @Test func todaPantallaDiceAlgoYTieneSalida() {
        for step in FirstRunStep.allCases {
            #expect(!step.title.text.isEmpty && step.title.text != step.title.rawValue, "\(step)")
            if step != .connecting { #expect(step.message != nil && !step.actions.isEmpty, "\(step)") }
        }
        #expect(FirstRunStep.permissionDenied.actions.first?.url?.absoluteString == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Media")
        #expect(FirstRunStep.noSession.actions.first?.url?.absoluteString == "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings")
    }

    @Test func elAvanceSeCuentaEnElIdiomaDeLaApp() {
        let text = LibrarySyncNotice.detail(.songs, completed: 3100, total: 3050)
        #expect(text.hasPrefix(L10n.songs.text) && text.contains("050") && !text.contains("100"), "nunca más que el total")
    }

    /// Si el aviso cambia de ancho, la barra de herramientas se recoloca y la ventana puede quedarse parada.
    @Test func elAvisoOcupaSiempreLoMismo() async {
        let model = await Mac().opened()
        func width(_ part: LibrarySyncStatus.Part, _ completed: Int, _ total: Int) -> CGFloat {
            model.sync = .reading(part, completed: completed, total: total)
            return NSHostingView(rootView: LibrarySyncNotice(model: model)).fittingSize.width
        }
        let usual = width(.songs, 9999, 9999)
        #expect(usual > 100)
        for (part, completed, total) in [(LibrarySyncStatus.Part.albums, 0, 12), (.artists, 100, 312), (.playlists, 48, 48), (.playlistTracks, 7, 48), (.songs, 1200, 3050)] {
            #expect(width(part, completed, total) == usual, "\(part)")
        }
        #expect(width(.songs, 100, 40_000) > usual, "con más canciones hace falta más sitio")
        #expect(width(.songs, 100, 40_000) == width(.songs, 39_900, 40_000))
    }
}

/// El diálogo del sistema no sale de la interfaz: su texto va en la app, en `App/<idioma>.lproj`.
@Suite("Primera ejecución: el diálogo del sistema")
struct FirstRunUsageDescriptionTests {
    private static let repository = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../..").standardizedFileURL

    /// El de Apple Music y los dos de la ubicación: si falta el que toca, macOS la niega sin preguntar.
    @Test(arguments: ["en", "es"], ["NSAppleMusicUsageDescription", "NSLocationWhenInUseUsageDescription", "NSLocationUsageDescription"])
    func elMotivoDelPermisoEstáEnCadaIdioma(language: String, key: String) throws {
        let file = Self.repository.appendingPathComponent("App/\(language).lproj/InfoPlist.strings")
        let strings = try #require(NSDictionary(contentsOf: file) as? [String: String], "\(file.path)")
        let reason = try #require(strings[key])
        #expect(!reason.isEmpty)
        // El de por defecto, el de project.yml, es el inglés.
        let project = try String(contentsOf: Self.repository.appendingPathComponent("project.yml"), encoding: .utf8)
        #expect(project.contains("\(key): \(reason)") == (language == "en"))
    }
}
