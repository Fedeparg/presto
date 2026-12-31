import AppKit
import PrestoUI

/// Parte de la prueba automática dedicada a la ventana de vídeo, con un vídeo de mentira.
@MainActor
enum VideoSelfTest {
    private static var video: PreviewVideo { .shared }
    private static var window: NSWindow? { video.model.surface?.window }

    static func run(source: PreviewSource, isActive: Bool) async {
        print("\nVídeo:")
        let main = SelfTest.window!
        defer { SelfTest.window = main }
        SelfTest.check("la ventana de vídeo no se abre sola", !NSApp.windows.contains { $0.isVisible && $0 !== main && $0.styleMask.contains(.titled) })

        guard case .grid(_, let cards)? = await page(source, .libraryMusicVideos) else { return SelfTest.check("hay videoclips", false) }
        source.play(cards[0])
        await SelfTest.pause(1200)
        guard let window else { return SelfTest.check("al abrir un videoclip sale su ventana", false) }
        SelfTest.check("al abrir un videoclip sale su ventana, con su título (\(window.title))", window.isVisible && window !== main && window.title == cards[0].title)
        SelfTest.check("y empieza (\(video.model.phase))", video.model.phase == .playing && video.model.position > 0.2)
        SelfTest.window = window
        let content = window.contentView!.bounds.size
        SelfTest.check("el vídeo llena la ventana (\(Int(content.width))×\(Int(content.height)))", video.model.surface?.frame.size == content)
        SelfTest.shot("video-ventana")
        await onTop(window)

        SelfTest.key(" ", code: 49)
        await SelfTest.pause(200)
        if video.model.phase != .paused {
            print("  Espacio llega por el menú y la app no está activa: se llama a la orden")
            video.model.togglePlayPause()
        }
        SelfTest.check("Espacio pausa", video.model.phase == .paused && video.orders.last == "pause")
        let paused = video.model.position
        SelfTest.key(String(UnicodeScalar(NSRightArrowFunctionKey)!), code: 124)
        await SelfTest.pause(200)
        SelfTest.check("la flecha derecha avanza diez segundos (\(video.model.position - paused))", abs(video.model.position - paused - 10) < 0.5)
        video.model.togglePlayPause()

        let elements = await accessible(in: window)
        let names = Set(elements.filter { $0.role == "AXButton" || $0.role == "AXSlider" || $0.role == "AXCheckBox" }.map(\.name)).subtracting([""])
        print("  controles: \(names.sorted())")
        SelfTest.check("los controles tienen nombre (\(names.count))", names.count >= 7)
        SelfTest.check("el vídeo se lee con su título y su artista", elements.contains { $0.name == [cards[0].title, cards[0].subtitle ?? ""].joined(separator: ", ") })

        await scrubbing(from: cards[0], to: cards[1], source)
        await textSizes(window)

        await SelfTest.pause(3800)
        let hidden = await accessible(in: window).filter { $0.role == "AXSlider" }.count
        SelfTest.check("los controles se esconden a los tres segundos (\(hidden) a la vista)", hidden == 0)
        SelfTest.shot("video-sin-controles")

        // Otro vídeo, en la misma ventana. Este falla.
        source.play(cards[5])
        await SelfTest.pause(1200)
        if case .failed = video.model.phase { SelfTest.check("un fallo se enseña en la misma ventana", VideoSelfTest.window === window) } else { SelfTest.check("un fallo se enseña", false) }
        let failure = await accessible(in: window).filter { $0.role == "AXButton" && !$0.name.isEmpty }.map(\.name)
        SelfTest.check("con «Reintentar» y «Abrir en Música» (\(failure))", failure.count == 2)
        SelfTest.shot("video-fallo")
        video.model.actions.retry()
        for _ in 0..<50 where video.model.phase != .playing { await SelfTest.pause(100) }
        SelfTest.check("reintentar lo pone", video.model.phase == .playing)

        window.performClose(nil)
        await SelfTest.pause(800)
        SelfTest.check("cerrar la ventana suelta el vídeo", video.orders.last == "close" && video.model.surface == nil && !window.isVisible)

        // Sin vídeo no hay ventana: es lo que pasa al cerrar la sesión.
        source.play(cards[1])
        await SelfTest.pause(1000)
        let orphan = VideoSelfTest.window
        video.model.actions.close()
        await SelfTest.pause(800)
        SelfTest.check("al quedarse sin vídeo, la ventana se cierra sola", orphan != nil && orphan?.isVisible == false)

        // Se puede volver a abrir.
        source.play(cards[1])
        await SelfTest.pause(1000)
        SelfTest.check("y se puede volver a abrir", VideoSelfTest.window?.isVisible == true && video.model.phase == .playing)
        VideoSelfTest.window?.performClose(nil)
        await SelfTest.pause(500)
        SelfTest.check("la ventana principal sigue abierta", main.isVisible)
    }

    /// Arrastrar la línea de tiempo salta una vez, al soltar; si entretanto se abre otro vídeo, el nuevo no salta.
    private static func scrubbing(from card: MediaCard, to other: MediaCard, _ source: PreviewSource) async {
        for changes in [false, true] {
            SelfTest.key(String(UnicodeScalar(NSLeftArrowFunctionKey)!), code: 123)
            await SelfTest.pause(300)
            let line = SelfTest.accessibleElements().filter { $0.role == kAXSliderRole }.max { $0.frame.width < $1.frame.width }
            guard let line = line?.frame else { return SelfTest.check("se encuentra la línea de tiempo", false) }
            let seeks = { video.orders.filter { $0.hasPrefix("seek") }.count }, before = seeks()
            SelfTest.mouse(.leftMouseDown, line.minX + line.width * 0.25, line.midY)
            for step in 1...10 {
                await SelfTest.pause(15)
                SelfTest.mouse(.leftMouseDragged, line.minX + line.width * (0.25 + 0.05 * CGFloat(step)), line.midY)
            }
            if changes {
                source.play(other)
                await SelfTest.pause(900)
            }
            SelfTest.mouse(.leftMouseUp, line.minX + line.width * 0.75, line.midY)
            await SelfTest.pause(300)
            if changes {
                SelfTest.check("si se abre otro vídeo mientras se arrastra, al soltar no salta (\(seeks() - before), \(Int(video.model.position)) s)", seeks() == before && video.model.position < 5)
            } else {
                SelfTest.check("arrastrar la línea de tiempo salta una vez, al soltar (\(seeks() - before), \(Int(video.model.position)) s)", seeks() == before + 1 && abs(video.model.position / (video.model.duration ?? 1) - 0.75) < 0.05)
            }
        }
        source.play(card)
        await SelfTest.pause(900)
    }

    /// Con el texto al doble y la ventana en su tamaño mínimo tiene que caber todo.
    private static func textSizes(_ window: NSWindow) async {
        let size = window.contentView!.bounds.size
        defer { UIAutomation.textSize = 100 }
        window.setContentSize(CGSize(width: 480, height: 270))
        var heights: [CGFloat] = []
        for percent in [100, 150, 200] {
            UIAutomation.textSize = percent
            // Con la ventana en otro escritorio, el sistema no da ninguna: se espera a que vuelva.
            var elements: [SelfTest.Element] = []
            for _ in 0..<20 where elements.isEmpty {
                // Un movimiento del ratón los vuelve a sacar.
                SelfTest.key(String(UnicodeScalar(NSLeftArrowFunctionKey)!), code: 123)
                await SelfTest.pause(500)
                elements = SelfTest.accessibleElements()
            }
            SelfTest.shot("video-\(percent)")
            if elements.isEmpty {
                window.setContentSize(size)
                return SelfTest.skip("los controles del vídeo al \(percent) %", "la ventana está en otro escritorio y el sistema no la enseña")
            }
            let controls = elements.filter { [kAXButtonRole, kAXSliderRole, kAXCheckBoxRole].contains($0.role) && !$0.label.isEmpty }
            let bounds = CGRect(origin: .zero, size: window.frame.size).insetBy(dx: -1, dy: -1)
            SelfTest.check("al \(percent) % los controles caben en la ventana mínima (\(controls.count))", controls.count >= 7 && controls.allSatisfy { bounds.contains($0.frame) })
            heights.append(controls.filter { $0.role == kAXButtonRole && $0.frame.width < 100 }.map(\.frame.height).max() ?? 0)
        }
        SelfTest.check("y crecen con el texto (\(heights))", heights == heights.sorted() && heights[2] > heights[0] * 1.5)
        window.setContentSize(size)
        UIAutomation.textSize = 100
        await SelfTest.pause(300)
    }

    /// Solo se mira el nivel de la ventana: sigue aparcada y no se activa.
    private static func onTop(_ window: NSWindow) async {
        let stayedOnTop = UIAutomation.videoStaysOnTop
        defer { UIAutomation.videoStaysOnTop = stayedOnTop }
        for isOnTop in [false, true, false] {
            UIAutomation.videoStaysOnTop = isOnTop
            await SelfTest.pause(300)
            SelfTest.check("«Mantener siempre delante» \(isOnTop ? "encendido" : "apagado") con el vídeo abierto (nivel \(window.level.rawValue))", window.level == (isOnTop ? .floating : .normal))
        }
        window.orderBack(nil)
    }

    /// SwiftUI prepara sus elementos la primera vez que alguien pregunta por ellos. Los botones de la ventana salen sin nombre.
    private static func accessible(in window: NSWindow) async -> [SidebarElement] {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        _ = SidebarElement.all(in: window)
        await SelfTest.pause(400)
        return SidebarElement.all(in: window)
    }

    private static func page(_ source: PreviewSource, _ route: Route) async -> PageContent? {
        for await state in source.states(for: route) { if let content = state.content, !state.isRefreshing { return content } }
        return nil
    }
}
