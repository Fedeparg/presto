import AppKit
import PrestoUI

/// Parte de la prueba automática dedicada a la ventana de Ajustes: `PRESTO_SELFTEST_ONLY=settings`.
/// Pulsa cada control por accesibilidad, como VoiceOver, y mira que cambie la preferencia y lo que
/// depende de ella. La cuenta y la biblioteca son de mentira.
@MainActor
enum SettingsSelfTest {
    private static let keys = [SwitchSetting.animatedArtworkKey, SwitchSetting.libraryEditingKey, AccountSession.key, "miniPlayer.staysOnTop", "video.staysOnTop", CrossfadeSetting.enabledKey, CrossfadeSetting.secondsKey]
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }
    private static var window: NSWindow? { PreviewSettings.window }

    /// Antes de crear nada: lo que dejara otra pasada no cuenta.
    static func prepare() { keys.forEach(UserDefaults.standard.removeObject) }

    static func run(source: PreviewSource) async {
        print("\nAjustes:")
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
        UIAutomation.textSize = 100
        AccessibleElement.enable()
        UIAutomation.select(section: .home)
        await SelfTest.pause(900)
        await opening()
        guard window != nil else { return }
        await SelfTest.pause(500)
        structure()
        await textSize()
        await animatedArtwork(source: source)
        await editing(source: source)
        await crossfade()
        await concerts()
        await onTop()
        await signingOut()
        window?.close()
        await SelfTest.pause(500)
        check("se cierra y la principal sigue", window == nil && SelfTest.window.isVisible)
    }

    // MARK: Pasos

    private static func opening() async {
        check("cerrada, no hay ventana de Ajustes", window == nil)
        guard let account = SidebarElement.all(in: SelfTest.window as Any).first(where: { $0.role == "AXButton" && $0.name == PreviewData.account.name }) else {
            return check("la cuenta está en la barra lateral", false)
        }
        // Como en una pantalla en la que no caben enteros.
        UIAutomation.settingsDisplayHeight = 600
        // Sin doble: es `openSettings()` de verdad.
        account.press()
        await SelfTest.pause(1200)
        UIAutomation.settingsDisplayHeight = nil
        check("pulsar la cuenta de la barra lateral abre Ajustes", window != nil)
        check("en una pantalla con 600 puntos libres se abren con esa altura (\(Int(window?.frame.height ?? 0)))", window?.frame.height == 600)
        window?.close()
        await SelfTest.pause(500)
        check("la orden «\(PreviewSettings.menuItem?.title ?? "-")» está en el menú de la app con ⌘,", PreviewSettings.menuItem?.isEnabled == true)
        PreviewSettings.open()
        await SelfTest.pause(1200)
        check("y también la abre", window != nil)
        window?.orderBack(nil)
        // El resto, con la altura que tienen donde caben.
        if let window { window.setFrame(CGRect(origin: window.frame.origin, size: CGSize(width: window.frame.width, height: UIAutomation.settingsHeight(of: PreviewSettings.shared.model))), display: true) }
        await SelfTest.pause(300)
    }

    private static func structure() {
        // With a scroll bar there would be four more buttons, its arrows and its two pages, and they have no name.
        let scroller = window?.contentView?.descendants(of: NSScrollView.self).first?.verticalScroller
        check("at the height it opens with, Settings fits without a scroll bar (\(Int(window?.frame.height ?? 0)))", scroller?.isHidden != false)
        let switches = switches()
        print("    " + switches.map(\.description).joined(separator: "\n    "))
        check("hay seis interruptores, todos con nombre (\(switches.map(\.name)))", switches.count == 6 && switches.allSatisfy { !$0.name.isEmpty })
        let buttons = buttons()
        check("y dos botones, con nombre (\(buttons.map(\.name)))", buttons.count == 2 && buttons.allSatisfy { !$0.name.isEmpty })
        check("y el menú del tamaño del texto (\(textSizeMenu.map { "\($0.title), \($0.value)" } ?? "-"))", textSizeMenu?.value.contains("100") == true)
        SelfTest.shot("ajustes", of: window)
    }

    /// Pulsar el menú lo abriría de verdad y pararía la prueba: se cambia el valor desde fuera, como ⌘+, y se mira
    /// que aquí se vea.
    private static func textSize() async {
        let width = window?.frame.width ?? 0
        UIAutomation.textSize = 125
        await SelfTest.pause(700)
        check("al 125 %, el menú lo dice (\(textSizeMenu?.value ?? "-"))", textSizeMenu?.value.contains("125") == true)
        check("la propia ventana crece con él", (window?.frame.width ?? 0) > width)
        for percent in [150, 200] {
            UIAutomation.textSize = percent
            await SelfTest.pause(700)
            SelfTest.shot("ajustes-\(percent)", of: window)
        }
        UIAutomation.textSize = 100
        await SelfTest.pause(500)
    }

    private static func animatedArtwork(source: PreviewSource) async {
        let settings = MotionSettings.shared
        guard settings.animated.lock == nil else { return SelfTest.skip("el interruptor de las carátulas animadas", "fijadas por una variable") }
        settings.lowPowerOverride = false
        // En la pasada entera, la parte de las carátulas acaba de simular un aviso de memoria, que las apaga
        // cinco minutos.
        settings.endMemoryPause()
        settings.treatsAppAsActive = true
        UIAutomation.isWindowVisible = true
        defer {
            settings.treatsAppAsActive = false
            settings.lowPowerOverride = nil
        }
        let animated = Route.album(id: PreviewMotion.id, library: false)
        UIAutomation.open(animated)
        await wait { settings.videos.first?.isPlaying == true }
        check("encendidas, la carátula del álbum se mueve", settings.videos.count == 1)

        await flip(["Moving Artwork", "Ilustraciones dinámicas"])
        await wait { settings.videos.isEmpty }
        check("apagarlas en Ajustes suelta el vídeo que había y se guarda", settings.videos.isEmpty && !settings.isEnabled && saved(SwitchSetting.animatedArtworkKey) == false)
        let requests = source.motionRequests
        UIAutomation.select(section: .home)
        await SelfTest.pause(900)
        UIAutomation.open(animated)
        await SelfTest.pause(1500)
        check("apagadas, no se pide ningún vídeo más (\(source.motionRequests - requests))", source.motionRequests == requests && settings.videos.isEmpty)

        await flip(["Moving Artwork", "Ilustraciones dinámicas"])
        await wait { settings.videos.first?.isPlaying == true }
        check("encenderlas las vuelve a pedir en la página que se ve", source.motionRequests > requests && settings.videos.count == 1 && saved(SwitchSetting.animatedArtworkKey) == true)
        UIAutomation.goBack()
        await SelfTest.pause(700)
    }

    private static func editing(source: PreviewSource) async {
        guard source.library.editing.lock == nil else { return SelfTest.skip("el interruptor de la edición", "fijada por una variable") }
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(1200)
        let title = SelfTest.window.title, before = rowMenu(), actions = rowActions()
        let sidebar = sidebarMenu()
        print("    con edición: \(before.count) entradas en la fila, \(actions.count) acciones, \(sidebar.count) en la playlist")
        await flip(["Allow Library Changes", "Permitir cambios en la biblioteca"])
        await SelfTest.pause(500)
        let after = rowMenu(), left = rowActions(), sidebarAfter = sidebarMenu()
        print("    sin edición: " + after.joined(separator: " | "))
        let orders = ["Library", "Favorite", "Playlist", "biblioteca", "avorito", "playlist", "Rename", "nombre"]
        // «Compartir playlist…» y «Mostrar álbum en la biblioteca» no cambian nada.
        let harmless = ["Share", "Compartir", "Show", "Mostrar"]
        func edits(_ names: [String]) -> [String] { names.filter { name in orders.contains { name.contains($0) } && !harmless.contains { name.contains($0) } } }
        check("apagar la edición se guarda, sin cambiar de página", !source.canEditLibrary && saved(SwitchSetting.libraryEditingKey) == false && SelfTest.window.title == title)
        check("quita del menú de una canción las órdenes de edición (\(edits(before).count) → \(edits(after).count))", edits(before).count >= 2 && edits(after).isEmpty && !after.isEmpty)
        check("y de las acciones de VoiceOver (\(edits(actions).count) → \(edits(left).count))", !edits(actions).isEmpty && edits(left).isEmpty && !left.isEmpty)
        check("y del menú de una playlist en la barra lateral (\(sidebar.count) → \(sidebarAfter.count))", !sidebar.isEmpty && edits(sidebarAfter).isEmpty)

        await flip(["Allow Library Changes", "Permitir cambios en la biblioteca"])
        await SelfTest.pause(500)
        check("encenderla lo devuelve todo", source.canEditLibrary && rowMenu() == before && rowActions() == actions && sidebarMenu() == sidebar)
        UIAutomation.goBack()
        await SelfTest.pause(500)
    }

    /// Aquí no hay motor: se prueba la pantalla y lo que se guarda.
    private static func crossfade() async {
        let setting = PreviewSettings.shared.crossfade, names = ["Crossfade Songs", "Fundido entre canciones"]
        func slider() -> AccessibleElement? { window.flatMap { AccessibleElement.find(in: $0) { $0.role == "AXSlider" }.first } }
        check("el fundido nace apagado, con el deslizador a la vista (\(slider()?.label ?? "-"))", !setting.isOn && slider()?.label.isEmpty == false)
        await flip(names)
        check("encenderlo se guarda y pide \(setting.seconds) s", saved(CrossfadeSetting.enabledKey) == true && setting.requested == 6)
        // Lo que dice VoiceOver: «6 segundos», no la cifra suelta.
        func spoken() -> String { slider().flatMap { $0.object.value(forKey: "accessibilityValueDescription") as? String } ?? "" }
        let before = spoken()
        slider()?.object.perform(#selector(NSAccessibilityProtocol.accessibilityPerformIncrement))
        await SelfTest.pause(400)
        check("subir el deslizador suma un segundo, y lo dice («\(before)» → «\(spoken())»)", setting.requested == 7 && before.hasPrefix("6") && spoken().hasPrefix("7") && spoken().count > 2)
        SelfTest.shot("ajustes-fundido", of: window)
        await flip(names)
        check("apagarlo se guarda y no pide nada", saved(CrossfadeSetting.enabledKey) == false && setting.requested == nil)
        setting.seconds = CrossfadeSetting.standardSeconds
    }

    /// La ubicación es de mentira y contesta siempre. La ciudad de partida es «Puerto Claro».
    private static func concerts() async {
        let location = PreviewSettings.shared.concerts, names = ["Use this Mac’s location", "Usar la ubicación de este Mac"]
        func texts() -> [String] { controls(in: window).filter { $0.role == "AXStaticText" }.map { $0.value.isEmpty ? $0.name : $0.value } }
        check("la ubicación nace apagada y manda la ciudad", !location.usesLocation && location.choice == location.city.map(ConcertLocation.Choice.city))
        await flip(names)
        await wait { if case .location = location.choice { true } else { false } }
        check("encendida manda la ubicación, la ciudad se queda y se dice", location.city != nil && texts().contains { $0.contains("instead of the city") || $0.contains("en lugar de la ciudad") })
        SelfTest.shot("ajustes-conciertos", of: window)
        await flip(names)
        check("apagarla vuelve a la ciudad", location.choice == location.city.map(ConcertLocation.Choice.city))
        await press(["Clear City", "Borrar la ciudad"])
        check("borrar la ciudad deja Inicio sin conciertos", location.search == nil)
        PreviewSettings.shared.concerts.setCity(PreviewConcerts.city)
        await SelfTest.pause(300)
    }

    private static func onTop() async {
        await flip(["Keep MiniPlayer on Top of All Other Windows", "Mantener el minirreproductor delante del resto de las ventanas"])
        check("el del minirreproductor cambia su preferencia", UIAutomation.miniPlayerStaysOnTop && saved("video.staysOnTop") != true)
        await flip(["Keep Video Window on Top of All Other Windows", "Mantener la ventana de vídeo delante del resto de las ventanas"])
        check("y el del vídeo, la suya", saved("video.staysOnTop") == true)
        UIAutomation.miniPlayerStaysOnTop = false
        await SelfTest.pause(300)
        let mini = switches().first { $0.name.contains("MiniPlayer") || $0.name.contains("minirreproductor") }
        check("si se quita desde la propia ventana, aquí se ve", mini?.isOn == false)
        await flip(["Keep Video Window on Top of All Other Windows", "Mantener la ventana de vídeo delante del resto de las ventanas"])
        check("y se puede volver a quitar", saved("video.staysOnTop") == false)
    }

    private static func signingOut() async {
        let session = PreviewSettings.shared.session
        let ask = ["Sign Out…", "Cerrar sesión…"], confirm = ["Sign Out", "Cerrar sesión"], cancel = ["Cancel", "Cancelar"]
        await press(ask)
        await SelfTest.pause(500)
        let dialog = window?.attachedSheet
        check("cerrar la sesión pregunta antes", dialog != nil && !session.isSignedOut)
        let texts = dialog?.contentView.map(dialogTexts) ?? []
        check("y dice qué se borra y qué no (\(texts.count) textos)", texts.contains { $0.contains("Apple Music") && ($0.contains("biblioteca") || $0.contains("library")) })
        pressInDialog(cancel)
        await SelfTest.pause(700)
        check("cancelar no hace nada", window?.attachedSheet == nil && !session.isSignedOut && accountInSidebar)
        await press(ask)
        await SelfTest.pause(500)
        pressInDialog(confirm)
        await SelfTest.pause(1000)
        check("confirmar la cierra, y la cuenta desaparece de la barra lateral", session.isSignedOut && saved(AccountSession.key) == true && !accountInSidebar)
        check("Ajustes lo dice y ofrece volver a iniciarla (\(buttons().map(\.name)))", buttons().contains { ["Sign In", "Iniciar sesión"].contains($0.name) } && !buttons().contains { ask.contains($0.name) })
        SelfTest.shot("ajustes-sesion-cerrada", of: window)
        await press(["Sign In", "Iniciar sesión"])
        await SelfTest.pause(900)
        check("iniciarla la devuelve", !session.isSignedOut && accountInSidebar && buttons().contains { ask.contains($0.name) })
    }

    // MARK: Ayudas

    private struct Control {
        let object: NSObject
        let role: String
        let name: String
        let value: String
        var isOn: Bool { value == "1" }
        var description: String { "[\(role)] «\(name)» = \(value)" }
    }

    private static func controls(in window: NSWindow?) -> [Control] {
        guard let window else { return [] }
        return AccessibleElement.find(in: window) { ["AXCheckBox", "AXSwitch", "AXButton", "AXStaticText"].contains($0.role) }
            .map { Control(object: $0.object, role: $0.role, name: $0.label.isEmpty ? $0.title : $0.label, value: $0.value) }
    }

    private static func switches() -> [Control] { controls(in: window).filter { ["AXCheckBox", "AXSwitch"].contains($0.role) } }
    private static func buttons() -> [Control] { controls(in: window).filter { $0.role == "AXButton" } }
    /// Los menús llevan el nombre en el título.
    private static var textSizeMenu: AccessibleElement? {
        window.flatMap { AccessibleElement.find(in: $0) { $0.role != "AXStaticText" && ["Text Size", "Tamaño del texto"].contains($0.title) }.first }
    }
    private static func saved(_ key: String) -> Bool? { UserDefaults.standard.object(forKey: key) as? Bool }

    private static func press(_ names: [String]) async {
        guard let control = buttons().first(where: { names.contains($0.name) }) else { return check("hay un botón «\(names[1])» (\(buttons().map(\.name)))", false) }
        AccessibleElement(object: control.object).press()
        await SelfTest.pause(400)
    }

    private static func flip(_ names: [String]) async {
        guard let control = switches().first(where: { names.contains($0.name) }) else { return check("hay un interruptor «\(names[1])» (\(switches().map(\.name)))", false) }
        AccessibleElement(object: control.object).press()
        await SelfTest.pause(400)
        let now = switches().first { names.contains($0.name) }
        check("«\(control.name)» cambia al pulsarlo", now?.isOn == !control.isOn)
    }

    /// La confirmación es una alerta del sistema, con botones de AppKit.
    private static func pressInDialog(_ names: [String]) {
        let all = window?.attachedSheet?.contentView?.descendants(of: NSButton.self) ?? []
        guard let button = all.first(where: { names.contains($0.title) }) else { return check("la pregunta tiene «\(names[1])» (\(all.map(\.title)))", false) }
        button.performClick(nil)
    }

    private static func dialogTexts(_ view: NSView) -> [String] { view.descendants(of: NSTextField.self).map(\.stringValue) }

    private static var accountInSidebar: Bool {
        SidebarElement.all(in: SelfTest.window as Any).contains { $0.role == "AXButton" && $0.name == PreviewData.account.name }
    }

    private static var firstRow: AccessibleElement? {
        AccessibleElement.find(in: SelfTest.window) { $0.role == "AXButton" && $0.label.contains(", ") && $0.actions.count > 1 && $0.frame.width > 500 }.max { $0.frame.maxY < $1.frame.maxY }
    }
    private static func rowActions() -> [String] { firstRow?.actions.map(\.name) ?? [] }
    private static func rowMenu() -> [String] {
        guard let frame = firstRow?.frame else { return [] }
        return PagesSelfTest.contextMenu(at: CGPoint(x: frame.midX - SelfTest.window.frame.minX, y: SelfTest.window.frame.maxY - frame.midY)).map(PagesSelfTest.outline) ?? []
    }

    /// El de la primera playlist que no es la de favoritas.
    private static func sidebarMenu() -> [String] {
        guard let table = SelfTest.sidebarTable else { return [] }
        let row = SidebarSelfTest.Row.folder + 1
        guard row < table.numberOfRows, let content = SelfTest.window.contentView else { return [] }
        let frame = content.convert(table.rect(ofRow: row), from: table)
        let y = content.isFlipped ? frame.midY : content.bounds.height - frame.midY
        return PagesSelfTest.contextMenu(at: CGPoint(x: frame.midX, y: y)).map(PagesSelfTest.outline) ?? []
    }

    private static func wait(_ condition: () -> Bool) async {
        for _ in 0..<50 where !condition() { await SelfTest.pause(100) }
    }
}
