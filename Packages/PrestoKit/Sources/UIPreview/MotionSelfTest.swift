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
    /// El de la cabecera, en una página que solo tiene ese.
    private static var video: MotionSettings.Video? { settings.videos.first }
    private static var decoders: Set<pid_t> = []

    static func run() async {
        print("\nCarátulas animadas:")
        settings.treatsAppAsActive = true
        // La ventana está detrás: quien use el Mac puede taparla en cualquier momento.
        UIAutomation.ignoresOcclusion = true
        UIAutomation.isWindowVisible = true
        defer {
            UIAutomation.ignoresOcclusion = false
            print("  avisos de ventana tapada que se han pasado por alto: \(UIAutomation.ignoredOcclusions)")
        }
        defer { settings.treatsAppAsActive = false }
        let systemPower = settings.readLowPower
        defer { settings.readLowPower = systemPower }
        // Se genera antes, para no medirlo. Generarlo usa el codificador del sistema.
        _ = await PreviewMotion.video(for: MotionSource(kind: .album, id: PreviewMotion.id))
        _ = await PreviewMotion.video(for: MotionSource(kind: .artist, id: PreviewMotion.id))
        decoders = Set(MemoryProbe.pids(named: "VTDecoderXPCService"))

        UIAutomation.open(.album(id: "93", library: false))
        await SelfTest.pause(2500)
        let before = MemoryProbe.footprintMB()
        let idle = await cpu(seconds: 4)
        SelfTest.check("un álbum sin vídeo no arranca nada", video == nil)

        UIAutomation.open(.album(id: PreviewMotion.id, library: false))
        await wait(5000) { SelfTest.last("page.paint")?.detail.hasPrefix("album:\(PreviewMotion.id)") == true }
        SelfTest.check("la página se pinta sin esperar al vídeo", video == nil)
        // Lo que hace VoiceOver al conectarse: sin ello SwiftUI no construye su árbol.
        voiceOver(isOn: true)
        await SelfTest.pause(300)
        // El árbol se monta poco a poco: vale cuando dos lecturas seguidas dan lo mismo, si aún no hay vídeo.
        var still = accessibilityElements()
        for _ in 0..<15 {
            await SelfTest.pause(100)
            let next = accessibilityElements()
            guard video == nil, next != still else { break }
            still = next
        }
        guard settings.isEnabled else {
            await SelfTest.pause(3000)
            SelfTest.check("apagadas, no hay vídeo", video == nil)
            return
        }
        await wait(5000) { (video?.seconds ?? 0) > 0.1 }
        SelfTest.check("el vídeo arranca", video?.isPlaying == true)
        await SelfTest.pause(700)
        let first = video?.seconds ?? 0
        SelfTest.shot("motion-1")
        await SelfTest.pause(500)
        let second = video?.seconds ?? 0
        SelfTest.shot("motion-2")
        SelfTest.check("avanza (\(text(first)) → \(text(second)) s)", second != first)
        // Algo más de una vuelta: el tiempo tiene que haber retrocedido y seguir corriendo.
        var last = second, wraps = 0
        for _ in 0..<40 {
            await SelfTest.pause(100)
            let now = video?.seconds ?? 0
            if now < last { wraps += 1 }
            last = now
        }
        SelfTest.check("vuelve a empezar sola (\(wraps) vez en 4 s; dura \(text(PreviewMotion.seconds)) s)", wraps >= 1 && video?.isPlaying == true)
        let moving = accessibilityElements()
        if still.isEmpty || moving.isEmpty {
            print("  sin comprobar VoiceOver: la ventana está en otro escritorio y el sistema no la enseña")
        } else {
            let artworks = moving.filter { $0.hasPrefix("AXImage") && ($0.contains("Artwork for") || $0.contains("Carátula de")) }
            SelfTest.check("VoiceOver encuentra una sola carátula, con su nombre (\(moving.count) elementos)", artworks.count == 1)
            SelfTest.check("el vídeo no añade elementos (\(still.count) sin él, \(moving.count) con él)", still.count == moving.count)
        }
        voiceOver(isOn: false)
        let playing = await cpu(seconds: 4)
        print("  memoria: \(text(before)) MB sin vídeo, \(text(MemoryProbe.footprintMB())) MB con él, y \(text(decoderMB)) MB del decodificador")
        print("  procesador: \(text(idle)) ms por segundo sin vídeo, \(text(playing)) con él")

        SelfTest.scrollPage(to: 1200)
        await SelfTest.pause(500)
        SelfTest.check("al salir de pantalla se para", video?.isPlaying != true)
        await SelfTest.pause(2500)
        SelfTest.check("y a los dos segundos se suelta", video == nil)
        print("  memoria tras soltarlo: \(text(MemoryProbe.footprintMB())) MB y \(text(decoderMB)) MB del decodificador")
        SelfTest.scrollPage(to: 0)
        await wait(4000) { video?.isPlaying == true }
        SelfTest.check("al volver arriba se mueve otra vez", video?.isPlaying == true)

        UIAutomation.isWindowVisible = false
        await SelfTest.pause(500)
        SelfTest.check("con la ventana oculta se para", video?.isPlaying != true)
        await SelfTest.pause(2500)
        SelfTest.check("y se suelta", video == nil)
        UIAutomation.isWindowVisible = true
        await wait(4000) { video?.isPlaying == true }
        SelfTest.check("al volver a verse se mueve", video?.isPlaying == true)

        UIAutomation.open(.artist(id: PreviewMotion.id, library: false))
        await wait(5000) { video?.size.width == 1024 }
        SelfTest.check("la cabecera del artista sustituye a la del álbum", settings.videos.map(\.size.width) == [1024])
        await SelfTest.pause(3000)
        SelfTest.shot("motion-artista")
        print("  memoria con la del artista: \(text(MemoryProbe.footprintMB())) MB y \(text(decoderMB)) MB del decodificador")
        UIAutomation.open(.album(id: "93", library: false))
        await SelfTest.pause(1500)
        SelfTest.check("en una página sin vídeo no queda ninguno", video == nil)

        UIAutomation.goBack()
        await wait(5000) { video?.isPlaying == true }
        SelfTest.check("volver atrás la pone en marcha", video?.isPlaying == true)

        await brakes()

        UIAutomation.select(section: .home)
        await wait(6000) { settings.videos.count >= 3 && settings.videos.allSatisfy(\.isPlaying) }
        SelfTest.check("en Inicio se mueven a la vez todas las mezclas a la vista (\(settings.videos.count))", settings.videos.count >= 3 && settings.videos.allSatisfy(\.isPlaying))
        await SelfTest.pause(1500)
        SelfTest.shot("motion-inicio")
        print("  memoria con las de Inicio: \(text(MemoryProbe.footprintMB())) MB y \(text(decoderMB)) MB del decodificador")
        SelfTest.scrollPage(to: 1200)
        await SelfTest.pause(3000)
        SelfTest.check("al bajar en Inicio se sueltan todas", settings.videos.isEmpty)
        SelfTest.scrollPage(to: 0)
        await wait(4000) { settings.videos.count >= 3 }

        power(isLow: true)
        await wait(3000) { settings.videos.isEmpty }
        SelfTest.check("en bajo consumo se funden y se sueltan", settings.videos.isEmpty)
        power(isLow: false)

        // El aviso llega en una página sin ninguna carátula animada: tiene que valer igual.
        UIAutomation.select(section: .search)
        await SelfTest.pause(800)
        power(isLow: true)
        UIAutomation.open(.album(id: PreviewMotion.id, library: false))
        await SelfTest.pause(2500)
        SelfTest.check("el bajo consumo activado en Buscar vale en el álbum que se abre después", settings.videos.isEmpty)
        UIAutomation.select(section: .search)
        await SelfTest.pause(800)
        power(isLow: false)
        UIAutomation.open(.album(id: PreviewMotion.id, library: false))
        await wait(5000) { video?.isPlaying == true }
        SelfTest.check("y al quitarlo en Buscar, vuelve a moverse", video?.isPlaying == true)

        // Un fundido interrumpido a medias: el vídeo sigue, sin empezar de nuevo ni soltarse después.
        await SelfTest.pause(1200)
        let interrupted = video?.seconds ?? 0
        power(isLow: true)
        await SelfTest.pause(100)
        power(isLow: false)
        await SelfTest.pause(900)
        let resumed = video?.seconds ?? 0
        SelfTest.check("un fundido interrumpido sigue donde estaba (\(text(interrupted)) → \(text(resumed)) s)", resumed > interrupted && video?.isPlaying == true)
        settings.relieveMemory()
        await SelfTest.pause(1000)
        SelfTest.check("un aviso de memoria la suelta y no vuelve", video == nil)
        let after = await cpu(seconds: 4)
        print("  procesador tras soltarla: \(text(after)) ms por segundo")
    }

    /// Con otra app delante: frena en un segundo, se suelta a los cinco y al volver sigue donde estaba.
    private static func brakes() async {
        // Con imagen: antes del primer fotograma no hay nada que frenar y se para sin más.
        await wait(3000) { video?.rate == 1 && (video?.seconds ?? 0) > 0.3 }
        settings.treatsAppAsActive = false
        var speeds: [Double] = []
        for _ in 0..<14 {
            speeds.append(video?.rate ?? -1)
            await SelfTest.pause(100)
        }
        print("  velocidad al irse:", speeds.map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: " "))
        let isGradual = zip(speeds, speeds.dropFirst()).allSatisfy { $0 >= $1 } && speeds.count { $0 > 0 && $0 < 1 } >= 5
        SelfTest.check("con otra app delante frena poco a poco hasta pararse", isGradual && speeds.last == 0)
        let stopped = video?.seconds ?? -1

        settings.treatsAppAsActive = true
        speeds = []
        for _ in 0..<14 {
            speeds.append(video?.rate ?? -1)
            await SelfTest.pause(100)
        }
        print("  velocidad al volver:", speeds.map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: " "))
        let isGradualUp = zip(speeds, speeds.dropFirst()).allSatisfy { $0 <= $1 } && speeds.count { $0 > 0 && $0 < 1 } >= 5
        SelfTest.check("y al volver arranca igual", isGradualUp && speeds.last == 1)

        settings.treatsAppAsActive = false
        await SelfTest.pause(1500)
        let left = video?.seconds ?? -1
        await SelfTest.pause(1500)
        SelfTest.check("parado de verdad (de \(text(stopped)) a \(text(left)) s), y sigue a la vista", video?.seconds == left && left >= 0)
        await SelfTest.pause(4500)
        SelfTest.check("si se sigue en la otra app, se suelta", settings.videos.isEmpty)
        settings.treatsAppAsActive = true
        await wait(4000) { (video?.rate ?? 0) > 0 }
        let back = video?.seconds ?? -1
        SelfTest.check("y al volver retoma el mismo punto (\(text(left)) → \(text(back)) s)", abs(back - left) < 0.3)
        await wait(3000) { video?.rate == 1 }
        SelfTest.check("hasta la velocidad normal", video?.rate == 1)
    }

    /// La orden que manda VoiceOver es de una API antigua sin sustituto: por nombre, para no dejar un aviso al compilar.
    private static func voiceOver(isOn: Bool) {
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: isOn), with: "AXEnhancedUserInterface")
    }

    /// Como el aviso del sistema al activar o quitar el modo de bajo consumo.
    private static func power(isLow: Bool) {
        settings.readLowPower = { isLow }
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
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
            // Entre los botones de la ventana aparece a veces uno del sistema que no se deja leer.
            guard let role = value(element, kAXRoleAttribute) as? String else { return }
            found.append("\(role) \(value(element, kAXDescriptionAttribute) as? String ?? "")")
            for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, depth: depth + 1) }
        }
        // Con la ventana en otro escritorio el sistema da a veces la propia app en su lugar, que se
        // contiene a sí misma: eso no es la ventana y no se lee.
        for window in value(AXUIElementCreateApplication(getpid()), kAXWindowsAttribute) as? [AXUIElement] ?? []
        where value(window, kAXRoleAttribute) as? String == kAXWindowRole { visit(window, depth: 0) }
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
