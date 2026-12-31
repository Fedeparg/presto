import Foundation
import Testing

/// Lo que hacen los guiones con los que se compila y se reparte, sin compilar nada: `Scripts/build.sh` se copia a
/// una carpeta aparte y se ejecuta con `xcodebuild`, `xcodegen` y `codesign` de mentira.
@Suite("Guiones de compilación y reparto")
struct DistributionScriptTests {
    private static let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardizedFileURL

    private struct Run {
        var status: Int32
        var output: String
        /// Lo que se ha pedido a las herramientas, una línea por llamada.
        var calls: [String]
        var build: String? { calls.first { $0.hasPrefix("xcodebuild ") && $0.hasSuffix(" build") } }
    }

    private static func build(_ arguments: [String], withXcodeGen: Bool = true) throws -> Run {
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

        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = [root.appending(path: "Scripts/build.sh").path] + arguments
        // Sin la carpeta personal ni el `PATH` de quien pasa las pruebas: ni sus ajustes de zsh ni su XcodeGen.
        process.environment = ["PATH": root.appending(path: "bin").path + ":/usr/bin:/bin", "HOME": root.path, "STUB_LOG": log.path]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let calls = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        return Run(status: process.terminationStatus, output: output, calls: calls)
    }

    @Test func thePublishedBuildLeavesTheTestModesOutAndIsChecked() throws {
        let run = try Self.build(["Release", "--publica"])
        #expect(run.status == 0, "\(run.output)")
        let build = try #require(run.build)
        #expect(build.contains("PRESTO_PUBLICA") && build.contains("-derivedDataPath build/publica") && build.contains("ENABLE_HARDENED_RUNTIME=YES"))
        #expect(run.calls.contains { $0.hasPrefix("codesign ") && $0.contains("--options runtime") })
        #expect(run.calls.contains("comprueba-publicacion.sh build/publica/Build/Products/Release/Presto.app"))
        // La tabla de depuración lleva la carpeta personal de quien compila. Quitarla después de firmar rompería la firma.
        let strip = try #require(run.calls.firstIndex(of: "strip -S build/publica/Build/Products/Release/Presto.app/Contents/MacOS/Presto"), "\(run.calls)")
        #expect(try strip < #require(run.calls.firstIndex { $0.hasPrefix("codesign ") }))
        #expect(run.output.hasSuffix("build/publica/Build/Products/Release/Presto.app\n"))
    }

    /// La que usan los guiones de medida: con los modos de prueba y en su sitio de siempre.
    @Test func theDevelopmentBuildKeepsTheTestModes() throws {
        let run = try Self.build(["Release"])
        #expect(run.status == 0, "\(run.output)")
        #expect(run.build?.contains("PRESTO_PUBLICA") == false)
        #expect(!run.calls.contains { $0.hasPrefix("strip ") }, "los nombres hacen falta para medir")
        #expect(run.output.hasSuffix("build/Build/Products/Release/Presto.app\n"))
    }

    /// Un argumento mal escrito o que no casa no puede acabar en una app de desarrollo sin que se note.
    @Test(arguments: [["--publico"], ["Release", "--publico"], ["Debug", "--publica"]]) func aWrongArgumentStopsBeforeBuilding(arguments: [String]) throws {
        let run = try Self.build(arguments)
        #expect(run.status != 0)
        #expect(run.build == nil, "\(run.calls)")
    }

    /// Quien compila desde el código tiene que saber qué le falta.
    @Test func aMissingToolIsNamed() throws {
        let run = try Self.build(["Release", "--publica"], withXcodeGen: false)
        #expect(run.status != 0 && run.build == nil)
        #expect(run.output.contains("brew install xcodegen"), "\(run.output)")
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
        // Tal como están en `fase-7-publicacion`.
        for line in ["\t@Scripts/build.sh Release", "\t@open build/Build/Products/Release/Presto.app", "BUILT=$(Scripts/build.sh Release | tail -1)", #"codesign --force --sign - --identifier app.presto.Presto "$APP""#] {
            #expect(Self.unfitToHandOut(in: line).count == 1, "\(line)")
        }
        for line in ["\t@Scripts/build.sh Release --publica", "\t@open build/publica/Build/Products/Release/Presto.app", #"codesign --force --options runtime --sign - "$APP""#, #"codesign --verify --strict "$APP""#, "# Scripts/build.sh Release"] {
            #expect(Self.unfitToHandOut(in: line).isEmpty, "\(line)")
        }
    }

    /// El README manda compilar con `make`, y el zip sale de `release.sh`: ninguno de los dos puede dar la de
    /// desarrollo. Todavía no están en esta rama; la prueba es para cuando lleguen al fusionar.
    @Test(arguments: ["Makefile", "Scripts/release.sh"]) func whatIsRecommendedOrHandedOutIsThePublishedBuild(path: String) throws {
        let file = Self.repository.appending(path: path)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let found = Self.unfitToHandOut(in: try String(contentsOf: file, encoding: .utf8))
        #expect(found.isEmpty, "\(path): \(found). Ver docs/fases/fase-7-seguridad-binario.md, «Al fusionar».")
    }
}

/// `Scripts/comprueba-publicacion.sh` de verdad, sobre apps mínimas compiladas y firmadas aquí (ad hoc: no toca el
/// llavero). Cada una tiene un solo defecto, y la razón que da el guion tiene que ser esa.
@Suite("Comprobación de la app que se publica")
struct PublicationCheckTests {
    enum Defect: String, CaseIterable, CustomTestStringConvertible {
        case longName, shortName, personalPath, pathInAResource, noRuntime, debuggable, foreignCode, brokenSignature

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
            case .brokenSignature: "la firma no vale"
            }
        }
        var code: String {
            switch self {
            case .longName: #"const char *name = "PRESTO_EDIT_CHECK";"#
            // «PRESTO_R», como lo monta Swift: en registros, sin que quede ningún texto.
            case .shortName: "unsigned long long name(void) { return 0x525F4F5453455250ULL; }"
            case .personalPath: #"const char *path = "/Users/alguien/presto/App.swift";"#
            default: ""
            }
        }
        var entitlements: [String] {
            switch self {
            case .debuggable: ["com.apple.security.get-task-allow"]
            case .foreignCode: ["com.apple.security.cs.allow-dyld-environment-variables", "com.apple.security.cs.disable-library-validation"]
            default: []
            }
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }

    private static func check(_ defect: Defect?) throws -> (status: Int32, output: String) {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "presto-check-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: root) }
        let app = root.appending(path: "Presto.app"), binary = app.appending(path: "Contents/MacOS/Presto"), resources = app.appending(path: "Contents/Resources")
        for folder in [binary.deletingLastPathComponent(), resources] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        let info: [String: Any] = ["CFBundleIdentifier": "app.presto.tests", "CFBundleExecutable": "Presto", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        let note = resources.appending(path: "nota.txt")
        try Data((defect == .pathInAResource ? "/Users/alguien/presto" : "nada").utf8).write(to: note)

        let source = root.appending(path: "main.c")
        try Data("\(defect?.code ?? "")\nint main(void) { return 0; }\n".utf8).write(to: source)
        let compiled = try run("/usr/bin/xcrun", ["clang", "-O1", source.path, "-o", binary.path])
        try #require(compiled.status == 0, "\(compiled.output)")

        var options = ["--force", "--sign", "-"]
        if defect != .noRuntime { options += ["--options", "runtime"] }
        if let entitlements = defect?.entitlements, !entitlements.isEmpty {
            let file = root.appending(path: "permisos.plist")
            try PropertyListSerialization.data(fromPropertyList: Dictionary(uniqueKeysWithValues: entitlements.map { ($0, true) }), format: .xml, options: 0).write(to: file)
            options += ["--entitlements", file.path]
        }
        let signed = try run("/usr/bin/codesign", options + [app.path])
        try #require(signed.status == 0, "\(signed.output)")
        if defect == .brokenSignature { try Data("otra cosa".utf8).write(to: note) }

        let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardizedFileURL
        return try run("/bin/zsh", ["-f", repository.appending(path: "Scripts/comprueba-publicacion.sh").path, app.path])
    }

    @Test func aCleanAppPasses() throws {
        let result = try Self.check(nil)
        #expect(result.status == 0, "\(result.output)")
        // Todavía le faltan las licencias y la firma con la que se reparte.
        #expect(result.output.contains("Scripts/release.sh"), "\(result.output)")
    }

    @Test(arguments: Defect.allCases) func eachDefectIsRejectedByItsName(defect: Defect) throws {
        let result = try Self.check(defect)
        #expect(result.status == 1, "\(result.output)")
        #expect(result.output.contains("No se puede repartir: ") && result.output.contains(defect.reason), "\(result.output)")
    }
}
