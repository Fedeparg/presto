import Foundation
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
@Suite("Ajuste del fundido entre canciones")
struct CrossfadeSettingTests {
    private let defaults = UserDefaults.temporary()

    /// El ajuste y lo que va avisando: `nil` es «sin fundido».
    @MainActor private final class Heard {
        var changes: [Double?] = []
    }

    private func setting(isAvailable: Bool = true) -> (CrossfadeSetting, Heard) {
        let setting = CrossfadeSetting(isAvailable: isAvailable, defaults: defaults), heard = Heard()
        setting.onChange = { heard.changes.append($0) }
        return (setting, heard)
    }

    @Test("Nace apagado, con seis segundos y sin guardar nada")
    func offByDefault() {
        let (setting, heard) = setting()
        #expect(!setting.isOn && setting.seconds == 6 && setting.requested == nil)
        #expect(defaults.object(forKey: CrossfadeSetting.enabledKey) == nil && defaults.object(forKey: CrossfadeSetting.secondsKey) == nil)
        setting.isOn = false
        setting.seconds = 6
        #expect(heard.changes.isEmpty, "dejarlo como está no es un cambio")
    }

    @Test("Encender, apagar y cambiar la duración se guarda, y avisa solo de lo que se oiría")
    func savesAndTells() {
        let (setting, heard) = setting()
        setting.isOn = true
        #expect(heard.changes == [6] && setting.requested == 6)
        setting.isOn = true
        setting.seconds = 9
        setting.seconds = 9
        #expect(heard.changes == [6, 9])
        setting.isOn = false
        #expect(heard.changes == [6, 9, nil] && setting.requested == nil)
        // Apagado se puede elegir la duración: queda para cuando se encienda.
        setting.seconds = 3
        #expect(heard.changes == [6, 9, nil] && setting.seconds == 3)
        setting.isOn = true
        #expect(heard.changes == [6, 9, nil, 3])

        let reopened = CrossfadeSetting(isAvailable: true, defaults: defaults)
        #expect(reopened.isOn && reopened.seconds == 3 && reopened.requested == 3)
    }

    @Test("La duración es de 1 a 12 segundos enteros", arguments: [
        (-5.0, 1.0), (0.0, 1.0), (0.4, 1.0), (1.0, 1.0), (3.4, 3.0), (3.6, 4.0), (12.0, 12.0), (12.4, 12.0), (99.0, 12.0), (Double.infinity, 6.0), (Double.nan, 6.0),
    ])
    func limits(asked: Double, expected: Double) {
        let (setting, _) = setting()
        setting.isOn = true
        setting.seconds = asked
        #expect(setting.seconds == expected && setting.requested == expected)
        #expect(CrossfadeSetting.range.contains(setting.seconds))
    }

    @Test("Lo guardado fuera de los límites, o que no es un número, se corrige al leerlo", arguments: [0.0, -3, 40, 7.3] as [Double])
    func storedOutOfRange(stored: Double) {
        defaults.set(stored, forKey: CrossfadeSetting.secondsKey)
        defaults.set(true, forKey: CrossfadeSetting.enabledKey)
        let setting = CrossfadeSetting(isAvailable: true, defaults: defaults)
        #expect(CrossfadeSetting.range.contains(setting.seconds) && setting.seconds == setting.seconds.rounded())
        #expect(setting.requested == setting.seconds)
        defaults.set("mucho", forKey: CrossfadeSetting.secondsKey)
        defaults.set("sí", forKey: CrossfadeSetting.enabledKey)
        let odd = CrossfadeSetting(isAvailable: true, defaults: defaults)
        #expect(!odd.isOn && odd.seconds == 6)
    }

    @Test("Si el sistema no tiene la función, nunca se pide nada ni se avisa, aunque la preferencia esté guardada")
    func unavailable() {
        defaults.set(true, forKey: CrossfadeSetting.enabledKey)
        let (setting, heard) = setting(isAvailable: false)
        #expect(setting.isOn && setting.requested == nil, "la elección se conserva por si la función vuelve")
        setting.seconds = 4
        setting.isOn = false
        setting.isOn = true
        #expect(heard.changes.isEmpty && setting.requested == nil)
    }

    @Test("El valor se dice con su unidad, en singular y en plural")
    func spokenValue() {
        let one = CrossfadeSetting.text(seconds: 1), two = CrossfadeSetting.text(seconds: 2), most = CrossfadeSetting.text(seconds: 12)
        // El espacio entre la cifra y la unidad lo pone el sistema, y no en todos los idiomas es el mismo.
        #expect(one.hasPrefix("1") && two.hasPrefix("2") && most.hasPrefix("12"), "\(one) · \(two) · \(most)")
        #expect(one.count > 2 && one.dropFirst(1) != two.dropFirst(1), "«\(one)» y «\(two)»")
        #expect(two.dropFirst(1) == most.dropFirst(2))
        #expect(CrossfadeSetting.text(seconds: 40) == most && CrossfadeSetting.text(seconds: 0) == one)
    }

    @Test("Los textos nuevos están en inglés y en español, con la nota de que es experimental", arguments: ["en", "es"])
    func texts(language: String) throws {
        let bundle = try #require(L10n.bundle.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        func text(_ key: L10n) -> String { bundle.localizedString(forKey: key.rawValue, value: "∅", table: nil) }
        #expect(text(.crossfade) == (language == "es" ? "Fundido entre canciones" : "Crossfade Songs"))
        #expect(text(.settingsPlayback) == (language == "es" ? "Reproducción" : "Playback"))
        #expect(text(.crossfadeDuration) == (language == "es" ? "Duración" : "Duration"))
        let footer = text(.crossfadeFooter)
        #expect(footer.hasPrefix("Experimental") && footer.contains("Apple") && footer.contains(language == "es" ? "no documentada" : "undocumented"))
    }
}

/// La pantalla de Ajustes de verdad, montada en una ventana que no se enseña, leída como la leería VoiceOver.
@MainActor
@Suite("Ajustes: sección «Reproducción»", .alone)
struct CrossfadeSectionTests {
    @MainActor private final class Rig {
        let defaults = UserDefaults.temporary()
        let crossfade: CrossfadeSetting
        let mounted: Mounted

        init(isAvailable: Bool, isOn: Bool = false, textSize: Int? = nil, height: CGFloat = 900) {
            if isOn { defaults.set(true, forKey: CrossfadeSetting.enabledKey) }
            if let textSize { defaults.set(textSize, forKey: TextSize.key) }
            crossfade = CrossfadeSetting(isAvailable: isAvailable, defaults: defaults)
            let model = SettingsModel(
                source: RecordingSource(), animatedArtwork: SwitchSetting(key: SwitchSetting.animatedArtworkKey, defaults: defaults), crossfade: crossfade,
                libraryEditing: SwitchSetting(key: SwitchSetting.libraryEditingKey, defaults: defaults), session: AccountSession(defaults: defaults)
            )
            let scale = CGFloat(textSize ?? 100) / 100
            let view = SettingsView(model: model).modifier(TextSizing(store: defaults)).defaultAppStorage(defaults)
            mounted = Mounted(view, size: CGSize(width: SettingsView.width(textScale: scale), height: height * scale), isAccessible: true)
        }

        var switches: [Mounted.Element] { mounted.elements.filter { ["AXCheckBox", "AXSwitch"].contains($0.role) } }
        var toggle: Mounted.Element? { switches.first { $0.label == L10n.crossfade.text } }
        var slider: Mounted.Element? { mounted.elements.first { $0.role == "AXSlider" && $0.label == L10n.crossfadeDuration.text } }
        var texts: [String] { mounted.elements.flatMap { [$0.label, $0.value] }.filter { !$0.isEmpty } }
        /// Algún texto lo contiene.
        func shows(_ text: String) -> Bool { texts.contains { $0.contains(text) } }
        /// Algún texto es exactamente ese: las cabeceras y los nombres.
        func has(_ text: String) -> Bool { texts.contains(text) }

        /// Encendido o apagado según lo que lee VoiceOver, no según el modelo.
        func isOn(_ element: Mounted.Element?) -> Bool? {
            let selector = NSSelectorFromString("accessibilityValue")
            guard let object = element?.object, object.responds(to: selector) else { return nil }
            return (object.perform(selector)?.takeUnretainedValue() as? NSNumber)?.boolValue
        }
    }

    @Test("Con la función: interruptor apagado, deslizador con el valor dicho y desactivado, cabecera y nota")
    func shownWhenAvailable() async throws {
        let rig = Rig(isAvailable: true)
        defer { rig.mounted.close() }
        #expect(await rig.mounted.until { rig.toggle != nil && rig.slider != nil }, "\(rig.texts)")
        let toggle = try #require(rig.toggle), slider = try #require(rig.slider)
        #expect(rig.isOn(toggle) == false && toggle.isEnabled)
        #expect(slider.value == CrossfadeSetting.text(seconds: 6), "\(slider.value)")
        #expect(!slider.isEnabled, "apagado, la duración se ve pero no se cambia")
        #expect(rig.has(L10n.settingsPlayback.text), "\(rig.texts)")
        #expect(rig.shows(L10n.crossfadeFooter.text), "\(rig.texts)")
        #expect(rig.switches.count == 5 && rig.switches.allSatisfy { !$0.label.isEmpty }, "\(rig.switches.map(\.label))")
    }

    @Test("Sin la función, la sección no existe: ni interruptor, ni deslizador, ni cabecera, ni nota")
    func hiddenWhenUnavailable() async {
        // Aunque la preferencia estuviera encendida de antes.
        let rig = Rig(isAvailable: false, isOn: true)
        defer { rig.mounted.close() }
        #expect(await rig.mounted.until { rig.switches.count == 4 }, "\(rig.switches.map(\.label))")
        await rig.mounted.settle()
        #expect(rig.toggle == nil && rig.slider == nil)
        #expect(!rig.mounted.elements.contains { $0.role == "AXSlider" })
        #expect(!rig.shows(L10n.crossfade.text) && !rig.has(L10n.settingsPlayback.text) && !rig.has(L10n.crossfadeDuration.text), "\(rig.texts)")
        #expect(!rig.shows(L10n.crossfadeFooter.text))
        #expect(rig.switches.count == 4, "\(rig.switches.map(\.label))")
    }

    @Test("Pulsar el interruptor lo enciende, lo guarda y activa el deslizador; otra vez, lo apaga")
    func pressingTheSwitch() async throws {
        let rig = Rig(isAvailable: true)
        defer { rig.mounted.close() }
        var heard: [Double?] = []
        rig.crossfade.onChange = { heard.append($0) }
        #expect(await rig.mounted.until { rig.toggle != nil })
        try #require(rig.toggle).press()
        #expect(await rig.mounted.until { rig.crossfade.isOn && rig.isOn(rig.toggle) == true && rig.slider?.isEnabled == true })
        #expect(rig.defaults.object(forKey: CrossfadeSetting.enabledKey) as? Bool == true)
        #expect(heard == [6])
        try #require(rig.toggle).press()
        #expect(await rig.mounted.until { !rig.crossfade.isOn && rig.isOn(rig.toggle) == false && rig.slider?.isEnabled == false })
        #expect(heard == [6, nil])
    }

    @Test("El deslizador va de segundo en segundo, dice el valor con su unidad y no sale de 1 a 12")
    func adjustingTheSlider() async throws {
        let rig = Rig(isAvailable: true, isOn: true)
        defer { rig.mounted.close() }
        #expect(await rig.mounted.until { rig.slider?.isEnabled == true })
        try #require(rig.slider).increment()
        #expect(await rig.mounted.until { rig.crossfade.seconds == 7 && rig.slider?.value == CrossfadeSetting.text(seconds: 7) }, "\(rig.crossfade.seconds) \(rig.slider?.value ?? "-")")
        #expect(rig.defaults.object(forKey: CrossfadeSetting.secondsKey) as? Double == 7)
        for _ in 0..<8 { try #require(rig.slider).increment() }
        #expect(await rig.mounted.until { rig.crossfade.seconds == 12 && rig.slider?.value == CrossfadeSetting.text(seconds: 12) })
        for _ in 0..<15 { try #require(rig.slider).decrement() }
        #expect(await rig.mounted.until { rig.crossfade.seconds == 1 && rig.slider?.value == CrossfadeSetting.text(seconds: 1) })
    }

    @Test("El tamaño del texto es un solo menú con el valor a la vista, activado también al 100 %, y su sección lleva cabecera", arguments: [(100, 100), (200, 200), (137, 125)])
    func textSizeIsAMenu(saved: Int, shown: Int) async throws {
        let rig = Rig(isAvailable: true, textSize: saved)
        defer { rig.mounted.close() }
        var control: Mounted.Element? { rig.mounted.elements.first { $0.label == L10n.settingsTextSize.text && $0.role != "AXStaticText" } }
        #expect(await rig.mounted.until { control != nil }, "\(rig.texts)")
        let menu = try #require(control)
        #expect(menu.isEnabled && menu.value == TextSize.name(shown), "\(menu.role) «\(menu.value)»")
        #expect(rig.has(L10n.settingsText.text), "\(rig.texts)")
        #expect(rig.has(L10n.settingsTextShortcuts.text(TextSize.name(100))), "el pie escribe el 100 % como el menú")
        #expect(!rig.has(L10n.decreaseTextSize.text) && !rig.has(L10n.actualTextSize.text), "sin un botón por orden, que al 100 % salían apagados")
    }

    @Test("Al 100 %, la ventana recién abierta enseña los Ajustes enteros, con la sección nueva y sin ella", arguments: [true, false])
    func fitsWithoutScrolling(isAvailable: Bool) async throws {
        let height = SettingsView.idealHeight(hasCrossfade: isAvailable)
        let rig = Rig(isAvailable: isAvailable, height: height)
        defer { rig.mounted.close() }
        #expect(await rig.mounted.until { rig.switches.count == (isAvailable ? 5 : 4) })
        await rig.mounted.settle()
        let scroll = try #require(rig.mounted.views(NSScrollView.self).first), content = try #require(scroll.documentView)
        print("Ajustes, \(L10n.settingsPlayback.text): \(content.frame.height) de \(height)")
        #expect(content.frame.height <= scroll.contentSize.height, "mide \(content.frame.height) y caben \(scroll.contentSize.height)")
    }

    @Test("En una pantalla más baja la ventana se abre con lo que cabe, y en una alta, con lo que mide", arguments: [
        (600.0, 600.0), (899.0, 899.0), (900.0, 900.0), (1400.0, 900.0),
    ])
    func openingHeight(display: Double, expected: Double) {
        let ideal = CGSize(width: 500, height: SettingsView.idealHeight(hasCrossfade: true))
        #expect(SettingsView.openingSize(ideal: ideal, displayHeight: display) == CGSize(width: 500, height: expected))
    }

    @Test("En una ventana más baja que los Ajustes se llega al final desplazando")
    func shortWindowScrolls() async throws {
        let rig = Rig(isAvailable: true, height: 600)
        defer { rig.mounted.close() }
        #expect(await rig.mounted.until { !rig.switches.isEmpty })
        await rig.mounted.settle()
        let scroll = try #require(rig.mounted.views(NSScrollView.self).first), content = try #require(scroll.documentView)
        #expect(content.frame.height > scroll.contentSize.height, "mide \(content.frame.height) y caben \(scroll.contentSize.height)")
    }

    @Test("Con el texto ampliado sigue todo: nombres, valor y nota", arguments: [150, 200])
    func largerText(percent: Int) async throws {
        let rig = Rig(isAvailable: true, isOn: true, textSize: percent)
        defer { rig.mounted.close() }
        #expect(await rig.mounted.until { rig.toggle != nil && rig.slider?.isEnabled == true }, "\(rig.texts)")
        #expect(rig.slider?.value == CrossfadeSetting.text(seconds: 6))
        #expect(rig.shows(L10n.crossfadeFooter.text) && rig.has(L10n.settingsPlayback.text))
    }
}
