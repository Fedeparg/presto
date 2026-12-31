import AppKit
import Metrics
import PrestoUI

/// Prueba la barra lateral: orden de las filas, grupo de fijados, selección y cambios que llegan
/// con la app abierta. `PRESTO_SELFTEST_ONLY=sidebar`.
@MainActor
enum SidebarSelfTest {
    /// Filas con los fijados y las carpetas plegados. Los títulos de sección también cuentan.
    enum Row {
        static let home = 1, radio = 3, pins = 5, albums = 8, songs = 9, musicVideos = 10, madeForYou = 11, allPlaylists = 13, favorites = 14, folder = 15
        /// Centro de la fila en la ventana, desde arriba: 32 puntos por fila más el título de «Biblioteca».
        static func y(_ row: Int) -> CGFloat { row < 4 ? 69 + CGFloat(row) * 32 : 228 + CGFloat(row - 5) * 32 }
    }

    private static let expandedKey = "sidebar.pins.expanded"

    static func prepare() { UserDefaults.standard.set(false, forKey: expandedKey) }

    static func run(source: PreviewSource, isActive: Bool) async {
        print("\nBarra lateral:")
        for (row, route) in [(Row.musicVideos, Route.libraryMusicVideos), (Row.madeForYou, .madeForYou), (Row.allPlaylists, .libraryPlaylists), (Row.pins, .pins), (Row.favorites, .playlist(id: "20", library: true))] {
            SelfTest.openSection(row: row)
            await SelfTest.pause(700)
            SelfTest.check("la fila \(row) abre \(route.name)", UIAutomation.currentRoute == route)
        }

        let collapsed = SelfTest.sidebarTable?.numberOfRows ?? 0
        if isActive {
            // El triángulo del grupo, con la animación de la lista.
            SelfTest.click(x: 18, y: Row.y(Row.pins))
        } else {
            UserDefaults.standard.set(true, forKey: expandedKey)
        }
        await SelfTest.pause(800)
        SelfTest.check("desplegar los fijados enseña \(PreviewData.pins.count) filas más", SelfTest.sidebarTable?.numberOfRows == collapsed + PreviewData.pins.count)
        SelfTest.shot("barra-fijados")

        // El primer fijado es también una playlist de más abajo: solo se marca la fila pulsada.
        SelfTest.openSection(row: Row.pins + 1)
        await SelfTest.pause(700)
        SelfTest.check("un fijado abre su página", UIAutomation.currentRoute == PreviewData.pins[0].route)
        SelfTest.check("y se marca él, no su playlist", SelfTest.sidebarTable?.selectedRowIndexes == [Row.pins + 1])

        // Con el grupo desplegado y algo elegido, llegan cambios de la sincronización.
        source.changeSidebar(playlists: [SidebarPlaylist(id: "nueva", name: "Recién llegada", route: .playlist(id: "99", library: true))] + PreviewData.playlists, pins: Array(PreviewData.sidebarPins.dropLast()))
        await SelfTest.pause(900)
        SelfTest.check("una playlist más y un fijado menos", SelfTest.sidebarTable?.numberOfRows == collapsed + PreviewData.pins.count)
        SelfTest.check("la selección se conserva", SelfTest.sidebarTable?.selectedRowIndexes == [Row.pins + 1])
        SelfTest.shot("barra-cambios")
        source.changeSidebar(playlists: PreviewData.playlists, pins: PreviewData.sidebarPins)
        await SelfTest.pause(900)

        UserDefaults.standard.set(false, forKey: expandedKey)
        await SelfTest.pause(800)
        SelfTest.check("plegarlos las quita", SelfTest.sidebarTable?.numberOfRows == collapsed)
        await keyboard(collapsed: collapsed)
        SelfTest.openSection(row: Row.home)
        await SelfTest.pause(600)
        await bottom()
    }

    /// En la ventana mínima y con el texto al 200 %, la última fila se ve entera por encima de la cuenta.
    private static func bottom() async {
        let textSize = UIAutomation.textSize
        SelfTest.window.setContentSize(CGSize(width: 760, height: 480))
        UIAutomation.textSize = 200
        await SelfTest.pause(900)
        if let table = SelfTest.sidebarTable, let clip = table.enclosingScrollView?.contentView {
            // Varias veces: el alto de las filas que no se han visto es una estimación.
            for _ in 0..<4 {
                clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: CGPoint(x: clip.bounds.minX, y: 1e6), size: clip.bounds.size)).origin)
                table.enclosingScrollView?.reflectScrolledClipView(clip)
                await SelfTest.pause(200)
            }
            let row = table.convert(table.rect(ofRow: table.numberOfRows - 1), to: nil), covered = table.enclosingScrollView?.contentInsets.bottom ?? 0
            SelfTest.check("al 200 % la última fila queda por encima de la cuenta (acaba a \(Int(row.minY)) puntos del borde y la cuenta ocupa \(Int(covered)))", covered > 40 && row.minY >= covered)
        }
        SelfTest.shot("barra-final-760-200")
        UIAutomation.textSize = textSize
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
        await SelfTest.pause(700)
        // Las partes de después buscan las filas donde están al abrir.
        if let table = SelfTest.sidebarTable, let clip = table.enclosingScrollView?.contentView {
            clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: CGPoint(x: clip.bounds.minX, y: -1e6), size: clip.bounds.size)).origin)
            table.enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    /// Lo que la lista del sistema hace con las teclas. Le llegan a ella directamente, así que no hace
    /// falta que la app esté delante.
    private static func keyboard(collapsed: Int) async {
        func press(_ characters: String, code: UInt16) async {
            if let event = SelfTest.keyEvent(characters, code: code) { SelfTest.sidebarTable?.keyDown(with: event) }
            await SelfTest.pause(700)
        }
        let (left, right, down) = (("\u{F702}", UInt16(123)), ("\u{F703}", UInt16(124)), ("\u{F701}", UInt16(125)))
        let outline = SelfTest.sidebarTable as? NSOutlineView
        for (row, name, count) in [(Row.pins, "Fijados", PreviewData.pins.count), (Row.folder, "una carpeta", nil)] {
            SelfTest.openSection(row: row == Row.pins ? Row.radio : row - 1)
            await SelfTest.pause(500)
            await press(down.0, code: down.1)
            SelfTest.check("las flechas llegan a \(name)", outline?.selectedRow == row)
            SelfTest.openSection(row: row)
            await SelfTest.pause(500)
            await press(right.0, code: right.1)
            let added = (outline?.numberOfRows ?? 0) - collapsed
            SelfTest.check("flecha derecha despliega \(name) (\(added) filas)", count.map { added == $0 } ?? (added > 0))
            SelfTest.check("y se anuncia expandido", outline?.isItemExpanded(outline?.item(atRow: row)) == true)
            await press(left.0, code: left.1)
            SelfTest.check("flecha izquierda lo pliega", outline?.numberOfRows == collapsed && outline?.isItemExpanded(outline?.item(atRow: row)) == false)
        }
        SelfTest.openSection(row: Row.home)
        await SelfTest.pause(500)
        await press("r", code: 15)
        SelfTest.check("teclear «r» salta a la primera fila que empieza así (\(outline?.selectedRow ?? -1))", outline?.selectedRow == Row.radio)
    }

    /// Lo que solo se puede probar con la app delante: el ratón y el teclado de verdad, por la ventana.
    static func front(source: PreviewSource) async {
        print("\nCon la app delante:")
        SelfTest.click(x: 90, y: Row.y(Row.madeForYou))
        await SelfTest.pause(900)
        SelfTest.check("un clic en una fila la abre", UIAutomation.currentRoute == .madeForYou)
        SelfTest.check("y la lista se queda con el teclado", SelfTest.window.firstResponder === SelfTest.sidebarTable)
        SelfTest.key("\u{F700}", code: 126)
        await SelfTest.pause(700)
        SelfTest.check("flecha arriba pasa a Vídeos musicales y la abre", SelfTest.sidebarTable?.selectedRow == Row.musicVideos && UIAutomation.currentRoute == .libraryMusicVideos)
        SelfTest.key("\u{F701}", code: 125)
        await SelfTest.pause(900)
        SelfTest.check("flecha abajo vuelve", UIAutomation.currentRoute == .madeForYou)

        let rows = SelfTest.sidebarTable?.numberOfRows ?? 0
        for (name, count) in [("despliega", PreviewData.pins.count), ("pliega", 0)] {
            SelfTest.click(x: 18, y: Row.y(Row.pins))
            await SelfTest.pause(900)
            SelfTest.check("un clic en el triángulo de Fijados los \(name), sin cambiar de página", SelfTest.sidebarTable?.numberOfRows == rows + count && UIAutomation.currentRoute == .madeForYou)
        }

        // Con «Navegación con teclado» activada en el sistema, el tabulador recorre también los botones.
        guard NSApp.isFullKeyboardAccessEnabled else { return SelfTest.skip("el tabulador en la barra lateral", "sin «Navegación con teclado» en el sistema") }
        var path: [String] = []
        while path.count < 14, path.last?.contains(", ") != true {
            SelfTest.key("\t", code: 48)
            await SelfTest.pause(350)
            path.append(focusedName)
        }
        SelfTest.shot("barra-foco-tarjeta")
        SelfTest.check("el tabulador llega de la barra lateral a la primera tarjeta (\(path))", path.last?.contains(", ") == true)
        SelfTest.key(" ", code: 49)
        await SelfTest.pause(900)
        SelfTest.check("y la barra espaciadora la abre (\(UIAutomation.currentRoute?.name ?? "-"))", UIAutomation.currentRoute != .madeForYou)
    }

    private static var focusedName: String {
        (NSApp.accessibilityFocusedUIElement as? NSObject).map { SidebarElement(object: $0).name } ?? "-"
    }

    /// Lo que recorre VoiceOver en la barra lateral y en las rejillas.
    ///
    /// SwiftUI solo monta el árbol de accesibilidad si alguien lo pide, y desde entonces lo mantiene. Afecta
    /// solo a este proceso, pero cambia lo que cuesta todo: va después de las medidas.
    static func accessibility(source: PreviewSource) async {
        print("\nAccesibilidad:")
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        func page(_ row: Int) async -> [SidebarElement] {
            SelfTest.openSection(row: row)
            await SelfTest.pause(900)
            _ = SidebarElement.all(in: SelfTest.window)
            await SelfTest.pause(500)
            return SidebarElement.all(in: SelfTest.window)
        }

        let videos = await page(Row.musicVideos)
        let sidebar = SelfTest.sidebarTable.map { SidebarElement.all(in: $0) } ?? []
        let headings = sidebar.filter { $0.role == "AXHeading" }.map(\.name)
        SelfTest.check("las cabeceras de la barra lateral son las secciones (\(headings))", headings.count == 2)
        let texts = sidebar.filter { $0.role == "AXStaticText" }
        SelfTest.check("cada fila es un solo elemento con su nombre", texts.count + headings.count == SelfTest.sidebarTable?.numberOfRows && texts.allSatisfy { !$0.name.isEmpty })
        let account = videos.first { $0.role == "AXButton" && $0.name == "Laura Ejemplo" }
        SelfTest.check("la cuenta es un botón con su nombre y lo que hace", account?.help.isEmpty == false)
        // Aquí solo se comprueba que se pide abrirla: la ventana la prueba `SettingsSelfTest`.
        var opened = 0
        UIAutomation.openSettings = { opened += 1 }
        account?.press()
        await SelfTest.pause(200)
        UIAutomation.openSettings = nil
        SelfTest.check("pulsar la cuenta abre los Ajustes, sin cambiar de página", opened == 1 && UIAutomation.currentRoute == .libraryMusicVideos)
        source.changeAccount(.unnamed)
        await SelfTest.pause(900)
        let unnamed = SidebarElement.all(in: SelfTest.window).filter { $0.role == "AXButton" && $0.help == account?.help }.map(\.name)
        SelfTest.check("sin nombre, la fila sigue ahí con un texto genérico (\(unnamed))", unnamed.count == 1 && unnamed.first?.isEmpty == false && unnamed.first != "Laura Ejemplo")
        SelfTest.shot("barra-cuenta-sin-nombre")
        source.changeAccount(SidebarAccount(name: "Laura Ejemplo"))

        // La canción de la barra del reproductor también se dice con comas: solo cuentan los de la página.
        let album = PreviewPlayer.shared.model.nowPlaying?.album ?? "-"
        let clips = videos.filter { $0.name.contains(", ") && !$0.name.hasSuffix(", \(album)") }
        let buttons = clips.filter { $0.role == "AXButton" && $0.actions.count == 1 }
        SelfTest.check("cada videoclip es un botón con «Reproducir», y el que no se puede ver no (\(buttons.count) de \(clips.count))", clips.count == 9 && buttons.count == 8)

        /// En el idioma del sistema.
        func isPlay(_ action: String) -> Bool { action == "Reproducir" || action == "Play" }
        let cards = await page(Row.madeForYou).filter { !$0.actions.isEmpty && $0.name.contains(", ") }
        SelfTest.check("cada playlist es un botón con título, autor y «Reproducir» (\(cards.count))", cards.count == 7 && cards.allSatisfy { $0.role == "AXButton" && $0.actions.contains(where: isPlay) })
        SelfTest.check("y sus demás órdenes: \(cards.first?.actions.sorted() ?? [])", cards.allSatisfy { $0.actions.count == 4 })
        let rows = SelfTest.sidebarTable.map { SidebarElement.all(in: $0) } ?? []
        print("  acciones de las filas de la barra lateral: \(Set(rows.flatMap(\.actions)).sorted())")
        let before = PreviewPlayer.shared.model.nowPlaying?.id
        if let card = cards.first, let play = card.actions.firstIndex(where: isPlay) { card.perform(action: play) }
        await SelfTest.pause(300)
        SelfTest.check("la acción reproduce sin abrir la página", PreviewPlayer.shared.model.nowPlaying?.id != before && UIAutomation.currentRoute == .madeForYou)
        cards.first?.press()
        await SelfTest.pause(700)
        SelfTest.check("y pulsarla la abre", UIAutomation.currentRoute != .madeForYou)
    }
}

/// Un elemento tal como lo da el sistema a las tecnologías de asistencia. A diferencia de
/// `AccessibleElement`, también entiende las listas de AppKit, que responden a los atributos antiguos.
@MainActor
struct SidebarElement {
    fileprivate let object: NSObject

    var role: String { text("Role") }
    var help: String { text("Help") }
    /// Los textos se anuncian por su valor y lo demás, por su etiqueta.
    var name: String { text("Label").isEmpty ? text("Value") : text("Label") }
    var actions: [String] { customActions.map(\.name) }

    func press() { if isSwiftUI { object.perform(Selector(("accessibilityPerformPress"))) } }
    func perform(action index: Int) {
        let action = customActions[index]
        if let handler = action.handler { _ = handler() } else if let selector = action.selector { _ = action.target?.perform(selector, with: action) }
    }

    static func all(in root: Any) -> [SidebarElement] { collect(root, depth: 0) }

    private static func collect(_ root: Any, depth: Int) -> [SidebarElement] {
        // Las columnas de una lista repiten sus filas.
        guard depth < 40, let object = root as? NSObject, !(object is NSTableColumn), !(object is NSScroller) else { return [] }
        let element = SidebarElement(object: object)
        let own = object is NSTableView ? nil : (object as? NSView)?.accessibilityChildren()
        let children = own ?? element.value("Children") as? [Any] ?? []
        return [element] + children.flatMap { collect($0, depth: depth + 1) }
    }

    /// Los elementos de SwiftUI responden a los métodos; los de AppKit, a los atributos.
    private var isSwiftUI: Bool { String(describing: type(of: object)).hasPrefix("Accessibility") }
    private var customActions: [NSAccessibilityCustomAction] { isSwiftUI ? value("CustomActions") as? [NSAccessibilityCustomAction] ?? [] : [] }
    private func text(_ name: String) -> String { value(name).map { "\($0)" } ?? "" }

    private func value(_ name: String) -> Any? {
        guard isSwiftUI else { return object.accessibilityAttributeValue(NSAccessibility.Attribute(rawValue: name == "Label" ? "AXDescription" : "AX" + name)) }
        let selector = Selector(("accessibility" + name))
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }
}
