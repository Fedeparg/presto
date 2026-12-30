// Resumen en Markdown a partir de los JSON de una carpeta.
import Foundation

enum Estadistica {
    static func percentil(_ v: [Double], _ p: Double) -> Double {
        let s = v.sorted()
        guard s.count > 1 else { return s.first ?? .nan }
        let x = p * Double(s.count - 1), i = Int(x)
        return i + 1 < s.count ? s[i] + (x - Double(i)) * (s[i + 1] - s[i]) : s[i]
    }
    static func mediana(_ v: [Double]) -> Double { percentil(v, 0.5) }

    /// Intervalo del 95 % de la diferencia de medianas (b − a) por remuestreo, con semilla fija
    /// para que el mismo conjunto de datos dé siempre el mismo informe.
    static func intervalo(_ a: [Double], _ b: [Double]) -> (Double, Double)? {
        guard a.count >= 5, b.count >= 5 else { return nil }
        var s: UInt64 = 0x9E37_79B9_7F4A_7C15
        func azar(_ n: Int) -> Int {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            return Int(s % UInt64(n))
        }
        let d = (0..<4000).map { _ in
            mediana(b.map { _ in b[azar(b.count)] }) - mediana(a.map { _ in a[azar(a.count)] })
        }
        return (percentil(d, 0.025), percentil(d, 0.975))
    }
}

enum Informe {
    private static func num(_ x: Double) -> String {
        guard x.isFinite else { return "—" }
        let a = abs(x)
        return String(format: a >= 100 ? "%.0f" : a >= 10 ? "%.1f" : "%.2f", x).replacingOccurrences(of: ".", with: ",")
    }

    private static func celda(_ v: [Double]) -> String {
        switch v.count {
        case 0: "—"
        case 1: "\(num(v[0])) (n=1)"
        default: "**\(num(Estadistica.mediana(v)))** (\(num(Estadistica.percentil(v, 0.25)))–\(num(Estadistica.percentil(v, 0.75))); P90 \(num(Estadistica.percentil(v, 0.9))); n=\(v.count))"
        }
    }

    private static func fila(_ t: String, _ a: [Double], _ b: [Double], _ A: String, _ B: String, vale: Bool) -> String {
        var dif = "—"
        if !a.isEmpty, !b.isEmpty {
            let ma = Estadistica.mediana(a), mb = Estadistica.mediana(b)
            dif = ma > 0 ? "\(num(mb / ma)) ×" : "—"
            if !vale {
                dif += " · no vale: pasadas contaminadas"
            } else if let (i, s) = Estadistica.intervalo(a, b) {
                dif += i > 0 ? " · menos en \(A)" : s < 0 ? " · menos en \(B)" : " · no se distinguen"
            } else {
                dif += " · pocas pasadas para afirmarlo"
            }
        }
        return "| \(t) | \(celda(a)) | \(celda(b)) | \(dif) |"
    }

    static func escribe(_ carpeta: URL) throws -> String {
        let ficheros = try FileManager.default.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let datos = ficheros.compactMap { try? Data(contentsOf: $0) }
        let todas = datos.compactMap { try? JSONDecoder().decode(Pasada.self, from: $0) }
        let latencias = datos.compactMap { try? JSONDecoder().decode(MedidaLatencia.self, from: $0) }
        guard let a = todas.first(where: { $0.app.clave == "a" })?.app, let b = todas.first(where: { $0.app.clave == "b" })?.app,
              let e = todas.first?.entorno else {
            throw Fallo(texto: "En \(carpeta.path) no hay pasadas de las dos apps.", codigo: 2)
        }
        let limpias = todas.filter(\.pegas.isEmpty)
        var s = "# \(a.nombre) frente a \(b.nombre)\n\n"
        s += "| | |\n| --- | --- |\n| Máquina | \(e.modelo), \(e.chip), \(e.nucleos) núcleos, \(e.memoriaGB) GB |\n| macOS | \(e.macOS) |\n"
        for x in [a, b] {
            s += "| \(x.nombre) | versión \(x.version), `\(x.id)`, `\(x.ruta)`\(x.entorno.isEmpty ? "" : ", con " + x.entorno.map { "`\($0)`" }.joined(separator: " ")) |\n"
        }
        s += "| Fecha | \(todas.map(\.fecha).min()!) a \(todas.map(\.fecha).max()!) |\n"
        s += "| Mac encendido | \(num(e.encendidoHoras)) h al empezar |\n"
        let resto = todas.map(\.restoAntesNucleos) + todas.flatMap { ($0.fases ?? []).map(\.restoNucleos) }
        s += "| Resto del Mac durante la medida | mediana \(num(Estadistica.mediana(resto))) núcleos ocupados, máximo \(num(resto.max()!)); carga de 1 min entre \(num(todas.map(\.entorno.carga1min).min()!)) y \(num(todas.map(\.entorno.carga1min).max()!)) |\n"
        s += "| Pasadas | \(todas.count), de ellas \(todas.count - limpias.count) contaminadas |\n\n"

        // Una sola regla para las dos: si hay pasadas limpias de las dos apps en un bloque, solo cuentan esas.
        var avisos: [String] = []
        func elige(_ titulo: String, _ f: (Pasada) -> Bool) -> ([Pasada], [Pasada], Bool) {
            let t = todas.filter(f), l = t.filter(\.pegas.isEmpty)
            let hayDeLasDos = Set(l.map(\.app.clave)).count == 2
            if !hayDeLasDos, !t.isEmpty { avisos.append("**\(titulo): no hay pasadas limpias de las dos apps. Las cifras salen de pasadas contaminadas y no sirven para concluir nada.**") }
            let v = hayDeLasDos ? l : t
            return (v.filter { $0.app.clave == "a" }, v.filter { $0.app.clave == "b" }, hayDeLasDos)
        }
        var tabla = "| Métrica | \(a.nombre) | \(b.nombre) | \(b.nombre) ÷ \(a.nombre) |\n| --- | --- | --- | --- |\n"
        for (tipo, nombre) in [("reinicio", "tras reiniciar el Mac"), ("frio", "en frío"), ("caliente", "en caliente")] {
            guard todas.contains(where: { $0.arranque?.tipo == tipo }) else { continue }
            let (x, y, vale) = elige("Arranque \(nombre)") { $0.arranque?.tipo == tipo }
            let v = { (p: [Pasada], f: (Arranque) -> Double?) in p.compactMap { $0.arranque.flatMap(f) } }
            tabla += fila("Arranque \(nombre): ventana (ms)", v(x) { $0.ventanaMs }, v(y) { $0.ventanaMs }, a.nombre, b.nombre, vale: vale) + "\n"
            tabla += fila("Arranque \(nombre): procesador asentado (ms)", v(x) { $0.asentadaMs }, v(y) { $0.asentadaMs }, a.nombre, b.nombre, vale: vale) + "\n"
            tabla += fila("Arranque \(nombre): procesador gastado hasta asentarse (s)", v(x) { $0.cpuHastaAsentarseS }, v(y) { $0.cpuHastaAsentarseS }, a.nombre, b.nombre, vale: vale) + "\n"
            for (p, n) in [(x, a.nombre), (y, b.nombre)] {
                let sin = p.filter { $0.arranque?.ventanaMs != nil && $0.arranque?.asentadaMs == nil }.count
                if sin > 0 { avisos.append("Arranque \(nombre): \(n) no llegó a asentarse en \(sin) de \(p.count) pasadas; esas no están en la fila de «asentado», así que su cifra real es peor.") }
            }
        }
        let (x, y, vale) = elige("Reposo") { $0.clase == "reposo" }
        if !x.isEmpty || !y.isEmpty {
            for momento in ["recién abierta", "tras el primer minuto", "al final"] {
                for (que, f) in [("solo la app", { (f: Foto) in f.principal }), ("app y procesos propios", { $0.propios }), ("con servicios del sistema", { $0.total })] {
                    let v = { (p: [Pasada]) in p.compactMap { $0.memoria?[momento].map(f) } }
                    if !v(x).isEmpty || !v(y).isEmpty { tabla += fila("Memoria \(momento), \(que) (MB)", v(x), v(y), a.nombre, b.nombre, vale: vale) + "\n" }
                }
            }
            for nombre in ["primer minuto", "reposo detrás", "reposo delante"] {
                for (que, f) in [("procesador, todo sumado (% de un núcleo)", { (f: Fase) in f.cpuTotal }),
                                 ("despertares por segundo", { $0.despertaresTotal })] {
                    let v = { (p: [Pasada]) in p.compactMap { $0.fases?.first { $0.nombre == nombre }.map(f) } }
                    if !v(x).isEmpty || !v(y).isEmpty { tabla += fila("\(nombre.prefix(1).uppercased() + nombre.dropFirst()): \(que)", v(x), v(y), a.nombre, b.nombre, vale: vale) + "\n" }
                }
            }
            let h = { (p: [Pasada]) in p.compactMap { $0.memoria?["tras el primer minuto"].map { Double($0.hilosTotal) } } }
            tabla += fila("Hilos, todo sumado", h(x), h(y), a.nombre, b.nombre, vale: vale) + "\n"
        }
        tabla += "| Tamaño en disco (MB) | \(num(a.discoMB)) | \(num(b.discoMB)) | \(num(b.discoMB / a.discoMB)) × |\n"
        s += "## Resultados\n\nMediana en negrita, entre paréntesis el rango del 25 al 75 % y el percentil 90. Menos es mejor en todas las filas. «No se distinguen»: el intervalo del 95 % de la diferencia de medianas incluye el cero.\n\n" + tabla

        if !latencias.isEmpty {
            s += "\n## Latencia de interacción\n\n| Acción | App | Primer cambio (ms) | Casi completo (ms) | Estable (ms) | Descartadas |\n| --- | --- | --- | --- | --- | --- |\n"
            for accion in Set(latencias.map(\.accion)).sorted() {
                for app in Set(latencias.map(\.app)).sorted() {
                    let l = latencias.filter { $0.accion == accion && $0.app == app }
                    let ok = l.filter { !$0.resultado.baseInestable && !$0.resultado.sinEstabilizar && $0.resultado.cambios > 0 }
                    guard !l.isEmpty else { continue }
                    s += "| \(accion) | \(app) | \(celda(ok.compactMap(\.resultado.primerCambioMs))) | \(celda(ok.compactMap(\.resultado.casiCompletoMs))) | \(celda(ok.compactMap(\.resultado.estableMs))) | \(l.count - ok.count) |\n"
                }
            }
        }

        s += "\n## Memoria por proceso, tras el primer minuto\n\n| App | Proceso | Por qué cuenta | MB (mediana) | Antes de abrir la app |\n| --- | --- | --- | --- | --- |\n"
        let motivo: [Vinculo: String] = [.principal: "la app", .descendiente: "lanzado por ella", .responsable: "trabaja por su cuenta",
                                         .porNombre: "servicio del sistema de su lista", .vigilado: "**no se suma**: vigilado"]
        for (ps, n) in [(x, a.nombre), (y, b.nombre)] {
            var g: [String: (Vinculo, [Double], [Double])] = [:]
            for p in ps.compactMap({ $0.memoria?["tras el primer minuto"] }).flatMap(\.procesos) {
                g["\(p.nombre)·\(p.vinculo.rawValue)", default: (p.vinculo, [], [])].1.append(p.mb)
                if let antes = p.mbAntes { g["\(p.nombre)·\(p.vinculo.rawValue)"]!.2.append(antes) }
            }
            for (k, v) in g.sorted(by: { Estadistica.mediana($0.value.1) > Estadistica.mediana($1.value.1) }) {
                s += "| \(n) | \(k.split(separator: "·")[0]) | \(motivo[v.0]!) | \(num(Estadistica.mediana(v.1))) | \(v.2.isEmpty ? "no existía" : "ya vivía, con \(num(Estadistica.mediana(v.2))) MB") |\n"
            }
        }

        s += "\n## Contexto\n\n"
        for (c, n) in [("a", a.nombre), ("b", b.nombre)] {
            let p = todas.filter { $0.app.clave == c }
            let v = Set(p.compactMap { $0.ventana.map { "\(Int($0[0])) × \(Int($0[1]))" } }).sorted().joined(separator: ", ")
            let vis = p.flatMap { ($0.fases ?? []).map { "\($0.nombre) \(Int($0.visible * 100)) %" } }
            let ws = p.flatMap { ($0.fases ?? []).filter { $0.nombre != "primer minuto" }.compactMap(\.windowServer) }
            s += "- **\(n):** ventana de \(v.isEmpty ? "tamaño desconocido" : v)."
            if !vis.isEmpty { s += " Parte visible: \(Array(Set(vis)).sorted().joined(separator: ", "))." }
            if !ws.isEmpty { s += " WindowServer durante el reposo: \(num(Estadistica.mediana(ws))) % de un núcleo (lo que pinta todo el Mac, no solo esta app)." }
            let res = p.compactMap { $0.arranque?.resolucionMs }
            if !res.isEmpty { s += " Error al ver la ventana: como mucho \(num(Estadistica.mediana(res))) ms en la pasada mediana y \(num(res.max()!)) en la peor." }
            let abiertas = p.compactMap { $0.arranque?.quedoDelante }
            if !abiertas.isEmpty { s += " Se puso delante ella sola en \(abiertas.filter { $0 }.count) de \(abiertas.count) arranques." }
            // Los que salen en la mitad de las pasadas o más: el resto es la vida normal del Mac.
            let nuevos = Set(p.flatMap(\.nuevosAjenos)).filter { x in p.filter { $0.nuevosAjenos.contains(x) }.count * 2 >= p.count }.sorted(), ile = Set(p.flatMap(\.ilegibles)).sorted()
            if !nuevos.isEmpty { s += " Procesos que nacieron en la mitad de sus pasadas o más, mientras estaba abierta, y no se le suman: \(nuevos.joined(separator: ", "))." }
            if !ile.isEmpty { s += " No se han podido leer (son de otro usuario): \(ile.joined(separator: ", "))." }
            s += "\n"
        }
        s += "\n## Advertencias\n\n"
        // Se agrupan sin la cifra, que está en el JSON de cada pasada.
        let pegas = Dictionary(grouping: todas.flatMap { p in
            p.pegas.map { ($0.replacingOccurrences(of: "ocupaba [0-9.]+ núcleos", with: "ocupaba más núcleos de lo admitido", options: .regularExpression), p.app.nombre) }
        }, by: { $0.0 })
        for (motivo, v) in pegas.sorted(by: { $0.key < $1.key }) {
            let cuantas = Dictionary(grouping: v, by: { $0.1 }).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.count)" }
            avisos.append("Pasadas marcadas (\(cuantas.joined(separator: ", "))): \(motivo).")
        }
        s += avisos.isEmpty ? "Ninguna pasada contaminada.\n" : avisos.map { "- \($0)\n" }.joined()
        s += "\nQué significa cada cosa y qué no mide este banco: `docs/COMPARATIVA.md`.\n"
        return s
    }
}
