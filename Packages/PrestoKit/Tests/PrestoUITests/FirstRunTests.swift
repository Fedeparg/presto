import Foundation
import Testing
@testable import PrestoUI

/// Un Mac y una cuenta de mentira, y lo que se les ha pedido.
@MainActor
private final class Mac {
    var permission = FirstRunPermission.authorized
    /// Lo que contesta el usuario al diálogo del sistema.
    var answer = FirstRunPermission.authorized
    var hasConnected = false
    var problem: ConnectionProblem?
    var canPlay: Bool? = true
    var permissionRequests = 0, connections = 0, readies = 0, syncRetries = 0
    /// Mientras esté, conectar no acaba.
    var isHeld = false

    private let name = "presto.tests.firstrun.\(UUID().uuidString)"
    private(set) lazy var session = AccountSession(defaults: UserDefaults(suiteName: name)!)

    deinit { UserDefaults.standard.removePersistentDomain(forName: name) }

    func model() -> FirstRunModel {
        FirstRunModel(session: session, probes: FirstRunProbes(
            permission: { self.permission },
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
            becameReady: { self.readies += 1 },
            retrySync: { self.syncRetries += 1 }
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
@Suite("Primera ejecución: estados")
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

    @Test(arguments: [(FirstRunPermission.denied, FirstRunStep.permissionDenied), (.restricted, .permissionRestricted)])
    func sinPermisoSeExplicaYAlTenerloSeEntra(permission: FirstRunPermission, step: FirstRunStep) async {
        let mac = Mac()
        mac.permission = permission
        let model = await mac.opened()
        model.refresh()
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
        model.refresh()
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
}

/// El diálogo del sistema no sale de la interfaz: su texto va en la app, en `App/<idioma>.lproj`.
@Suite("Primera ejecución: el diálogo del sistema")
struct FirstRunUsageDescriptionTests {
    private static let repository = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../..").standardizedFileURL

    @Test(arguments: ["en", "es"])
    func elMotivoDelPermisoEstáEnCadaIdioma(language: String) throws {
        let file = Self.repository.appendingPathComponent("App/\(language).lproj/InfoPlist.strings")
        let strings = try #require(NSDictionary(contentsOf: file) as? [String: String], "\(file.path)")
        let reason = try #require(strings["NSAppleMusicUsageDescription"])
        #expect(!reason.isEmpty)
        // El de por defecto, el de project.yml, es el inglés.
        let project = try String(contentsOf: Self.repository.appendingPathComponent("project.yml"), encoding: .utf8)
        #expect(project.contains("NSAppleMusicUsageDescription: \(reason)") == (language == "en"))
    }
}
