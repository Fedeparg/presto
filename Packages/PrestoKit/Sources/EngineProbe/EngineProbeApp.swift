import AppKit

/// Pruebas del reproductor contra el Apple Music real.
///
/// Uso: `open -n EngineProbe.app --args <registro> <token de app .json> [principal] [formatos] [volumen] [emisora] [arranque]`
///
/// Tiene que ir dentro de un `.app` firmado con el identificador de Presto: el permiso de
/// Apple Music es de la app. Solo suena con el Mac en silencio, con el volumen propio a cero y
/// con canciones que ya están en el historial del usuario, porque todo lo que suena entra en él.
@main
@MainActor
final class EngineProbeApp: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = EngineProbeApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3 else {
            print("uso: EngineProbe <registro> <token de app .json> [escenarios]")
            exit(2)
        }
        let log = ProbeLog(path: arguments[1])
        let scenarios = Set(arguments.dropFirst(3))
        Task {
            await Probe(log: log, tokenFile: arguments[2]).run(scenarios.isEmpty ? ["principal"] : scenarios)
            log.finish()
        }
    }
}
