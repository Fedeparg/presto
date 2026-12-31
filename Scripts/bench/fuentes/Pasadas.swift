// Una pasada = abrir la app, medir, cerrarla y escribir un JSON. Igual para cualquier app.
import AppKit

struct Perfil: Codable {
    var clave: String
    var nombre: String
    var ruta: String
    var id: String
    var version: String
    var ejecutable: String
    var entorno: [String]
    var argumentos: [String]
    /// Expresiones regulares sobre el nombre del ejecutable.
    var ayudantes: String?
    var vigilados: String?
    var discoMB: Double
}

struct Arranque: Codable {
    var tipo: String
    var segundosCerrada: Double?
    /// Servicios de su lista que ya vivían antes de abrirla: con ellos arrancados, el frío es menos frío.
    var serviciosYaVivos: [String]
    var ventanaMs: Double?
    var ventanaDesdeProcesoMs: Double?
    /// Hueco más largo entre dos miradas a la lista de ventanas: es el error máximo de `ventanaMs`.
    var resolucionMs: Double
    var asentadaMs: Double?
    var cpuHastaAsentarseS: Double?
    /// Si acabó delante aunque se abriera con `-g`: hay apps que se ponen delante ellas solas.
    var quedoDelante: Bool?
}

struct Fase: Codable {
    var nombre: String
    var segundos: Double
    var cpuPrincipal: Double
    var cpuTotal: Double
    var despertaresTotal: Double
    var despertaresInactivo: Double
    var cpuPorProceso: [String: Double]
    var windowServer: Double?
    var restoNucleos: Double
    var delante: Double
    var visible: Double
    var pegas: [String]
}

struct Pasada: Codable {
    var clase: String
    var app: Perfil
    var fecha: String
    var ronda: Int
    var entorno: Entorno
    var restoAntesNucleos: Double
    var ventana: [Double]?
    var arranque: Arranque?
    var memoria: [String: Foto]?
    var fases: [Fase]?
    var nuevosAjenos: [String]
    var ilegibles: [String]
    var pegas: [String]
}

struct Fallo: Error { let texto: String; let codigo: Int32 }

struct Ajustes {
    var minimo = CGSize(width: 200, height: 200)
    var maxVentana = 30.0
    var maxAsentar = 30.0
    /// Por debajo de este % de un núcleo durante un segundo entero, la app se da por asentada.
    var umbralAsentar = 10.0
    /// Núcleos ocupados por el resto del Mac a partir de los cuales la pasada se marca.
    var umbralResto = 1.0
    var recien = 10.0
    var reposo = 60.0
    var conDelante = true
    var ficheroPid: String?
}

/// La app abierta por el banco. Solo se cierra lo que se ha abierto aquí.
final class Abierta {
    let perfil: Perfil
    let ajustes: Ajustes
    let pid: pid_t
    let t0: Double
    let familia: Familia
    let ventana: Ventana?
    let ventanaT: Double?
    let nacimientoT: Double?
    let resolucion: Double
    let serviciosYaVivos: [String]

    init(_ perfil: Perfil, _ ajustes: Ajustes) throws {
        self.perfil = perfil
        self.ajustes = ajustes
        guard Procesos.conRuta(perfil.ejecutable).isEmpty,
              NSRunningApplication.runningApplications(withBundleIdentifier: perfil.id).isEmpty else {
            throw Fallo(texto: "\(perfil.nombre) ya está abierta y no la ha abierto el banco: ciérrala tú y repite.", codigo: 3)
        }
        let previos = Set(Procesos.todos())
        let regex = [perfil.ayudantes, perfil.vigilados].map { $0.flatMap { try? NSRegularExpression(pattern: $0) } }
        var antes: [pid_t: Consumo] = [:], yaVivos: [String] = []
        for pid in previos {
            guard let nombre = Procesos.ruta(pid).map({ ($0 as NSString).lastPathComponent }) else { continue }
            if Familia.coincide(regex[0], nombre) { yaVivos.append(nombre) }
            if regex.contains(where: { Familia.coincide($0, nombre) }) { antes[pid] = Procesos.consumo(pid) }
        }
        serviciosYaVivos = yaVivos.sorted()
        _ = Ventanas.enPantalla()  // la primera llamada conecta con el servidor de ventanas y tarda más

        // `-g`: detrás de lo que haya. `-n`: instancia nueva. Las dos apps se abren con la misma orden.
        let abrir = Process()
        abrir.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        abrir.arguments = ["-g", "-n", perfil.ruta] + perfil.entorno.flatMap { ["--env", $0] }
            + (perfil.argumentos.isEmpty ? [] : ["--args"] + perfil.argumentos)
        let reloj0 = Date().timeIntervalSince1970
        t0 = Reloj.ahora
        try abrir.run()

        var pid: pid_t?, encontrada: Ventana?, cuando: Double?
        var descartados = previos, ultima = t0, hueco = 0.0
        while Reloj.ahora - t0 < ajustes.maxVentana {
            if pid == nil {
                for p in Procesos.todos() where !descartados.contains(p) {
                    // Un proceso recién nacido puede ser todavía el que lo lanza: se vuelve a mirar.
                    if Procesos.ruta(p) == perfil.ejecutable {
                        pid = p
                        if let f = ajustes.ficheroPid { try? "\(p)\n\(perfil.ejecutable)\n".write(toFile: f, atomically: true, encoding: .utf8) }
                    }
                }
            }
            if let pid {
                let v = Ventanas.principal(de: pid, minimo: ajustes.minimo)
                let t = Reloj.ahora
                hueco = max(hueco, t - ultima)
                ultima = t
                if let v { encontrada = v; cuando = t; break }
                if kill(pid, 0) != 0 { throw Fallo(texto: "\(perfil.nombre) se ha cerrado sola al abrirla.", codigo: 4) }
            } else {
                ultima = Reloj.ahora
            }
            Reloj.espera(0.002)
        }
        descartados.removeAll()
        guard let pid else { throw Fallo(texto: "\(perfil.nombre) no ha llegado a arrancar.", codigo: 4) }
        self.pid = pid
        ventana = encontrada
        ventanaT = cuando
        let nacido = Procesos.ficha(pid)?.nacimiento
        nacimientoT = nacido == nil ? nil : t0 + (nacido! - reloj0)
        resolucion = hueco
        familia = Familia(principal: pid, perfil: perfil, antes: antes, previos: previos)
    }

    /// Sigue el procesador cada 100 ms hasta el primer segundo entero por debajo del umbral, contado
    /// desde que hay ventana. Devuelve cuándo empieza ese segundo y lo gastado hasta entonces.
    func esperaAsentarse() -> (Double, Double)? {
        guard let ventanaT else { return nil }
        var muestras: [(t: Double, cpu: Double)] = []
        var vuelta = 0
        while Reloj.ahora - ventanaT < ajustes.maxAsentar {
            if vuelta % 5 == 0 { familia.actualiza() } else { familia.relee() }
            vuelta += 1
            let t = Reloj.ahora
            muestras.append((t, familia.cpu))
            if let i = muestras.lastIndex(where: { t - $0.t >= 1 }) {
                let a = muestras[i]
                if (muestras.last!.cpu - a.cpu) / (t - a.t) * 100 < ajustes.umbralAsentar { return (a.t, a.cpu) }
            }
            Reloj.espera(0.1)
        }
        return nil
    }

    func mide(_ nombre: String, delante quiereDelante: Bool) -> Fase {
        familia.actualiza()
        let c0 = Carga.lee(), ws0 = cpuWindowServer(), t0 = Reloj.ahora
        var yo = rusage()
        getrusage(RUSAGE_SELF, &yo)
        let mio0 = Self.cpu(yo)
        let inicio = familia.miembros.mapValues(\.ultimo)
        var delante = 0, miradas = 0
        while Reloj.ahora - t0 < ajustes.reposo {
            Reloj.espera(min(5, max(0, ajustes.reposo - (Reloj.ahora - t0))))
            familia.actualiza()
            miradas += 1
            if Ventanas.delante() == pid { delante += 1 }
        }
        let s = Reloj.ahora - t0
        let c1 = Carga.lee(), ws1 = cpuWindowServer()
        getrusage(RUSAGE_SELF, &yo)

        var porProceso: [String: Double] = [:], total = 0.0, desp = 0.0, inactivo = 0.0
        for m in familia.miembros.values {
            let a = inicio[m.pid] ?? (m.yaEstaba ? m.inicial : Consumo())
            let pct = (m.ultimo.cpu - a.cpu) / s * 100
            porProceso[m.nombre + (m.vinculo.suma ? "" : " (vigilado, no sumado)"), default: 0] += pct
            guard m.vinculo.suma else { continue }
            total += pct
            desp += Double(m.ultimo.despertaresTotal &- a.despertaresTotal) / s
            inactivo += Double(m.ultimo.despertaresInactivo &- a.despertaresInactivo) / s
        }
        let principal = familia.miembros[pid].map { ($0.ultimo.cpu - (inicio[pid]?.cpu ?? 0)) / s * 100 } ?? 0
        let ws = ws0.flatMap { a in ws1.map { ($0 - a) / s * 100 } }
        let resto = max(0, Carga.nucleos(c0, c1) - (total + (ws ?? 0)) / 100 - (Self.cpu(yo) - mio0) / s)
        let parte = Double(delante) / Double(max(1, miradas))
        let visible = ventanaActual().map(Ventanas.parteVisible) ?? 0

        var pegas: [String] = []
        if kill(pid, 0) != 0 { pegas.append("\(nombre): la app se cerró a mitad") }
        if resto > ajustes.umbralResto { pegas.append(String(format: "%@: el resto del Mac ocupaba %.1f núcleos", nombre, resto)) }
        if quiereDelante && parte < 0.95 { pegas.append("\(nombre): no estuvo delante todo el rato") }
        if !quiereDelante && parte > 0 { pegas.append("\(nombre): estuvo delante parte del rato") }
        if segundosSinEntrada() < s { pegas.append("\(nombre): alguien tocó el ratón o el teclado") }
        return Fase(nombre: nombre, segundos: s, cpuPrincipal: principal, cpuTotal: total, despertaresTotal: desp,
                    despertaresInactivo: inactivo, cpuPorProceso: porProceso, windowServer: ws, restoNucleos: resto,
                    delante: parte, visible: visible, pegas: pegas)
    }

    private static func cpu(_ r: rusage) -> Double {
        Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
    }

    func ventanaActual() -> Ventana? { Ventanas.principal(de: pid, minimo: ajustes.minimo) }

    func ponDelante() { orden("/usr/bin/open", [perfil.ruta]) }

    /// Salida normal (SIGTERM). Nunca se fuerza: si no sale, se avisa y se deja como está.
    func cierra() throws {
        guard Procesos.ruta(pid) == perfil.ejecutable else { return }
        kill(pid, SIGTERM)
        let t = Reloj.ahora
        while Reloj.ahora - t < 15 {
            if Procesos.ruta(pid) != perfil.ejecutable {
                if let f = ajustes.ficheroPid { try? FileManager.default.removeItem(atPath: f) }
                return
            }
            Reloj.espera(0.05)
        }
        throw Fallo(texto: "\(perfil.nombre) (PID \(pid)) no se cierra con una salida normal: ciérrala tú.", codigo: 5)
    }
}

enum Medida {
    private static func pasada(_ clase: String, _ perfil: Perfil, _ ronda: Int, _ ajustes: Ajustes) -> Pasada {
        let resto = Carga.nucleos(durante: 2)
        let entorno = Entorno.lee()
        var pegas = entorno.pegas
        if resto > ajustes.umbralResto { pegas.append(String(format: "antes de abrir, el Mac ocupaba %.1f núcleos", resto)) }
        return Pasada(clase: clase, app: perfil, fecha: ISO8601DateFormatter().string(from: Date()), ronda: ronda,
                      entorno: entorno, restoAntesNucleos: resto, nuevosAjenos: [], ilegibles: [], pegas: pegas)
    }

    private static func apunta(_ p: inout Pasada, _ a: Abierta) {
        if let m = (a.ventanaActual() ?? a.ventana)?.marco { p.ventana = [m.width, m.height] }
        p.nuevosAjenos = Array(Set(a.familia.nuevosAjenos)).sorted()
        p.ilegibles = Array(Set(a.familia.ilegibles)).sorted()
        if a.ventana == nil {
            p.pegas.append("sin ventana en \(Int(a.ajustes.maxVentana)) s"
                + (Ventanas.enOtroEscritorio(a.pid, minimo: a.ajustes.minimo) ? ": se ha abierto en otro escritorio" : ""))
        }
    }

    static func arranque(_ perfil: Perfil, tipo: String, cerrada: Double?, ronda: Int, _ ajustes: Ajustes) throws -> Pasada {
        var p = pasada("arranque", perfil, ronda, ajustes)
        let a = try Abierta(perfil, ajustes)
        let fin = a.esperaAsentarse()
        let delante = Ventanas.delante() == a.pid
        apunta(&p, a)
        let ms = { (t: Double) in (t - a.t0) * 1000 }
        p.arranque = Arranque(
            tipo: tipo, segundosCerrada: cerrada, serviciosYaVivos: a.serviciosYaVivos, ventanaMs: a.ventanaT.map(ms),
            ventanaDesdeProcesoMs: a.ventanaT.flatMap { v in a.nacimientoT.map { (v - $0) * 1000 } },
            resolucionMs: a.resolucion * 1000, asentadaMs: (fin?.0).map(ms), cpuHastaAsentarseS: fin?.1, quedoDelante: delante)
        try a.cierra()
        return p
    }

    static func reposo(_ perfil: Perfil, ronda: Int, _ ajustes: Ajustes) throws -> Pasada {
        var p = pasada("reposo", perfil, ronda, ajustes)
        let a = try Abierta(perfil, ajustes)
        Reloj.espera(ajustes.recien - (Reloj.ahora - (a.ventanaT ?? a.t0)))
        var memoria = ["recién abierta": a.familia.foto()]
        var fases = [a.mide("primer minuto", delante: false)]
        memoria["tras el primer minuto"] = a.familia.foto()
        fases.append(a.mide("reposo detrás", delante: false))
        if ajustes.conDelante {
            a.ponDelante()
            Reloj.espera(5)
            fases.append(a.mide("reposo delante", delante: true))
            memoria["al final"] = a.familia.foto()
        }
        apunta(&p, a)
        p.memoria = memoria
        p.fases = fases
        p.pegas += fases.flatMap(\.pegas)
        try a.cierra()
        return p
    }
}
