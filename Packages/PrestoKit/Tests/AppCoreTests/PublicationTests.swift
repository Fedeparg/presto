import Foundation
import PreferencesTestSupport
import Testing

@testable import AppCore
@testable import Metrics
@testable import PrestoUI

/// Lo que garantiza que la app que se reparte no obedece variables de entorno. «Compilación de publicación» solo existe en esa
/// compilación: `swift test -Xswiftc -DPRESTO_PUBLICA`.
@Suite("Variables de prueba en el código")
struct TestVariablesInCodeTests {
    /// Las líneas con el nombre de una variable entre comillas que quedarían en la de publicación.
    static func unguarded(in source: String) -> [String] {
        // Una entrada por cada `#if` abierto: si la rama actual desaparece al publicar, y si la condición es la nuestra.
        var stack: [(isAbsent: Bool, isOurs: Bool)] = []
        var found: [String] = []
        for (number, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#if ") {
                stack.append((text == "#if !PRESTO_PUBLICA", text.hasSuffix("PRESTO_PUBLICA")))
            } else if text.hasPrefix("#else") || text.hasPrefix("#elseif") {
                if let top = stack.popLast() { stack.append((top.isOurs && !top.isAbsent && text == "#else", top.isOurs)) }
            } else if text.hasPrefix("#endif") {
                _ = stack.popLast()
            } else if !text.hasPrefix("//"), text.contains("\"PRESTO_"), !stack.contains(where: \.isAbsent) {
                found.append("\(number + 1): \(text)")
            }
        }
        return found
    }

    @Test func theScanUnderstandsTheConditions() {
        #expect(Self.unguarded(in: "let a = \"PRESTO_A\"") == ["1: let a = \"PRESTO_A\""])
        #expect(Self.unguarded(in: "#if !PRESTO_PUBLICA\nlet a = \"PRESTO_A\"\n#endif").isEmpty)
        #expect(Self.unguarded(in: "#if PRESTO_PUBLICA\n#else\nlet a = \"PRESTO_A\"\n#endif").isEmpty)
        #expect(Self.unguarded(in: "#if PRESTO_PUBLICA\nlet a = \"PRESTO_A\"\n#endif").count == 1)
        #expect(Self.unguarded(in: "#if !PRESTO_PUBLICA\n#else\nlet a = \"PRESTO_A\"\n#endif").count == 1)
        #expect(Self.unguarded(in: "#if DEBUG\nlet a = \"PRESTO_A\"\n#endif").count == 1)
    }

    /// Cualquier variable nueva tiene que quedar fuera de la de publicación. `UIPreview` y `EngineProbe` son
    /// otros programas, que no se reparten.
    @Test func everyVariableIsLeftOutOfThePublishedApp() throws {
        let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = package.appending(path: "Sources")
        let modules = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil).filter { !["UIPreview", "EngineProbe"].contains($0.lastPathComponent) }
        var files = 0
        for folder in modules + [package.appending(path: "../../App")] {
            for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) ?? .init() where file.pathExtension == "swift" {
                files += 1
                let found = Self.unguarded(in: try String(contentsOf: file, encoding: .utf8))
                #expect(found.isEmpty, "\(file.lastPathComponent): \(found)")
            }
        }
        #expect(files > 100, "no se ha mirado el código: \(files) archivos")
    }

    /// Una prueba que crea la app entera tiene que darle su carpeta. Con `PRESTO_DATA_DIR` valdría aquí, pero en la
    /// compilación de publicación abriría, y cambiaría, la biblioteca de quien pasa las pruebas.
    @Test func noTestOpensTheRealData() throws {
        let tests = URL(filePath: #filePath).deletingLastPathComponent()
        var created = 0
        for case let file as URL in FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil) ?? .init() where file.pathExtension == "swift" {
            for call in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "= AppEnvironment" + "(").dropFirst() {
                created += 1
                #expect(call.hasPrefix("folder:"), "\(file.lastPathComponent): \(call.prefix(60))")
            }
        }
        #expect(created >= 2, "no se ha mirado el código: \(created)")
    }

    /// Unas preferencias con un nombre suelto dejan un archivo en la carpeta de quien pasa las pruebas, aunque se
    /// vacíen al acabar. Quien las cree tiene que pedir el nombre a `ScratchPreferences`.
    @Test func noTestLeavesPreferencesBehind() throws {
        let tests = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var created = 0
        for case let file as URL in FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil) ?? .init() where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains("UserDefaults" + "(suiteName: ") else { continue }
            created += 1
            #expect(source.contains("ScratchPreferences.name()"), "\(file.lastPathComponent)")
        }
        #expect(created >= 10, "no se ha mirado el código: \(created)")
    }
}

/// Los argumentos con los que se abre la app entran en `UserDefaults` por delante de lo guardado. Las claves son
/// inventadas: el dominio de argumentos es de todo el proceso y lo comparten las demás pruebas.
@MainActor
@Suite("Ajustes puestos al abrir la app")
struct LaunchArgumentTests {
    @Test func theyStopCountingOnceDiscarded() throws {
        let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
        let key = name + ".ajuste", domain = UserDefaults.argumentDomain
        let before = UserDefaults.standard.volatileDomain(forName: domain)
        defer {
            UserDefaults.standard.setVolatileDomain(before, forName: domain)
            defaults.removePersistentDomain(forName: name)
        }
        // El usuario lo apagó, y otro abre la app con «--args -ajuste YES»: manda sobre lo guardado.
        defaults.set(false, forKey: key)
        UserDefaults.standard.setVolatileDomain(before.merging([key: "YES"]) { $1 }, forName: domain)
        #expect(SwitchSetting(key: key, defaults: defaults).isOn, "así es como se colaba")

        AppBootstrap.discardArgumentDefaults()
        #expect(!SwitchSetting(key: key, defaults: defaults).isOn)
    }

    /// Arrancar la app en una prueba abriría los datos de verdad: se mira en el código que se descartan al publicar
    /// y antes de crear nada que lea un ajuste.
    @Test func thePublishedAppDiscardsThemFirst() throws {
        let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: package.appending(path: "Sources/AppCore/AppBootstrap.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "public static func start() {"))
        let call = try #require(source.range(of: "#if PRESTO_PUBLICA\n        discardArgumentDefaults()\n        #endif", range: start.upperBound..<source.endIndex))
        let environment = try #require(source.range(of: "AppEnvironment.shared", range: start.upperBound..<source.endIndex))
        #expect(call.upperBound < environment.lowerBound)
    }
}

#if PRESTO_PUBLICA
/// Todo lo que un proceso cualquiera podría pedir al abrir la app, a la vez.
private let hostile = [
    "PRESTO_SNAPSHOT": "/tmp/x.png", "PRESTO_ROUTE": "library-albums", "PRESTO_DEBUG_PANEL": "1", "PRESTO_MEASURE": "/tmp/x.json",
    "PRESTO_PLAYBACK_CHECK": "/tmp/x.json", "PRESTO_EDIT_CHECK": "/tmp/x.json", "PRESTO_MOTION_CHECK": "/tmp/x.json",
    "PRESTO_VIDEO_CHECK": "/tmp/x.json", "PRESTO_QUEUE_CHECK": "/tmp/x.json", "PRESTO_PROFILE": "/tmp/x.txt", "PRESTO_DATA_DIR": "/tmp/presto-ajena", "PRESTO_SELFTEST": "1",
    "PRESTO_ALLOW_LIBRARY_WRITES": "0", "PRESTO_ANIMATED_ARTWORK": "0", "PRESTO_MOTION_MAXIMUM": "1", "PRESTO_MOTION_BRAKE": "cut",
    "PRESTO_BODY_COUNT": "1",
]

@MainActor
@Suite("Compilación de publicación")
struct PublishedAppTests {
    @Test func nothingIsAskedOfTheAppFromOutside() {
        let options = LaunchOptions(environment: hostile)
        #expect(Mirror(reflecting: options).children.map(\.label) == ["route", "showsDebugPanel"])
        #expect(options.route == nil && !options.showsDebugPanel && options.recordsVideoHistory)
        #expect(SnapshotRequest(environment: hostile) == nil)
        MainThreadProfiler.startIfRequested(environment: hostile)
        #expect(!MainThreadProfiler.isRunning)
    }

    @Test func theDataStaysWhereItIs() {
        #expect(AppEnvironment.customPaths(hostile) == nil)
    }

    /// La edición la decide solo el ajuste del usuario.
    @Test(arguments: ["0", "1"]) func onlyTheSettingDecidesEditing(value: String) throws {
        let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var environment = hostile
        environment["PRESTO_ALLOW_LIBRARY_WRITES"] = value
        #expect(LibraryEditor.writesAllowed(environment))
        let editing = LibraryEditor.editing(environment, defaults: defaults)
        #expect(editing.lock == nil && editing.isOn)
        editing.isOn = false
        #expect(!LibraryEditor.editing(environment, defaults: defaults).isOn)
    }

    @Test func theInterfaceIgnoresThemToo() {
        let motion = MotionSettings(environment: hostile)
        #expect(motion.animated.lock == nil && motion.maximumVideos > 1 && motion.brake == .rate)
        #expect(!BodyCount.countsInRelease(hostile))
    }
}
#endif
