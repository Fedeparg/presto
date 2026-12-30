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
        #expect(run.output.hasSuffix("build/publica/Build/Products/Release/Presto.app\n"))
    }

    /// La que usan los guiones de medida: con los modos de prueba y en su sitio de siempre.
    @Test func theDevelopmentBuildKeepsTheTestModes() throws {
        let run = try Self.build(["Release"])
        #expect(run.status == 0, "\(run.output)")
        #expect(run.build?.contains("PRESTO_PUBLICA") == false)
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
