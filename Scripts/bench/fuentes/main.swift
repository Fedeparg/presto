// Herramienta del banco. La usa Scripts/bench/compare.sh; cada orden también vale suelta.
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
let accion = args.isEmpty ? "" : args.removeFirst()
var opciones: [String: [String]] = [:]
while !args.isEmpty {
    let k = args.removeFirst()
    guard k.hasPrefix("--"), !args.isEmpty else { FileHandle.standardError.write(Data("Opción sin valor: \(k)\n".utf8)); exit(2) }
    opciones[String(k.dropFirst(2)), default: []].append(args.removeFirst())
}
func op(_ k: String) -> String? { opciones[k]?.last.flatMap { $0.isEmpty ? nil : $0 } }
func numero(_ k: String, _ porDefecto: Double) -> Double { op(k).flatMap(Double.init) ?? porDefecto }
func falta(_ k: String) -> Fallo { Fallo(texto: "Falta --\(k)", codigo: 2) }

func json<T: Encodable>(_ v: T, _ ruta: String) throws {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try e.encode(v).write(to: URL(fileURLWithPath: ruta))
}
func perfil() throws -> Perfil {
    guard let r = op("perfil") else { throw falta("perfil") }
    return try JSONDecoder().decode(Perfil.self, from: Data(contentsOf: URL(fileURLWithPath: r)))
}

func creaPerfil() throws -> Perfil {
    guard let dada = op("app") else { throw falta("app") }
    // Con `realpath` y no con `resolvingSymlinksInPath`, que quita el `/private` inicial: el sistema
    // da la ruta de los procesos con él y no coincidirían.
    let real = { (r: String) in Darwin.realpath(r, nil).map { p in defer { free(p) }; return String(cString: p) } ?? r }
    let url = URL(fileURLWithPath: real(dada))
    guard let b = Bundle(url: url), let ej = b.executableURL.map({ real($0.path) }), let id = op("id") ?? b.bundleIdentifier else {
        throw Fallo(texto: "\(dada) no es una app.", codigo: 2)
    }
    for k in ["ayudantes", "vigilados"] {
        if let r = op(k), (try? NSRegularExpression(pattern: r)) == nil { throw Fallo(texto: "--\(k): expresión no válida", codigo: 2) }
    }
    let info = b.infoDictionary ?? [:]
    let kb = Double(orden("/usr/bin/du", ["-sk", url.path]).split(separator: "\t").first ?? "") ?? 0
    return Perfil(clave: op("clave") ?? "a", nombre: op("nombre") ?? url.deletingPathExtension().lastPathComponent, ruta: url.path,
                  id: id, version: "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))",
                  ejecutable: ej, entorno: opciones["env"] ?? [], argumentos: opciones["arg"] ?? [],
                  ayudantes: op("ayudantes"), vigilados: op("vigilados"), discoMB: kb / 1024)
}

func criterio() -> Criterio {
    var c = Criterio()
    c.quieto = numero("quieto", c.quieto)
    c.umbralPunto = Int(numero("umbral-punto", Double(c.umbralPunto)))
    c.umbralArea = numero("umbral-area", c.umbralArea)
    c.ignorar = (opciones["ignorar"] ?? []).map { $0.split(separator: ",").compactMap { Double($0) } }
    return c
}

func latencia() async throws {
    let p = try perfil()
    guard let salida = op("salida") else { throw falta("salida") }
    let vivos = Procesos.conRuta(p.ejecutable)
    guard vivos.count == 1 else { throw Fallo(texto: "\(p.nombre) tiene que estar abierta una sola vez (hay \(vivos.count)).", codigo: 3) }
    let disparo: Disparo
    switch op("disparo") ?? "clic-externo" {
    case "clic-externo": disparo = .externo(.leftMouseDown)
    case "tecla-externa": disparo = .externo(.keyDown)
    case "senal": disparo = .senal
    case let x where x.hasPrefix("clic:"):
        let n = x.dropFirst(5).split(separator: ",").compactMap { Double($0) }
        guard n.count == 2, n.allSatisfy({ (0...1).contains($0) }) else { throw Fallo(texto: "clic:x,y en tantos por uno de la ventana", codigo: 2) }
        disparo = .clic(CGPoint(x: n[0], y: n[1]))
    default: throw Fallo(texto: "--disparo: clic-externo, tecla-externa, clic:x,y o senal", codigo: 2)
    }
    let c = criterio()
    let g = try await Grabadora().graba(pid: vivos[0], disparo: disparo, maximo: numero("maximo", 10), espera: numero("espera", 30), criterio: c)
    if let r = op("grabacion") { try g.guarda(URL(fileURLWithPath: r)) }
    let r = Analizador.analiza(g, c)
    try json(MedidaLatencia(app: p.nombre, accion: op("accion") ?? "sin nombre", fecha: ISO8601DateFormatter().string(from: Date()),
                            ventana: [Double(g.ancho * 2), Double(g.alto * 2)], criterio: c, resultado: r,
                            fotogramas: g.fotogramas.count, entorno: .lee()), salida)
    let f = { (x: Double?) in x.map { String(format: "%.0f ms", $0) } ?? "—" }
    print("primer cambio \(f(r.primerCambioMs)) · casi completo \(f(r.casiCompletoMs)) · estable \(f(r.estableMs)) · \(g.fotogramas.count) fotogramas\(r.baseInestable ? " · BASE INESTABLE" : "")\(r.sinEstabilizar ? " · SIN ESTABILIZAR" : "")")
}

do {
    var a = Ajustes()
    a.minimo = CGSize(width: numero("ancho-minimo", 200), height: numero("alto-minimo", 200))
    a.maxAsentar = numero("max-asentar", a.maxAsentar)
    a.umbralAsentar = numero("umbral-asentar", a.umbralAsentar)
    a.umbralResto = numero("umbral-resto", a.umbralResto)
    a.recien = numero("recien", a.recien)
    a.reposo = numero("reposo", a.reposo)
    a.conDelante = op("delante") != "no"
    a.ficheroPid = op("fichero-pid")
    let ronda = Int(numero("ronda", 0))

    switch accion {
    case "perfil":
        guard let s = op("salida") else { throw falta("salida") }
        try json(creaPerfil(), s)
    case "libre":
        // ¿Se puede abrir? Falla si ya está abierta, por ruta o por identificador.
        let p = try perfil()
        guard Procesos.conRuta(p.ejecutable).isEmpty, NSRunningApplication.runningApplications(withBundleIdentifier: p.id).isEmpty else {
            throw Fallo(texto: "\(p.nombre) (`\(p.id)`) ya está abierta. Ciérrala tú: el banco no cierra lo que no ha abierto.", codigo: 3)
        }
    case "condiciones":
        // Mira antes de empezar lo que marcaría como contaminadas todas las pasadas.
        var pegas = Entorno.lee().pegas
        let resto = Carga.nucleos(durante: 5)
        if resto > a.umbralResto { pegas.append(String(format: "el Mac ocupa %.1f núcleos sin medir nada", resto)) }
        if !pegas.isEmpty { throw Fallo(texto: "Condiciones que invalidan la medida: \(pegas.joined(separator: "; ")).", codigo: 8) }
    case "arranque":
        guard let s = op("salida") else { throw falta("salida") }
        let p = try Medida.arranque(perfil(), tipo: op("tipo") ?? "frio", cerrada: op("cerrada").flatMap(Double.init), ronda: ronda, a)
        try json(p, s)
        let f = { (x: Double?) in x.map { String(format: "%.0f ms", $0) } ?? "—" }
        print("  \(p.app.nombre), \(p.arranque!.tipo): ventana \(f(p.arranque!.ventanaMs)), asentada \(f(p.arranque!.asentadaMs))\(p.pegas.isEmpty ? "" : "  [\(p.pegas.joined(separator: "; "))]")")
    case "reposo":
        guard let s = op("salida") else { throw falta("salida") }
        let p = try Medida.reposo(perfil(), ronda: ronda, a)
        try json(p, s)
        let m = p.memoria!["tras el primer minuto"]!
        print("  \(p.app.nombre), reposo: \(Int(m.principal)) MB la app, \(Int(m.total)) MB en total; " + p.fases!.map { String(format: "%@ %.2f %%", $0.nombre, $0.cpuTotal) }.joined(separator: ", ") + p.pegas.map { "  [\($0)]" }.joined())
    case "informe":
        guard let c = op("carpeta") else { throw falta("carpeta") }
        let texto = try Informe.escribe(URL(fileURLWithPath: c))
        try texto.write(toFile: c + "/resumen.md", atomically: true, encoding: .utf8)
    case "permisos":
        print("Grabación de pantalla: \(Permisos.captura ? "sí" : "NO")\nAccesibilidad: \(Permisos.accesibilidad ? "sí" : "NO")\nSe conceden a: \(Permisos.titular)")
    case "latencia":
        try await latencia()
    case "analiza":
        guard let r = op("grabacion") else { throw falta("grabacion") }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: try e.encode(Analizador.analiza(.lee(URL(fileURLWithPath: r)), criterio())), as: UTF8.self))
    case "prueba-analizador":
        exit(Sintetico.prueba(op("carpeta").map { URL(fileURLWithPath: $0) }) ? 0 : 1)
    default:
        throw Fallo(texto: "Órdenes: perfil, libre, condiciones, arranque, reposo, informe, permisos, latencia, analiza, prueba-analizador", codigo: 2)
    }
} catch let f as Fallo {
    FileHandle.standardError.write(Data((f.texto + "\n").utf8))
    exit(f.codigo)
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
