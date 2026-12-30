// Analizador de latencia: recibe una grabación (fotogramas en gris con su marca de tiempo) y dice
// cuándo empieza y cuándo termina de cambiar la ventana. No sabe de qué app es.
import Foundation

struct Grabacion {
    struct Fotograma { let t: Double; let px: [UInt8] }
    var ancho: Int
    var alto: Int
    /// Momento del clic, en el mismo reloj que los fotogramas. Nil si no se conoce.
    var t0: Double?
    /// Solo hay fotograma cuando el sistema recompone la ventana; entre dos, la imagen no cambió.
    var fotogramas: [Fotograma]
    /// Hasta cuándo se grabó, aunque no llegasen más fotogramas.
    var fin: Double

    private struct Cabecera: Codable { var ancho, alto: Int; var t0: Double?; var fin: Double; var tiempos: [Double] }

    /// Formato propio: longitud de la cabecera (4 bytes), cabecera JSON y los fotogramas seguidos.
    func guarda(_ url: URL) throws {
        let c = try JSONEncoder().encode(Cabecera(ancho: ancho, alto: alto, t0: t0, fin: fin, tiempos: fotogramas.map(\.t)))
        var d = withUnsafeBytes(of: UInt32(c.count).littleEndian) { Data($0) }
        d.append(c)
        fotogramas.forEach { d.append(contentsOf: $0.px) }
        try d.write(to: url)
    }

    static func lee(_ url: URL) throws -> Grabacion {
        let d = [UInt8](try Data(contentsOf: url))
        guard d.count > 4 else { throw Fallo(texto: "Grabación vacía", codigo: 2) }
        let n = Int(d[0]) | Int(d[1]) << 8 | Int(d[2]) << 16 | Int(d[3]) << 24
        guard d.count >= 4 + n else { throw Fallo(texto: "Grabación cortada", codigo: 2) }
        let c = try JSONDecoder().decode(Cabecera.self, from: Data(d[4..<(4 + n)]))
        let tam = c.ancho * c.alto
        guard d.count == 4 + n + tam * c.tiempos.count else { throw Fallo(texto: "Grabación cortada", codigo: 2) }
        return Grabacion(ancho: c.ancho, alto: c.alto, t0: c.t0, fotogramas: c.tiempos.enumerated().map { i, t in
            Fotograma(t: t, px: Array(d[(4 + n + i * tam)..<(4 + n + (i + 1) * tam)]))
        }, fin: c.fin)
    }
}

struct Criterio: Codable {
    /// Diferencia de gris (0–255) para que un punto cuente como cambiado.
    var umbralPunto = 10
    /// Parte de la ventana que ha de cambiar para que cuente: por debajo quedan el cursor de texto
    /// que parpadea y el ruido.
    var umbralArea = 0.0005
    /// Segundos sin cambios para dar el contenido por estable.
    var quieto = 1.0
    /// Zonas que no se miran, en tantos por uno de la ventana: x, y, ancho, alto.
    var ignorar: [[Double]] = []
}

struct Latencia: Codable {
    var primerCambioMs: Double?
    var casiCompletoMs: Double?
    var estableMs: Double?
    /// No necesita saber cuándo fue el clic.
    var duracionCambioMs: Double?
    var cambios: Int
    /// La ventana ya se movía antes del clic: la cifra no vale.
    var baseInestable: Bool
    /// La grabación acabó sin llegar a estar quieta.
    var sinEstabilizar: Bool
}

enum Analizador {
    static func analiza(_ g: Grabacion, _ c: Criterio) -> Latencia {
        var r = Latencia(cambios: 0, baseInestable: false, sinEstabilizar: false)
        guard let primero = g.fotogramas.first else { return r }
        var mirar = [Int]()
        mirar.reserveCapacity(g.ancho * g.alto)
        for y in 0..<g.alto {
            for x in 0..<g.ancho {
                let u = (Double(x) + 0.5) / Double(g.ancho), v = (Double(y) + 0.5) / Double(g.alto)
                if !c.ignorar.contains(where: { $0.count == 4 && u >= $0[0] && u < $0[0] + $0[2] && v >= $0[1] && v < $0[1] + $0[3] }) {
                    mirar.append(y * g.ancho + x)
                }
            }
        }
        guard !mirar.isEmpty else { return r }
        func distinto(_ a: [UInt8], _ b: [UInt8]) -> Double {
            var n = 0
            a.withUnsafeBufferPointer { a in
                b.withUnsafeBufferPointer { b in
                    for i in mirar where abs(Int(a[i]) - Int(b[i])) > c.umbralPunto { n += 1 }
                }
            }
            return Double(n) / Double(mirar.count)
        }

        // Se compara con el último fotograma que contó como cambio, no con el anterior: así un
        // fundido lento, imperceptible de un fotograma al siguiente, también se ve.
        var referencia = primero.px
        var cambios: [Int] = []
        for i in g.fotogramas.indices.dropFirst() where distinto(g.fotogramas[i].px, referencia) > c.umbralArea {
            cambios.append(i)
            referencia = g.fotogramas[i].px
        }
        let origen = g.t0
        if let t0 = origen {
            r.baseInestable = cambios.contains { g.fotogramas[$0].t < t0 && g.fotogramas[$0].t > t0 - 0.5 }
            cambios.removeAll { g.fotogramas[$0].t < t0 }
        }
        guard let a = cambios.first else { return r }
        // El último cambio es el que va seguido de `quieto` segundos sin otro.
        var ultimo = a, hay = 1
        for i in cambios.dropFirst() {
            if g.fotogramas[i].t - g.fotogramas[ultimo].t >= c.quieto { break }
            ultimo = i
            hay += 1
        }
        let siguiente = cambios.first { $0 > ultimo }.map { g.fotogramas[$0].t } ?? g.fin
        r.sinEstabilizar = siguiente - g.fotogramas[ultimo].t < c.quieto
        r.cambios = hay
        let tA = g.fotogramas[a].t, tU = g.fotogramas[ultimo].t
        r.duracionCambioMs = (tU - tA) * 1000

        // «Casi completo»: desde cuándo la imagen difiere de la final en menos del 5 % de lo que cambió.
        let final = g.fotogramas[ultimo].px
        let salto = distinto(g.fotogramas[a - 1].px, final)
        var casi = tU
        if salto > c.umbralArea {
            for i in stride(from: ultimo, through: a, by: -1) {
                if distinto(g.fotogramas[i].px, final) > 0.05 * salto { break }
                casi = g.fotogramas[i].t
            }
        }
        let cero = origen ?? tA
        r.casiCompletoMs = (casi - cero) * 1000
        r.estableMs = (tU - cero) * 1000
        if origen != nil { r.primerCambioMs = (tA - cero) * 1000 }
        return r
    }
}

// MARK: Prueba con grabaciones inventadas

enum Sintetico {
    /// Pinta a 60 fotogramas por segundo lo que diga `pinta` y da la grabación. El clic es en t = 1 s.
    static func graba(_ segundos: Double, _ pinta: (Double, inout [UInt8], Int, Int) -> Void) -> Grabacion {
        let w = 300, h = 200
        var f: [Grabacion.Fotograma] = []
        for i in 0..<Int(segundos * 60) {
            let t = Double(i) / 60
            var px = [UInt8](repeating: 40, count: w * h)
            pinta(t - 1, &px, w, h)
            if f.last?.px != px { f.append(.init(t: t, px: px)) }  // como la captura real: solo si cambia
        }
        return Grabacion(ancho: w, alto: h, t0: 1, fotogramas: f, fin: segundos)
    }

    static func rellena(_ px: inout [UInt8], _ w: Int, _ x: Range<Int>, _ y: Range<Int>, _ v: UInt8) {
        for j in y { for i in x { px[j * w + i] = v } }
    }

    static func prueba(_ carpeta: URL?) -> Bool {
        let cursor: (Double, inout [UInt8], Int) -> Void = { t, px, w in
            if Int(t * 2 + 10) % 2 == 0 { rellena(&px, w, 10..<11, 10..<20, 255) }
        }
        let casos: [(String, Grabacion, primero: Double?, casi: Double?, estable: Double?, base: Bool, sinFin: Bool)] = [
            ("cambio de golpe a los 100 ms", graba(4) { t, px, w, h in
                if t >= 0.1 { rellena(&px, w, 0..<w, 0..<h, 200) }
            }, 100, 100, 100, false, false),
            ("fundido lento de 0 a 1000 ms", graba(5) { t, px, w, h in
                rellena(&px, w, 0..<w, 0..<h, UInt8(40 + 160 * min(1, max(0, t))))
            }, 69, 938, 1000, false, false),
            ("lista a los 50 ms y seis carátulas hasta los 800", graba(5) { t, px, w, h in
                if t >= 0.05 { rellena(&px, w, 0..<w, 100..<h, 120) }
                for k in 0..<6 where t >= 0.3 + Double(k) * 0.1 { rellena(&px, w, k * 50..<k * 50 + 40, 0..<40, 220) }
            }, 50, 700, 800, false, false),  // sin la última carátula falta el 4 %: ya es «casi completo»
            ("hoja entera a los 50 ms y un icono diminuto a los 900", graba(5) { t, px, w, h in
                if t >= 0.05 { rellena(&px, w, 0..<w, 0..<h, 120) }
                if t >= 0.9 { rellena(&px, w, 0..<10, 0..<10, 255) }
            }, 50, 50, 900, false, false),
            ("solo parpadea el cursor de texto", graba(4) { t, px, w, _ in cursor(t, &px, w) }, nil, nil, nil, false, false),
            ("cursor parpadeando y cambio a los 200 ms", graba(4) { t, px, w, h in
                if t >= 0.2 { rellena(&px, w, 0..<w, 50..<h, 200) }
                cursor(t, &px, w)
            }, 200, 200, 200, false, false),
            ("ya se movía antes del clic", graba(4) { t, px, w, h in
                rellena(&px, w, 0..<w, 0..<h, UInt8(60 + (Int((t + 1) * 60) % 2) * 100))
            }, 0, nil, nil, true, true),
        ]
        var bien = true
        for (i, c) in casos.enumerated() {
            var g = c.1
            if let carpeta {  // de paso se prueba el fichero
                let u = carpeta.appendingPathComponent("sintetico-\(i).grab")
                do { try g.guarda(u); g = try Grabacion.lee(u) } catch { print("MAL  no se pudo guardar y leer \(u.path): \(error)"); bien = false }
                try? FileManager.default.removeItem(at: u)
            }
            let r = Analizador.analiza(g, Criterio())
            func ok(_ a: Double?, _ b: Double?) -> Bool {
                switch (a, b) {
                case (nil, nil): true
                case let (a?, b?): abs(a - b) <= 17.5
                default: false
                }
            }
            let va = ok(r.primerCambioMs, c.primero) && (c.sinFin || (ok(r.casiCompletoMs, c.casi) && ok(r.estableMs, c.estable)))
                && r.baseInestable == c.base && r.sinEstabilizar == c.sinFin
            bien = bien && va
            let f = { (x: Double?) in x.map { String(format: "%.0f", $0) } ?? "—" }
            print("\(va ? "bien" : "MAL ") \(c.0): primer cambio \(f(r.primerCambioMs)) (esperado \(f(c.primero))), casi completo \(f(r.casiCompletoMs)) (\(f(c.casi))), estable \(f(r.estableMs)) (\(f(c.estable)))\(r.baseInestable ? ", base inestable" : "")\(r.sinEstabilizar ? ", sin estabilizar" : "")")
        }
        return bien
    }
}
