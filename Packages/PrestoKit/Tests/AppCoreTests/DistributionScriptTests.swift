import Foundation
import Testing

/// Ejecuta un programa y espera sin ocupar un hilo: los de las pruebas son pocos, y las demás, que van a la vez, se
/// quedarían sin tiempo mientras se compila o se firma.
func runTool(_ tool: String, _ arguments: [String], environment: [String: String]? = nil) async throws -> (status: Int32, output: String) {
    let file = FileManager.default.temporaryDirectory.appending(path: "presto-run-\(UUID().uuidString).txt")
    try Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let handle = try FileHandle(forWritingTo: file), process = Process()
    defer { try? handle.close() }
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    if let environment { process.environment = environment }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = handle
    process.standardError = handle
    let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, any Error>) in
        process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
        do { try process.run() } catch {
            process.terminationHandler = nil
            continuation.resume(throwing: error)
        }
    }
    return (status, try String(decoding: Data(contentsOf: file), as: UTF8.self))
}

/// Lo que hacen los guiones con los que se compila y se reparte, sin compilar nada: `Scripts/build.sh` se copia a
/// una carpeta aparte y se ejecuta con `xcodebuild`, `xcodegen` y `codesign` de mentira.
@Suite("Guiones de compilación y reparto")
struct DistributionScriptTests {
    static let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardizedFileURL

    private struct Run {
        var status: Int32
        var output: String
        /// Lo que se ha pedido a las herramientas, una línea por llamada.
        var calls: [String]
        var build: String? { calls.first { $0.hasPrefix("xcodebuild ") && $0.hasSuffix(" build") } }
    }

    private static func build(_ arguments: [String], withXcodeGen: Bool = true) async throws -> Run {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "presto-build-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: root) }
        for folder in ["Scripts", "bin"] { try files.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true) }
        try files.copyItem(at: repository.appending(path: "Scripts/build.sh"), to: root.appending(path: "Scripts/build.sh"))
        let log = root.appending(path: "calls.log")
        func stub(_ path: String, _ body: String) throws {
            let file = root.appending(path: path)
            try "#!/bin/sh\necho \"\(file.lastPathComponent) $*\" >> \"$STUB_LOG\"\n\(body)".write(to: file, atomically: true, encoding: .utf8)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try stub("bin/xcodebuild", """
        if [ "$1" = -version ]; then echo "Xcode 27.0"; exit 0; fi
        while [ $# -gt 0 ]; do
          case "$1" in -derivedDataPath) derived=$2 ;; -configuration) config=$2 ;; esac
          shift
        done
        mkdir -p "$derived/Build/Products/$config/Presto.app"
        echo "** BUILD SUCCEEDED **"
        """)
        if withXcodeGen { try stub("bin/xcodegen", "") }
        try stub("bin/codesign", "")
        try stub("bin/strip", "")
        try stub("Scripts/comprueba-publicacion.sh", "")

        // Sin la carpeta personal ni el `PATH` de quien pasa las pruebas: ni sus ajustes de zsh ni su XcodeGen.
        let environment = ["PATH": root.appending(path: "bin").path + ":/usr/bin:/bin", "HOME": root.path, "STUB_LOG": log.path]
        let (status, output) = try await runTool("/bin/zsh", [root.appending(path: "Scripts/build.sh").path] + arguments, environment: environment)
        let calls = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        return Run(status: status, output: output, calls: calls)
    }

    @Test func thePublishedBuildLeavesTheTestModesOutAndIsChecked() async throws {
        let run = try await Self.build(["Release", "--publica"])
        #expect(run.status == 0, "\(run.output)")
        let build = try #require(run.build)
        #expect(build.contains("PRESTO_PUBLICA") && build.contains("-derivedDataPath build/publica") && build.contains("ENABLE_HARDENED_RUNTIME=YES"))
        #expect(run.calls.contains { $0.hasPrefix("codesign ") && $0.contains("--options runtime") && $0.contains("--entitlements App/Presto.entitlements") })
        #expect(run.calls.contains("comprueba-publicacion.sh build/publica/Build/Products/Release/Presto.app"))
        // La tabla de depuración lleva la carpeta personal de quien compila. Quitarla después de firmar rompería la firma.
        let strip = try #require(run.calls.firstIndex(of: "strip -S build/publica/Build/Products/Release/Presto.app/Contents/MacOS/Presto"), "\(run.calls)")
        #expect(try strip < #require(run.calls.firstIndex { $0.hasPrefix("codesign ") }))
        #expect(run.output.hasSuffix("build/publica/Build/Products/Release/Presto.app\n"))
    }

    /// La que usan los guiones de medida: con los modos de prueba y en su sitio de siempre.
    @Test func theDevelopmentBuildKeepsTheTestModes() async throws {
        let run = try await Self.build(["Release"])
        #expect(run.status == 0, "\(run.output)")
        #expect(run.build?.contains("PRESTO_PUBLICA") == false)
        #expect(!run.calls.contains { $0.hasPrefix("strip ") }, "los nombres hacen falta para medir")
        #expect(run.output.hasSuffix("build/Build/Products/Release/Presto.app\n"))
    }

    /// Un argumento mal escrito o que no casa no puede acabar en una app de desarrollo sin que se note.
    @Test(arguments: [["--publico"], ["Release", "--publico"], ["Debug", "--publica"]]) func aWrongArgumentStopsBeforeBuilding(arguments: [String]) async throws {
        let run = try await Self.build(arguments)
        #expect(run.status != 0)
        #expect(run.build == nil, "\(run.calls)")
    }

    /// Quien compila desde el código tiene que saber qué le falta.
    @Test func aMissingToolIsNamed() async throws {
        let run = try await Self.build(["Release", "--publica"], withXcodeGen: false)
        #expect(run.status != 0 && run.build == nil)
        #expect(run.output.contains("brew install xcodegen"), "\(run.output)")
    }

    /// `release.sh` with a project that has this public key and this private one, or none. It never gets to compile the app.
    /// - Parameter certificate: what `Scripts/release-certificate` says. Nil if there is no such file. The keychain only has the one of A's.
    /// - Parameter change: the previous public key, and what the signer says the new private one is the pair of. Nil if there is no such file.
    private static func release(version: String = "0.1.0", publicKey: String, hasPrivateKey: Bool, certificate: String? = String(repeating: "A", count: 40), change: (previous: String, newPair: String?)? = nil) async throws -> (status: Int32, output: String, calls: String) {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "presto-release-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: root) }
        for folder in ["Scripts", "bin"] { try files.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true) }
        try files.copyItem(at: repository.appending(path: "Scripts/release.sh"), to: root.appending(path: "Scripts/release.sh"))
        try "    MARKETING_VERSION: \"\(version)\"\n        PrestoUpdateKey: \"\(publicKey)\"\n".write(to: root.appending(path: "project.yml"), atomically: true, encoding: .utf8)
        try certificate.map { try "\($0)\n".write(to: root.appending(path: "Scripts/release-certificate"), atomically: true, encoding: .utf8) }
        // Makes `swift build` give a signer whose private key is always the pair of “good”.
        for (path, body) in [
            ("Scripts/build.sh", "echo build.sh >> \"$STUB_LOG\"\nexit 1"),
            ("bin/swift", "case \"$*\" in *--show-bin-path*) echo \"$HOME/bin\" ;; esac"), ("bin/UpdateSigner", "case \"$2\" in *new.key) cat \"$2\" ;; *) echo good ;; esac"),
            ("bin/security", "echo '  1) \(String(repeating: "A", count: 40)) \"Presto Releases\"'"),
        ] {
            try "#!/bin/sh\n\(body)\n".write(to: root.appending(path: path), atomically: true, encoding: .utf8)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appending(path: path).path)
        }
        let key = root.appending(path: "private.key"), log = root.appending(path: "calls.log")
        if hasPrivateKey { try Data("made up".utf8).write(to: key) }
        var environment = ["PATH": root.appending(path: "bin").path + ":/usr/bin:/bin", "HOME": root.path, "STUB_LOG": log.path, "PRESTO_UPDATE_KEY_FILE": key.path]
        if let change {
            environment["PRESTO_UPDATE_PREVIOUS_KEY"] = change.previous
            if let pair = change.newPair {
                let file = root.appending(path: "new.key")
                try Data(pair.utf8).write(to: file)
                environment["PRESTO_UPDATE_NEW_KEY_FILE"] = file.path
            }
        }
        let (status, output) = try await runTool("/bin/zsh", ["-f", root.appending(path: "Scripts/release.sh").path, version], environment: environment)
        return (status, output, (try? String(contentsOf: log, encoding: .utf8)) ?? "")
    }

    /// Without its key a version could never be updated. Better not to have it than to find out when it is on other people's Macs.
    @Test(arguments: [("", true, "NO UPDATE KEY"), ("good", false, "The private key is not at"), ("other", true, "is not the pair")])
    func aReleaseWithoutItsKeyStopsBeforeCompiling(publicKey: String, hasPrivateKey: Bool, reason: String) async throws {
        let run = try await Self.release(publicKey: publicKey, hasPrivateKey: hasPrivateKey)
        #expect(run.status == 1 && run.output.contains(reason), "\(run.output)")
        #expect(run.calls.isEmpty)
    }

    /// It would be signed and published, and every installed copy would say that it is up to date.
    @Test(arguments: ["0.3", "0.03.0", "0.3.0-beta", "0.3.0.1"]) func aVersionNotWrittenWithThreeNumbersStopsBeforeCompiling(version: String) async throws {
        let run = try await Self.release(version: version, publicKey: "good", hasPrivateKey: true)
        #expect(run.status == 1 && run.output.contains("three numbers"), "\(run.output)")
        #expect(run.calls.isEmpty)
    }

    /// The version that changes the key is signed with the previous one. If nobody has the new one, nothing can come after it.
    @Test func changingTheKeyNeedsTheNewPrivateOne() async throws {
        for (pair, reason) in [(nil, "PRESTO_UPDATE_NEW_KEY_FILE"), ("another", "could never update again")] as [(String?, String)] {
            let run = try await Self.release(publicKey: "new", hasPrivateKey: true, change: ("good", pair))
            #expect(run.status == 1 && run.output.contains(reason), "\(run.output)")
            #expect(run.calls.isEmpty)
        }
        #expect(try await Self.release(publicKey: "new", hasPrivateKey: true, change: ("good", "new")).calls == "build.sh\n")
    }

    /// Signed with another certificate, or with none, macOS would take the version for another app and ask everybody for Apple Music again.
    @Test(arguments: [(nil, "NO CERTIFICATE"), ("", "NO CERTIFICATE"), ("-", "NO CERTIFICATE"), (String(repeating: "B", count: 40), "is not in the keychain")] as [(String?, String)])
    func aReleaseWithoutItsCertificateStopsBeforeCompiling(certificate: String?, reason: String) async throws {
        let run = try await Self.release(publicKey: "good", hasPrivateKey: true, certificate: certificate)
        #expect(run.status == 1 && run.output.contains(reason), "\(run.output)")
        #expect(run.calls.isEmpty)
    }

    @Test func aReleaseWithItsKeyCompiles() async throws {
        #expect(try await Self.release(publicKey: "good", hasPrivateKey: true).calls == "build.sh\n")
    }

    /// Las líneas de `Makefile` o de `release.sh` que compilan, abren o firman algo que no se puede repartir.
    private static func unfitToHandOut(in script: String) -> [String] {
        script.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
            guard !line.hasPrefix("#") else { return false }
            // La de desarrollo, o su carpeta.
            if line.contains("build.sh"), !line.contains("--publica") { return true }
            if line.contains("build/Build/Products") { return true }
            // Volver a firmar sin esta opción quita el runtime reforzado.
            return line.contains("codesign ") && line.contains("--sign ") && !line.contains("--options runtime")
        }
    }

    @Test func theScanRecognisesWhatMustNotBeHandedOut() {
        // Como estuvieron antes de que hubiera una variante pública.
        for line in ["\t@Scripts/build.sh Release", "\t@open build/Build/Products/Release/Presto.app", "BUILT=$(Scripts/build.sh Release | tail -1)", #"codesign --force --sign - --identifier app.presto.Presto "$APP""#] {
            #expect(Self.unfitToHandOut(in: line).count == 1, "\(line)")
        }
        for line in ["\t@Scripts/build.sh Release --publica", "\t@open build/publica/Build/Products/Release/Presto.app", #"codesign --force --options runtime --sign - "$APP""#, #"codesign --verify --strict "$APP""#, "# Scripts/build.sh Release"] {
            #expect(Self.unfitToHandOut(in: line).isEmpty, "\(line)")
        }
    }

    /// El README manda compilar con `make`, y el zip sale de `release.sh`: ninguno de los dos puede dar la de
    /// desarrollo.
    @Test(arguments: ["Makefile", "Scripts/release.sh"]) func whatIsRecommendedOrHandedOutIsThePublishedBuild(path: String) throws {
        let file = Self.repository.appending(path: path)
        let found = Self.unfitToHandOut(in: try String(contentsOf: file, encoding: .utf8))
        #expect(found.isEmpty, "\(path): \(found). Ver docs/fases/fase-7-seguridad-binario.md, «Dos compilaciones».")
    }
}

/// `Scripts/comprueba-publicacion.sh` de verdad, sobre apps mínimas compiladas y firmadas aquí (ad hoc: no toca el
/// llavero). Cada una tiene un solo defecto, y la razón que da el guion tiene que ser esa.
@Suite("Comprobación de la app que se publica", .serialized)
struct PublicationCheckTests {
    enum Defect: String, CaseIterable, CustomTestStringConvertible {
        case longName, shortName, personalPath, pathInAResource, noRuntime, debuggable, foreignCode, noLocation, brokenSignature, plainConnections, localServer, otherProcessor

        var testDescription: String { rawValue }
        /// Lo que tiene que decir el guion.
        var reason: String {
            switch self {
            case .longName: "todavía nombra: PRESTO_EDIT_CHECK"
            case .shortName: "un nombre corto PRESTO_"
            case .personalPath: "carpeta personal en: "
            case .pathInAResource: "nota.txt"
            case .noRuntime: "no tiene el runtime reforzado"
            case .debuggable: "com.apple.security.get-task-allow"
            case .foreignCode: "com.apple.security.cs.allow-dyld-environment-variables com.apple.security.cs.disable-library-validation"
            case .noLocation: "le falta el permiso de la ubicación"
            case .brokenSignature: "la firma no vale"
            case .plainConnections: "NSAppTransportSecurity"
            case .localServer: "a server of this Mac"
            case .otherProcessor: "only for: x86_64"
            }
        }
        var code: String {
            switch self {
            case .longName: #"const char *name = "PRESTO_EDIT_CHECK";"#
            // «PRESTO_R», como lo monta Swift: en registros, sin que quede ningún texto.
            case .shortName: "unsigned long long name(void) { return 0x525F4F5453455250ULL; }"
            case .personalPath: #"const char *path = "/Users/alguien/presto/App.swift";"#
            case .localServer: #"const char *server = "http://127.0.0.1:";"#
            default: ""
            }
        }
        /// Lo que lleva de más.
        var entitlements: [String] {
            switch self {
            case .debuggable: ["com.apple.security.get-task-allow"]
            case .foreignCode: ["com.apple.security.cs.allow-dyld-environment-variables", "com.apple.security.cs.disable-library-validation"]
            default: []
            }
        }
    }

    private static func check(_ defect: Defect?) async throws -> (status: Int32, output: String) {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "presto-check-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: root) }
        let app = root.appending(path: "Presto.app"), binary = app.appending(path: "Contents/MacOS/Presto"), resources = app.appending(path: "Contents/Resources")
        for folder in [binary.deletingLastPathComponent(), resources] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        var info: [String: Any] = ["CFBundleIdentifier": "app.presto.tests", "CFBundleExecutable": "Presto", "CFBundlePackageType": "APPL"]
        if defect == .plainConnections { info["NSAppTransportSecurity"] = ["NSAllowsLocalNetworking": true] }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        let note = resources.appending(path: "nota.txt")
        try Data((defect == .pathInAResource ? "/Users/alguien/presto" : "nada").utf8).write(to: note)

        let source = root.appending(path: "main.c")
        try Data("\(defect?.code ?? "")\nint main(void) { return 0; }\n".utf8).write(to: source)
        let compiled = try await runTool("/usr/bin/xcrun", ["clang", "-O1", "-arch", defect == .otherProcessor ? "x86_64" : "arm64", source.path, "-o", binary.path])
        try #require(compiled.status == 0, "\(compiled.output)")

        var options = ["--force", "--sign", "-"]
        if defect != .noRuntime { options += ["--options", "runtime"] }
        let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardizedFileURL
        if defect != .noLocation {
            // El de la app, más lo que le sobre.
            let own = try PropertyListSerialization.propertyList(from: Data(contentsOf: repository.appending(path: "App/Presto.entitlements")), format: nil) as? [String: Bool]
            let entitlements = try #require(own).keys + (defect?.entitlements ?? [])
            let file = root.appending(path: "permisos.plist")
            try PropertyListSerialization.data(fromPropertyList: Dictionary(uniqueKeysWithValues: entitlements.map { ($0, true) }), format: .xml, options: 0).write(to: file)
            options += ["--entitlements", file.path]
        }
        let signed = try await runTool("/usr/bin/codesign", options + [app.path])
        try #require(signed.status == 0, "\(signed.output)")
        if defect == .brokenSignature { try Data("otra cosa".utf8).write(to: note) }

        return try await runTool("/bin/zsh", ["-f", repository.appending(path: "Scripts/comprueba-publicacion.sh").path, app.path])
    }

    @Test func aCleanAppPasses() async throws {
        let result = try await Self.check(nil)
        #expect(result.status == 0, "\(result.output)")
        // Todavía le faltan las licencias y la firma con la que se reparte.
        #expect(result.output.contains("Scripts/release.sh"), "\(result.output)")
    }

    @Test(arguments: Defect.allCases) func eachDefectIsRejectedByItsName(defect: Defect) async throws {
        let result = try await Self.check(defect)
        #expect(result.status == 1, "\(result.output)")
        #expect(result.output.contains("No se puede repartir: ") && result.output.contains(defect.reason), "\(result.output)")
    }
}
