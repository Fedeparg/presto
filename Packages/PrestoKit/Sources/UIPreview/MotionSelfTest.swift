import AppKit
import Foundation
import Metrics
import PrestoUI

/// Prueba de las carátulas animadas con un vídeo generado en local: que se mueven, que vuelven a
/// empezar, que se sueltan cuando no se ven y lo que cuestan. Con `PRESTO_ANIMATED_ARTWORK=0`
/// comprueba lo contrario: que no hay ninguna. `PRESTO_SELFTEST_ONLY=motion`.
@MainActor
enum MotionSelfTest {
    private static var settings: MotionSettings { .shared }
    private static var decoders: Set<pid_t> = []

    static func run() async {
        print("\nCarátulas animadas:")
        settings.treatsAppAsActive = true
        UIAutomation.isWindowVisible = true
        defer { settings.treatsAppAsActive = false }
        // Se genera antes, para no medirlo. Generarlo usa el codificador del sistema.
        _ = await PreviewMotion.video(for: MotionSource(kind: .album, id: PreviewMotion.id))
        _ = await PreviewMotion.video(for: MotionSource(kind: .artist, id: PreviewMotion.id))
        decoders = Set(MemoryProbe.pids(named: "VTDecoderXPCService"))

        UIAutomation.open(.album(id: "93", library: false))
        await SelfTest.pause(2500)
        let before = MemoryProbe.footprintMB()
        let idle = await cpu(seconds: 4)
        SelfTest.check("un álbum sin vídeo no arranca nada", settings.activeVideo == nil)

        UIAutomation.open(.album(id: PreviewMotion.id, library: false))
        await wait(5000) { SelfTest.last("page.paint")?.detail.hasPrefix("album:\(PreviewMotion.id)") == true }
        SelfTest.check("la página se pinta sin esperar al vídeo", settings.activeVideo == nil)
        // Lo que hace VoiceOver al conectarse: sin ello SwiftUI no construye su árbol.
        let voiceOver = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApp.accessibilitySetValue(true, forAttribute: voiceOver)
        await SelfTest.pause(300)
        let still = accessibilityElements()
        guard settings.isEnabled else {
            await SelfTest.pause(3000)
            SelfTest.check("apagadas, no hay vídeo", settings.activeVideo == nil)
            return
        }
        await wait(5000) { (settings.activeVideo?.seconds ?? 0) > 0.1 }
        SelfTest.check("el vídeo arranca", settings.activeVideo?.isPlaying == true)
        await SelfTest.pause(700)
        let first = settings.activeVideo?.seconds ?? 0
        SelfTest.shot("motion-1")
        await SelfTest.pause(500)
        let second = settings.activeVideo?.seconds ?? 0
        SelfTest.shot("motion-2")
        SelfTest.check("avanza (\(text(first)) → \(text(second)) s)", second != first)
        // Algo más de una vuelta: el tiempo tiene que haber retrocedido y seguir corriendo.
        var last = second, wraps = 0
        for _ in 0..<40 {
            await SelfTest.pause(100)
            let now = settings.activeVideo?.seconds ?? 0
            if now < last { wraps += 1 }
            last = now
        }
        SelfTest.check("vuelve a empezar sola (\(wraps) vez en 4 s; dura \(text(PreviewMotion.seconds)) s)", wraps >= 1 && settings.activeVideo?.isPlaying == true)
        let moving = accessibilityElements()
        if still.isEmpty || moving.isEmpty {
            print("  sin comprobar VoiceOver: la ventana está en otro escritorio y el sistema no la enseña")
        } else {
            let artworks = moving.filter { $0.hasPrefix("AXImage") && ($0.contains("Artwork for") || $0.contains("Carátula de")) }
            SelfTest.check("VoiceOver encuentra una sola carátula, con su nombre (\(moving.count) elementos)", artworks.count == 1)
            SelfTest.check("el vídeo no añade elementos (\(still.count) sin él, \(moving.count) con él)", still.count == moving.count)
        }
        NSApp.accessibilitySetValue(false, forAttribute: voiceOver)
        let difference = moving.difference(from: still)
        if !difference.isEmpty { print("  cambia:", difference.map { "\($0)" }, "junto a", moving.firstIndex { $0.contains("Artwork for") } ?? -1) }
        let playing = await cpu(seconds: 4)
        print("  memoria: \(text(before)) MB sin vídeo, \(text(MemoryProbe.footprintMB())) MB con él, y \(text(decoderMB)) MB del decodificador")
        print("  procesador: \(text(idle)) ms por segundo sin vídeo, \(text(playing)) con él")

        SelfTest.scrollPage(to: 1200)
        await SelfTest.pause(500)
        SelfTest.check("al salir de pantalla se para", settings.activeVideo?.isPlaying != true)
        await SelfTest.pause(2500)
        SelfTest.check("y a los dos segundos se suelta", settings.activeVideo == nil)
        print("  memoria tras soltarlo: \(text(MemoryProbe.footprintMB())) MB y \(text(decoderMB)) MB del decodificador")
        SelfTest.scrollPage(to: 0)
        await wait(4000) { settings.activeVideo?.isPlaying == true }
        SelfTest.check("al volver arriba se mueve otra vez", settings.activeVideo?.isPlaying == true)

        UIAutomation.isWindowVisible = false
        await SelfTest.pause(500)
        SelfTest.check("con la ventana oculta se para", settings.activeVideo?.isPlaying != true)
        await SelfTest.pause(2500)
        SelfTest.check("y se suelta", settings.activeVideo == nil)
        UIAutomation.isWindowVisible = true
        await wait(4000) { settings.activeVideo?.isPlaying == true }
        SelfTest.check("al volver a verse se mueve", settings.activeVideo?.isPlaying == true)

        UIAutomation.open(.artist(id: PreviewMotion.id, library: false))
        await wait(5000) { settings.activeVideo?.size.width == 1024 }
        SelfTest.check("la cabecera del artista sustituye a la del álbum", settings.activeVideo?.size.width == 1024)
        await SelfTest.pause(3000)
        SelfTest.shot("motion-artista")
        print("  memoria con la del artista: \(text(MemoryProbe.footprintMB())) MB y \(text(decoderMB)) MB del decodificador")
        UIAutomation.open(.album(id: "93", library: false))
        await SelfTest.pause(1500)
        SelfTest.check("en una página sin vídeo no queda ninguno", settings.activeVideo == nil)

        UIAutomation.goBack()
        await wait(5000) { settings.activeVideo?.isPlaying == true }
        SelfTest.check("volver atrás la pone en marcha", settings.activeVideo?.isPlaying == true)

        UIAutomation.select(section: .home)
        await SelfTest.pause(2000)
        SelfTest.check("en Inicio ninguna tarjeta se mueve sola", settings.activeVideo == nil)
        UIAutomation.simulatesHover = true
        // Lo simulado solo afecta a lo que se pinte a partir de ahora.
        UIAutomation.select(section: .search)
        await SelfTest.pause(800)
        UIAutomation.select(section: .home)
        await wait(5000) { settings.activeVideo?.isPlaying == true }
        SelfTest.check("la mezcla con el ratón encima se mueve", settings.activeVideo?.isPlaying == true)
        await SelfTest.pause(1000)
        SelfTest.shot("motion-mezcla")
        UIAutomation.simulatesHover = false
        // Como al activar «Reducir movimiento» o el bajo consumo: se funde y se suelta.
        settings.powerStateChanged(isLowPower: true)
        await wait(3000) { settings.activeVideo == nil }
        SelfTest.check("en bajo consumo se funde y se suelta", settings.activeVideo == nil)
        settings.powerStateChanged(isLowPower: false)

        UIAutomation.open(.album(id: PreviewMotion.id, library: false))
        await wait(5000) { settings.activeVideo?.isPlaying == true }
        SelfTest.check("y al terminar el bajo consumo vuelve", settings.activeVideo?.isPlaying == true)
        // Un fundido interrumpido a medias: el vídeo sigue, sin empezar de nuevo ni soltarse después.
        await SelfTest.pause(1200)
        let interrupted = settings.activeVideo?.seconds ?? 0
        settings.powerStateChanged(isLowPower: true)
        await SelfTest.pause(100)
        settings.powerStateChanged(isLowPower: false)
        await SelfTest.pause(900)
        let resumed = settings.activeVideo?.seconds ?? 0
        SelfTest.check("un fundido interrumpido sigue donde estaba (\(text(interrupted)) → \(text(resumed)) s)", resumed > interrupted && settings.activeVideo?.isPlaying == true)
        settings.relieveMemory()
        await SelfTest.pause(1000)
        SelfTest.check("un aviso de memoria la suelta y no vuelve", settings.activeVideo == nil)
        let after = await cpu(seconds: 4)
        print("  procesador tras soltarla: \(text(after)) ms por segundo")
    }

    /// Papel y descripción de lo que la app ofrece a VoiceOver, leído con la misma API que usa él.
    private static func accessibilityElements() -> [String] {
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        var found: [String] = []
        func visit(_ element: AXUIElement, depth: Int) {
            guard depth < 60 else { return }
            found.append("\(value(element, kAXRoleAttribute) as? String ?? "") \(value(element, kAXDescriptionAttribute) as? String ?? "")")
            var owner: pid_t = 0
            AXUIElementGetPid(element, &owner)
            if owner != getpid() {
                var path = [CChar](repeating: 0, count: 4096)
                proc_pidpath(owner, &path, 4096)
                print("  de otro proceso:", owner, String(cString: path))
            }
            for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, depth: depth + 1) }
        }
        for window in value(AXUIElementCreateApplication(getpid()), kAXWindowsAttribute) as? [AXUIElement] ?? [] { visit(window, depth: 0) }
        return found
    }

    /// Lo que ocupan los decodificadores que han aparecido durante la prueba.
    private static var decoderMB: Double {
        MemoryProbe.pids(named: "VTDecoderXPCService").filter { !decoders.contains($0) }.reduce(0) { $0 + MemoryProbe.footprintMB(pid: $1) }
    }

    private static func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    private static func cpu(seconds: Int) async -> Double {
        let start = MemoryProbe.cpuMilliseconds()
        await SelfTest.pause(seconds * 1000)
        return (MemoryProbe.cpuMilliseconds() - start) / Double(seconds)
    }

    private static func wait(_ milliseconds: Int, until condition: () -> Bool) async {
        for _ in 0..<(milliseconds / 20) where !condition() { await SelfTest.pause(20) }
    }
}
