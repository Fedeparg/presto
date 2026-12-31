import AppKit
import SwiftUI

/// Tamaño del texto de toda la app, en tantos por ciento. macOS no tiene Dynamic Type: los estilos
/// del sistema (`.body`, `.title3`…) miden siempre lo mismo, así que la ampliación la pone la app.
///
/// Para que una vista la respete:
/// - `.prestoFont(.body)` donde pondría `.font(.body)`. Se elige un estilo del sistema, no un tamaño.
/// - `@TextScaled var height = 46` para lo que depende del texto: alturas de fila, columnas, huecos.
/// - `.prestoLineLimit(1)` donde pondría `.lineLimit(1)`: ampliado, parte la línea antes de cortarla.
enum TextSize {
    static let key = "textSizePercent"
    static let standard = 100
    /// Hasta el 200 % que pide la guía de accesibilidad de Apple. No hay ninguno por debajo del 100 %:
    /// el estilo más pequeño mide 10 puntos, que es el mínimo que marca para macOS.
    static let steps = [100, 110, 125, 150, 175, 200]

    /// El paso más cercano: lo guardado puede venir de otra versión.
    static func normalized(_ percent: Int) -> Int {
        steps.min { abs($0 - percent) < abs($1 - percent) } ?? standard
    }

    /// «125 %».
    static func name(_ percent: Int) -> String { L10n.percent(Double(normalized(percent)) / 100) }

    static func scale(_ percent: Int) -> CGFloat { CGFloat(normalized(percent)) / 100 }

    static func larger(than percent: Int) -> Int? { steps.first { $0 > normalized(percent) } }
    static func smaller(than percent: Int) -> Int? { steps.last { $0 < normalized(percent) } }

    static func percent(in defaults: UserDefaults = .standard) -> Int {
        normalized(defaults.object(forKey: key) as? Int ?? standard)
    }
}

extension EnvironmentValues {
    /// Por cuánto se multiplica el texto. Lo pone `TextSizing` en la raíz de la ventana.
    @Entry var textScale: CGFloat = 1
}

extension View {
    /// Un estilo del sistema al tamaño que ha elegido el usuario.
    func prestoFont(_ font: Font) -> some View { modifier(ScaledFont(font: font)) }

    /// Tope de líneas a tamaño normal. Con el texto ampliado admite dos más: mejor partir que cortar.
    func prestoLineLimit(_ lines: Int) -> some View { modifier(ScaledLineLimit(lines: lines)) }
}

private struct ScaledFont: ViewModifier {
    let font: Font
    @Environment(\.textScale) private var scale

    func body(content: Content) -> some View { content.font(scale == 1 ? font : font.scaled(by: scale)) }
}

private struct ScaledLineLimit: ViewModifier {
    let lines: Int
    @Environment(\.textScale) private var scale

    func body(content: Content) -> some View { content.lineLimit(scale == 1 ? lines : lines + 2) }
}

/// Medida que crece con el texto. Como `@ScaledMetric`, que en macOS no cambia nunca.
@propertyWrapper
struct TextScaled: DynamicProperty {
    @Environment(\.textScale) private var scale
    private let base: CGFloat

    init(wrappedValue: CGFloat) { base = wrappedValue }

    var wrappedValue: CGFloat { (base * scale).rounded() }
}

/// Aplica el tamaño guardado a todo lo que hay dentro y dice cuál es al cambiarlo.
struct TextSizing: ViewModifier {
    @AppStorage private var percent: Int
    private let news: TextSizeNews

    init(store: UserDefaults? = nil, news: TextSizeNews = .shared) {
        _percent = AppStorage(wrappedValue: TextSize.standard, TextSize.key, store: store)
        self.news = news
    }

    func body(content: Content) -> some View {
        content
            .environment(\.textScale, TextSize.scale(percent))
            .onChange(of: percent, initial: true) { old, new in
                if old == new { news.opened(at: new) } else { news.changed(to: new) }
            }
    }

    static func announcement(_ percent: Int) -> String { L10n.textSizeAnnouncement.text(TextSize.name(percent)) }
}

/// Cada ventana se entera del cambio por su cuenta, pero hay que decirlo una sola vez: lo dice la primera. Lo
/// tiene en cuenta también quien cambia el tamaño sin pasar por el menú.
@MainActor
final class TextSizeNews {
    static let shared = TextSizeNews()
    /// Lo último que saben las ventanas abiertas.
    private var known: Int?

    /// Una ventana nueva: lo que hubiera cambiado sin ninguna abierta ya no es noticia.
    func opened(at percent: Int) { known = percent }

    func changed(to percent: Int) {
        guard percent != known else { return }
        known = percent
        Announcer.post(TextSizing.announcement(percent))
    }
}

/// Las órdenes del menú Visualización.
enum TextSizeCommand: CaseIterable {
    case increase, decrease, actual

    var title: L10n {
        switch self {
        case .increase: .increaseTextSize
        case .decrease: .decreaseTextSize
        case .actual: .actualTextSize
        }
    }

    var key: KeyEquivalent {
        switch self {
        case .increase: "+"
        case .decrease: "-"
        case .actual: "0"
        }
    }

    /// «Tamaño real» lleva ⇧⌘0, como en Notas: ⌘0 ya abre la ventana principal, como en Música.
    var modifiers: EventModifiers { self == .actual ? [.command, .shift] : .command }

    /// Adónde lleva desde un tamaño. `nil` si no hay nada que hacer y la orden va desactivada.
    func target(from percent: Int) -> Int? {
        switch self {
        case .increase: TextSize.larger(than: percent)
        case .decrease: TextSize.smaller(than: percent)
        case .actual: TextSize.normalized(percent) == TextSize.standard ? nil : TextSize.standard
        }
    }

    func perform(in defaults: UserDefaults = .standard) {
        if let target = target(from: TextSize.percent(in: defaults)) { defaults.set(target, forKey: TextSize.key) }
    }
}

struct TextSizeMenu: View {
    @AppStorage(TextSize.key) private var percent = TextSize.standard

    var body: some View {
        ForEach(TextSizeCommand.allCases, id: \.self) { command in
            Button(command.title.text) { command.perform() }
                .keyboardShortcut(command.key, modifiers: command.modifiers)
                .disabled(command.target(from: percent) == nil)
        }
    }
}

/// ⌘= amplía igual que ⌘+: en el teclado estadounidense el «+» está en la tecla del «=», con
/// Mayúsculas. Un menú solo admite un atajo por orden, así que este va en la ventana, en un botón
/// que no se ve.
struct TextSizeAlternateKey: View {
    static let key: KeyEquivalent = "="

    var body: some View {
        Button(TextSizeCommand.increase.title.text) {
            Self.command(isShiftDown: NSApp.currentEvent?.modifierFlags.contains(.shift) == true).perform()
        }
        .keyboardShortcut(Self.key, modifiers: .command)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// En el teclado español, y en otros, el «=» es ⇧0: ⇧⌘0 también llega aquí, y antes que al menú.
    /// Con Mayúsculas lo que se ha pulsado es «Tamaño real». Otro botón con ⇧⌘0 no lo resuelve: entre
    /// los dos, SwiftUI no siempre elige el mismo.
    static func command(isShiftDown: Bool) -> TextSizeCommand { isShiftDown ? .actual : .increase }
}

extension Font {
    /// La de los dos textos de `ContentUnavailableView` en macOS, para poder ampliarlos: el sistema
    /// le añade la negrita al título.
    static let unavailable = Font.title3
}
