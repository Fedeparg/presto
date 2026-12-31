import AppKit
import PrestoUI

/// Parte de la prueba automática dedicada a la primera ejecución: `PRESTO_SELFTEST_ONLY=firstrun`.
/// Recorre cada pantalla, pulsa sus botones por accesibilidad, como VoiceOver, y mira adónde lleva.
@MainActor
enum FirstRunSelfTest {
    private static var preview: PreviewFirstRun { .shared }
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }

    private static let proceed = ["Continue", "Continuar"], settings = ["Open System Settings", "Abrir Ajustes del Sistema"]
    private static let again = ["Check Again", "Volver a comprobar"], retry = ["Try Again", "Reintentar"]
    private static let signIn = ["Sign In", "Iniciar sesión"], music = ["Open Music", "Abrir Música"]
    private static let privacyPane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Media"
    private static let accountPane = "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings"

    static func run(source: PreviewSource) async {
        print("\nPrimera ejecución:")
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
        UIAutomation.textSize = 100
        AccessibleElement.enable()
        await screens()
        await welcome()
        await denied()
        await connectionProblems()
        await subscriptionAndSignOut()
        await keyboard()
        await sync()
        await largeText()
        await emptyLibrary(source: source)
        await show(nil)
    }

    // MARK: Pasos

    private static func screens() async {
        let expected: [FirstRunStep: [[String]]] = [
            .welcome: [proceed], .permissionDenied: [settings, again], .permissionRestricted: [again], .signedOut: [signIn], .connecting: [],
            .noSession: [settings, retry], .privacy: [music, retry], .offline: [retry], .unavailable: [retry], .noSubscription: [proceed],
        ]
        for step in FirstRunStep.allCases {
            await show(step)
            let names = buttons().map(\.name), wanted = expected[step] ?? []
            let match = names.count == wanted.count && zip(names, wanted).allSatisfy { $1.contains($0) }
            check("\(step.rawValue): la pantalla y sus botones (\(names))", preview.model.step == step && match)
            check("\(step.rawValue): tiene texto que leer (\(texts().count))", !texts().isEmpty)
            check("\(step.rawValue): no hay barra lateral ni se abre nada solo", SelfTest.sidebarTable == nil && preview.opened.isEmpty)
            SelfTest.shot("primera-\(step.rawValue)")
        }
    }

    private static func welcome() async {
        await show(.welcome)
        let before = (preview.permissionRequests, preview.readies)
        await SelfTest.pause(500)
        check("la bienvenida no pide el permiso por su cuenta", preview.permissionRequests == before.0)
        await press(proceed)
        check("«Continuar» lo pide y entra en la app", preview.permissionRequests == before.0 + 1 && preview.model.step == nil && SelfTest.sidebarTable != nil)
        check("y avisa de que ya se puede sincronizar", preview.readies == before.1 + 1)
    }

    private static func denied() async {
        await show(.permissionDenied)
        await press(settings)
        check("abre el panel de Multimedia y Apple Music (\(preview.opened.map(\.absoluteString)))", preview.opened.map(\.absoluteString) == [privacyPane])
        await press(again)
        check("sin permiso, «Volver a comprobar» se queda", preview.model.step == .permissionDenied)
        preview.permission = .authorized
        await press(again)
        check("con el permiso concedido, entra", preview.model.step == nil && SelfTest.sidebarTable != nil)
    }

    private static func connectionProblems() async {
        await show(.noSession)
        await press(settings)
        check("sin cuenta, abre el panel de la cuenta de Apple", preview.opened.map(\.absoluteString) == [accountPane])
        await show(.privacy)
        await press(music)
        check("sin el aviso aceptado, abre Música", preview.opened.map(\.absoluteString) == ["music://"])
        for step in [FirstRunStep.noSession, .privacy, .offline, .unavailable] {
            await show(step)
            let before = preview.connections
            await press(retry)
            check("\(step.rawValue): «Reintentar» vuelve a conectar", preview.connections == before + 1 && preview.model.step == step)
            preview.problem = nil
            await press(retry)
            check("\(step.rawValue): y al arreglarse entra", preview.model.step == nil && SelfTest.sidebarTable != nil)
        }
    }

    private static func subscriptionAndSignOut() async {
        await show(.noSubscription)
        await press(proceed)
        check("sin suscripción se puede continuar", preview.model.step == nil && SelfTest.sidebarTable != nil)
        preview.session.signOut()
        await SelfTest.pause(700)
        check("cerrar la sesión desde Ajustes deja la pantalla de sesión cerrada", preview.model.step == .signedOut && SelfTest.sidebarTable == nil)
        // Como tras cerrar de verdad: se olvida la cuenta y hay que volver a conectar.
        preview.hasConnected = false
        preview.canPlay = true
        await press(signIn)
        check("«Iniciar sesión» vuelve a la app", preview.model.step == nil && !preview.session.isSignedOut && SelfTest.sidebarTable != nil)
    }

    private static func keyboard() async {
        await show(.offline)
        preview.problem = nil
        if let event = SelfTest.keyEvent("\r", code: 36) { _ = SelfTest.window.performKeyEquivalent(with: event) }
        await SelfTest.pause(600)
        check("Intro pulsa el botón principal", preview.model.step == nil)
    }

    private static func sync() async {
        await show(nil)
        preview.model.sync = .reading(.songs, completed: 1200, total: 3050)
        await SelfTest.pause(600)
        let progress = inWindow { $0.value.contains("050") }
        check("la primera sincronización se ve y se lee (\(progress.map(\.value)))", !progress.isEmpty)
        SelfTest.shot("primera-sincronizando")
        preview.model.sync = .paused
        await SelfTest.pause(600)
        SelfTest.shot("primera-sincronizacion-en-pausa")
        let before = preview.syncRetries
        let button = inWindow { $0.role == "AXButton" && (retry.contains($0.label) || retry.contains($0.title)) }.first
        button?.press()
        await SelfTest.pause(700)
        check("cortada, se puede reintentar", preview.syncRetries == before + 1)
        let barTop = SelfTest.window.frame.maxY - (SelfTest.window.frame.height - SelfTest.window.contentLayoutRect.height)
        check("el aviso está en la barra de herramientas y no tapa la página", button.map { $0.frame.minY >= barTop } == true)
        preview.model.sync = nil
        await SelfTest.pause(600)
        check("al acabar, el aviso desaparece", inWindow { $0.value.contains("050") || retry.contains($0.label) || retry.contains($0.title) }.isEmpty)
    }

    private static func largeText() async {
        SelfTest.window.setContentSize(CGSize(width: 760, height: 480))
        UIAutomation.textSize = 200
        for step in [FirstRunStep.welcome, .permissionDenied, .noSession] {
            await show(step)
            let visible = buttons().filter { SelfTest.window.frame.contains($0.element.frame) }
            check("\(step.rawValue) al 200 % y en la ventana más pequeña: los botones se ven (\(visible.map(\.name)))", visible.count == step.buttonCount)
            SelfTest.shot("primera-\(step.rawValue)-200")
        }
        UIAutomation.textSize = 100
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
        await SelfTest.pause(500)
    }

    private static func emptyLibrary(source: PreviewSource) async {
        source.isLibraryEmpty = true
        defer { source.isLibraryEmpty = false }
        for (name, route, empty) in [
            ("canciones", Route.librarySongs, ["No songs in your library yet", "Aún no hay canciones en tu biblioteca"]), ("inicio", .home, ["Nothing here yet.", "Aquí todavía no hay nada."]),
        ] {
            // Una ventana nueva: sin lo que la anterior tuviera cargado.
            await show(.welcome)
            await show(nil)
            UIAutomation.select(section: route)
            await SelfTest.pause(1500)
            let found = AccessibleElement.find(in: SelfTest.window) { empty.contains($0.label) || empty.contains($0.value) }
            check("\(name) sin nada lo dice", !found.isEmpty)
            SelfTest.shot("primera-\(name)-vacio")
        }
    }

    // MARK: Utilidades

    /// En toda la ventana, barra de herramientas incluida: esa no está en su contenido.
    private static func inWindow(_ matches: (AccessibleElement) -> Bool) -> [AccessibleElement] {
        var found: [AccessibleElement] = []
        func visit(_ element: AccessibleElement, _ depth: Int) {
            guard depth < 60 else { return }
            if matches(element) { found.append(element) }
            for child in element.children { visit(child, depth + 1) }
        }
        if let frame = SelfTest.window.contentView?.superview { visit(AccessibleElement(object: frame), 0) }
        return found
    }

    private static func show(_ step: FirstRunStep?) async {
        preview.simulate(step)
        await SelfTest.pause(700)
    }

    private static func buttons() -> [(name: String, element: AccessibleElement)] {
        AccessibleElement.find(in: SelfTest.window) { $0.role == "AXButton" }.map { (name: $0.label.isEmpty ? $0.title : $0.label, element: $0) }.filter { !$0.name.isEmpty }
    }

    private static func texts() -> [AccessibleElement] {
        AccessibleElement.find(in: SelfTest.window) { $0.role == "AXStaticText" || $0.role == "AXHeading" || $0.role == "AXProgressIndicator" || $0.role == "AXBusyIndicator" }
    }

    private static func press(_ names: [String]) async {
        guard let button = buttons().first(where: { names.contains($0.name) }) else { return check("hay un botón «\(names[0])» (\(buttons().map(\.name)))", false) }
        button.element.press()
        await SelfTest.pause(700)
    }
}

private extension FirstRunStep {
    var buttonCount: Int {
        switch self {
        case .permissionDenied, .noSession, .privacy: 2
        case .connecting: 0
        default: 1
        }
    }
}
