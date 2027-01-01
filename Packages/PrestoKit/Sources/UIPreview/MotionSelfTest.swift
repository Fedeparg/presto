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
            print("  avisos de ventana tapada que se han pasado por alto: \(UIAutomation.ignoredOcclusions)")
        }
        defer { settings.treatsAppAsActive = false }
        // Con el Mac en bajo consumo de verdad no se movería ninguna.
        settings.lowPowerOverride = false
        defer { settings.lowPowerOverride = nil }
        // La canción de mentira acaba a los 70 s de abrir, y al pasar a la siguiente la barra del
        // reproductor bloquea la app (visto el 30-12-2026, también sin carátulas animadas).
        let player = PreviewPlayer.shared.model
        let wasPlaying = player.nowPlaying?.isPlaying == true
        if wasPlaying { player.actions.togglePlayPause?() }
        defer { if wasPlaying { player.actions.togglePlayPause?() } }
        // Se genera antes, para no medirlo. Generarlo usa el codificador del sistema.
        _ = await PreviewMotion.video(for: MotionSource(kind: .album, id: PreviewMotion.id))
        _ = await PreviewMotion.video(for: MotionSource(kind: .artist, id: PreviewMotion.id))
        _ = await PreviewMotion.video(for: MotionSource(kind: .playlist, id: PreviewMotion.mixPrefix, isTall: true))
        _ = await PreviewMotion.video(for: MotionSource(kind: .playlist, id: PreviewMotion.smallMix))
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
            SelfTest.skip("VoiceOver con las carátulas animadas", "la ventana está en otro escritorio y el sistema no la enseña")
        } else {
            let artworks = moving.filter { $0.hasPrefix("AXImage") && ($0.contains("Artwork for") || $0.contains("Ilustración de")) }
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
        await SelfTest.pause(500)
        SelfTest.check("al irse a una página sin vídeo se para", video?.isPlaying != true)
        // La de antes sigue montada, por si se vuelve.
        await SelfTest.pause(2500)
        SelfTest.check("y a los dos segundos se suelta", video == nil)

        UIAutomation.goBack()
        await wait(5000) { video?.isPlaying == true }
        SelfTest.check("volver atrás la pone en marcha", video?.isPlaying == true)

        await brakes()
        await cards()

        UIAutomation.select(section: .home)
        // Cuatro en la fila grande y una en la normal.
        await wait(6000) { settings.videos.count >= 5 && settings.videos.allSatisfy(\.isPlaying) }
        SelfTest.check("en Inicio se mueven a la vez todas las mezclas a la vista (\(settings.videos.count))", settings.videos.count == 5 && settings.videos.allSatisfy(\.isPlaying))
        await wait(4000) { settings.videos.contains { $0.size.width == PreviewMotion.smallSide && $0.isPlaying } }
        SelfTest.check("también la que está en una fila normal", settings.videos.contains { $0.size.width == PreviewMotion.smallSide && $0.isPlaying })
        await SelfTest.pause(1500)
        SelfTest.shot("motion-inicio")
        print("  memoria con las de Inicio: \(text(MemoryProbe.footprintMB())) MB y \(text(decoderMB)) MB del decodificador")
        SelfTest.scrollPage(to: 1200)
        await SelfTest.pause(3000)
        SelfTest.check("al bajar en Inicio se sueltan todas", settings.videos.isEmpty)
        SelfTest.scrollPage(to: 0)
        await wait(4000) { settings.videos.count >= 3 }

        settings.lowPowerOverride = true
        await wait(3000) { settings.videos.isEmpty }
        SelfTest.check("en bajo consumo se funden y se sueltan", settings.videos.isEmpty)
        settings.lowPowerOverride = false

        // El aviso llega en una página sin ninguna carátula animada: tiene que valer igual.
        UIAutomation.select(section: .search)
        await SelfTest.pause(800)
        settings.lowPowerOverride = true
        UIAutomation.open(.album(id: PreviewMotion.id, library: false))
        await SelfTest.pause(2500)
        SelfTest.check("el bajo consumo activado en Buscar vale en el álbum que se abre después", settings.videos.isEmpty)
        UIAutomation.select(section: .search)
        await SelfTest.pause(800)
        settings.lowPowerOverride = false
        UIAutomation.open(.album(id: PreviewMotion.id, library: false))
        await wait(5000) { video?.isPlaying == true }
        SelfTest.check("y al quitarlo en Buscar, vuelve a moverse", video?.isPlaying == true)

        // Un fundido interrumpido a medias: el vídeo sigue, sin empezar de nuevo ni soltarse después.
        await SelfTest.pause(1200)
        let interrupted = video?.seconds ?? 0
        settings.lowPowerOverride = true
        await SelfTest.pause(100)
        settings.lowPowerOverride = false
        await SelfTest.pause(900)
        let resumed = video?.seconds ?? 0
        SelfTest.check("un fundido interrumpido sigue donde estaba (\(text(interrupted)) → \(text(resumed)) s)", resumed > interrupted && video?.isPlaying == true)
        settings.relieveMemory()
        await SelfTest.pause(1000)
        SelfTest.check("un aviso de memoria la suelta y no vuelve", video == nil)
        let after = await cpu(seconds: 4)
        print("  procesador tras soltarla: \(text(after)) ms por segundo")
    }

    /// Una fila de tarjetas normales, todas con vídeo: arrancan escalonadas y solo las que se ven, no
    /// mientras la página se desplaza, y se paran al salir de la vista y con otra app delante.
    private static func cards() async {
        let expected = 6
        func playing() -> Int { settings.videos.count { $0.rate == 1 } }
        UIAutomation.open(.album(id: PreviewMotion.shelfAlbum, library: false))
        // Lo que tarda en soltarse la de la página de antes.
        await SelfTest.pause(3000)
        SelfTest.check("con la fila fuera de la vista no arranca ninguna tarjeta", settings.videos.isEmpty)

        // Dos segundos de ir y venir sin dejar de moverse, pasando por la fila.
        var most = 0
        for step in 0..<60 {
            SelfTest.scrollPage(to: 700 + (step % 2 == 0 ? 0 : 40))
            await SelfTest.pause(33)
            most = max(most, settings.videos.count)
        }
        SelfTest.check("mientras se desplaza no arranca ninguna", most == 0)

        let clock = ContinuousClock()
        var arrivals: [ContinuousClock.Instant] = []
        for _ in 0..<400 where arrivals.count < expected {
            while arrivals.count < settings.videos.count { arrivals.append(clock.now) }
            await SelfTest.pause(10)
        }
        await SelfTest.pause(1500)
        SelfTest.shot("motion-fila")
        SelfTest.check("al parar se mueven las \(expected) que se ven, y ninguna más (\(settings.videos.count))", settings.videos.count == expected && playing() == expected)
        let spread = arrivals.first.map { $0.duration(to: arrivals.last!) / .milliseconds(1) } ?? 0
        SelfTest.check("arrancan escalonadas (\(Int(spread)) ms de la primera a la última)", spread >= 200)
        SelfTest.check("con la resolución más pequeña", settings.videos.allSatisfy { $0.size.width == PreviewMotion.smallSide })

        settings.treatsAppAsActive = false
        await SelfTest.pause(900)
        SelfTest.check("con otra app delante se paran todas", settings.videos.count == expected && settings.videos.allSatisfy { $0.rate == 0 })
        settings.treatsAppAsActive = true
        await wait(2000) { playing() == expected }
        SelfTest.check("y al volver siguen todas", playing() == expected)

        SelfTest.scrollPage(to: 0)
        await SelfTest.pause(500)
        SelfTest.check("al salir de la vista se paran", playing() == 0)
        await SelfTest.pause(2500)
        SelfTest.check("y se sueltan", settings.videos.isEmpty)
    }

    /// Cuántas carátulas se ven a la vez en cada página y lo que cuestan si todas tienen vídeo. Con
    /// `PRESTO_SELFTEST_ONLY=motion-count` y `PRESTO_PREVIEW_MOTION=all`; para contarlas sin tope, `PRESTO_MOTION_MAXIMUM=500`.
    /// Sin `PRESTO_PREVIEW_MOTION`, solo se mueven las mezclas, como en un Inicio normal.
    /// `PRESTO_MOTION_SIZES=900x700,1512x949` cambia las ventanas.
    static func count() async {
        settings.treatsAppAsActive = true
        // Con el Mac en bajo consumo, o justo de memoria, no se movería ninguna.
        settings.lowPowerOverride = false
        settings.endMemoryPause()
        UIAutomation.ignoresOcclusion = true
        UIAutomation.isWindowVisible = true
        _ = await PreviewMotion.video(for: MotionSource(kind: .album, id: PreviewMotion.cardPrefix))
        _ = await PreviewMotion.video(for: MotionSource(kind: .playlist, id: PreviewMotion.mixPrefix, isTall: true))
        decoders = Set(MemoryProbe.pids(named: "VTDecoderXPCService"))
        let asked = ProcessInfo.processInfo.environment["PRESTO_MOTION_SIZES"]?.split(separator: ",").map { NSSizeFromString(String($0)) }
        for size in asked ?? [CGSize(width: 1326, height: 900), CGSize(width: 1512, height: 982), CGSize(width: 2560, height: 1440)] {
            SelfTest.window.setContentSize(size)
            for route in [Route.home, .browse, .libraryAlbums] {
                UIAutomation.select(section: .search)
                await SelfTest.pause(3500)
                let before = MemoryProbe.footprintMB()
                UIAutomation.select(section: route)
                await SelfTest.pause(6000)
                let usage = await cpu(seconds: 4)
                let frame = SelfTest.window.contentLayoutRect.size
                print("  \(Int(frame.width))×\(Int(frame.height)) \(route.name): \(settings.videos.count) con vídeo, \(settings.videos.count(where: \.isPlaying)) en marcha; app \(text(before)) → \(text(MemoryProbe.footprintMB())) MB, decodificador \(text(decoderMB)) MB, procesador \(text(usage)) ms/s")
                SelfTest.shot("count-\(Int(size.width))-\(route.name)")
            }
        }
    }

    /// Con otra app delante: se para como diga cada modo, se suelta a los cinco segundos y al volver
    /// sigue donde estaba.
    private static func brakes() async {
        let usual = settings.brake
        defer { settings.brake = usual }
        for mode in MotionBrake.allCases {
            settings.brake = mode
            // Con imagen: antes del primer fotograma no hay nada que frenar y se para sin más.
            await wait(3000) { video?.rate == 1 && (video?.seconds ?? 0) > 0.3 }
            await SelfTest.pause(500)
            settings.treatsAppAsActive = false
            let down = await speeds(mode, "al irse")
            // Con el arranque y el frenado, nunca tan despacio que se vea a saltos.
            let isGradual = zip(down, down.dropFirst()).allSatisfy { $0 >= $1 } && down.count { $0 > 0.3 && $0 < 1 } >= 4 && !down.contains { $0 > 0 && $0 < 0.3 }
            SelfTest.check("\(mode): con otra app delante \(mode == .rate ? "frena poco a poco hasta pararse" : "se para sin frenar")", down.last == 0 && (mode == .rate ? isGradual : !down.contains { $0 > 0 && $0 < 1 }))
            let stopped = video?.seconds ?? -1

            settings.treatsAppAsActive = true
            let up = await speeds(mode, "al volver")
            let isGradualUp = zip(up, up.dropFirst()).allSatisfy { $0 <= $1 } && up.count { $0 > 0.3 && $0 < 1 } >= 4 && !up.contains { $0 > 0 && $0 < 0.3 }
            SelfTest.check("\(mode): y al volver arranca igual", up.last == 1 && (mode == .rate ? isGradualUp : !up.contains { $0 > 0 && $0 < 1 }))

            settings.treatsAppAsActive = false
            await SelfTest.pause(1500)
            let left = video?.seconds ?? -1
            await SelfTest.pause(1500)
            SelfTest.check("\(mode): parado de verdad (de \(text(stopped)) a \(text(left)) s)", video?.seconds == left && left >= 0)
            await SelfTest.pause(4500)
            SelfTest.check("\(mode): si se sigue en la otra app, se suelta", settings.videos.isEmpty)
            settings.treatsAppAsActive = true
            await wait(4000) { (video?.rate ?? 0) > 0 }
            let back = video?.seconds ?? -1
            SelfTest.check("\(mode): y al volver retoma el mismo punto (\(text(left)) → \(text(back)) s)", abs(back - left) < 0.3)
            await wait(3000) { video?.rate == 1 }
            SelfTest.check("\(mode): hasta la velocidad normal", video?.rate == 1)
        }
    }

    /// La velocidad durante el segundo siguiente.
    private static func speeds(_ mode: MotionBrake, _ moment: String) async -> [Double] {
        var speeds: [Double] = []
        for _ in 0..<30 {
            speeds.append(video?.rate ?? -1)
            await SelfTest.pause(33)
        }
        print("  \(mode), velocidad \(moment):", speeds.map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: " "))
        return speeds
    }

    /// La orden que manda VoiceOver es de una API antigua sin sustituto: por nombre, para no dejar un aviso al compilar.
    private static func voiceOver(isOn: Bool) {
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: isOn), with: "AXEnhancedUserInterface")
    }

    /// Papel y descripción de lo que la app ofrece a VoiceOver, leído con la misma API que usa él.
    private static func accessibilityElements() -> [String] {
        var found: [String] = []
        // Con la ventana en otro escritorio el sistema da a veces la propia app en su lugar, que se
        // contiene a sí misma: eso no es la ventana y no se lee.
        for window in AXUIElementCreateApplication(getpid()).value(kAXWindowsAttribute) as? [AXUIElement] ?? []
        where window.value(kAXRoleAttribute) as? String == kAXWindowRole {
            window.walk { element in
                // Entre los botones de la ventana aparece a veces uno del sistema que no se deja leer.
                guard let role = element.value(kAXRoleAttribute) as? String else { return false }
                found.append("\(role) \(element.value(kAXDescriptionAttribute) as? String ?? "")")
                return true
            }
        }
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
