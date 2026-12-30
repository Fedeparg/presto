// Genera todo lo de esta carpeta: SVG por capas, documentos .icon, PNG y hojas de contactos.
//
//   swift design/icono/generar.swift final      (el icono elegido: App/AppIcon.icon, plantillas y final.png)
//   swift design/icono/generar.swift 1          (las propuestas de la primera ronda; con 2, las de la segunda)
//   swift design/icono/generar.swift            (todo)
//
// No abre ninguna ventana. El cristal lo dibuja `ictool`, la herramienta de línea de órdenes que
// viene dentro de Icon Composer (Xcode), así que lo que se ve en las hojas es el tratamiento real
// del sistema y no una imitación.

import AppKit
import CoreText

// MARK: - Geometría

typealias P = CGPoint
func + (a: P, b: P) -> P { P(x: a.x + b.x, y: a.y + b.y) }
func - (a: P, b: P) -> P { P(x: a.x - b.x, y: a.y - b.y) }
func * (a: P, k: CGFloat) -> P { P(x: a.x * k, y: a.y * k) }
func dot(_ a: P, _ b: P) -> CGFloat { a.x * b.x + a.y * b.y }
func len(_ a: P) -> CGFloat { hypot(a.x, a.y) }

enum Tramo { case mover(P), linea(P), curva(P, P, P), cerrar }

/// Un trazado. Coordenadas con la Y hacia abajo, como en SVG.
struct Trazado {
    var tramos: [Tramo] = []

    func transformado(_ f: (P) -> P) -> Trazado {
        Trazado(tramos: tramos.map {
            switch $0 {
            case .mover(let p): .mover(f(p))
            case .linea(let p): .linea(f(p))
            case .curva(let a, let b, let c): .curva(f(a), f(b), f(c))
            case .cerrar: .cerrar
            }
        })
    }

    var cg: CGPath {
        let r = CGMutablePath()
        for t in tramos {
            switch t {
            case .mover(let p): r.move(to: p)
            case .linea(let p): r.addLine(to: p)
            case .curva(let a, let b, let c): r.addCurve(to: c, control1: a, control2: b)
            case .cerrar: r.closeSubpath()
            }
        }
        return r
    }

    var svg: String {
        func n(_ v: CGFloat) -> String {
            let s = String(format: "%.1f", v)
            return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
        }
        func c(_ p: P) -> String { n(p.x) + " " + n(p.y) }
        return tramos.map {
            switch $0 {
            case .mover(let p): "M" + c(p)
            case .linea(let p): "L" + c(p)
            case .curva(let a, let b, let d): "C" + c(a) + " " + c(b) + " " + c(d)
            case .cerrar: "Z"
            }
        }.joined()
    }
}

/// Polígono con un radio por esquina.
func poligono(_ v: [(P, CGFloat)]) -> Trazado {
    var t: [Tramo] = []
    let n = v.count
    for i in 0..<n {
        let (p, r) = v[i]
        let a = v[(i + n - 1) % n].0, b = v[(i + 1) % n].0
        let ua = (a - p) * (1 / len(a - p)), ub = (b - p) * (1 / len(b - p))
        let ang = acos(max(-1, min(1, dot(ua, ub))))
        // Distancia de la esquina al punto de tangencia, sin pasar de la mitad del lado.
        let d = min(r / tan(ang / 2), len(a - p) * 0.5, len(b - p) * 0.5)
        if r <= 0 {
            t.append(i == 0 ? .mover(p) : .linea(p))
        } else {
            let radio = d * tan(ang / 2)
            let k = 4 / 3 * tan((.pi - ang) / 4) * radio
            let e = p + ua * d, s = p + ub * d
            t.append(i == 0 ? .mover(e) : .linea(e))
            t.append(.curva(e - ua * k, s - ub * k, s))
        }
    }
    t.append(.cerrar)
    return Trazado(tramos: t)
}

struct Elipse {
    var c: P, rx: CGFloat, ry: CGFloat, giro: CGFloat  // giro en grados, positivo = sube a la derecha
    var u: P { P(x: cos(giro * .pi / 180), y: -sin(giro * .pi / 180)) }
    var v: P { P(x: -u.y, y: u.x) }

    var trazado: Trazado {
        let k: CGFloat = 0.5523
        func q(_ a: CGFloat, _ b: CGFloat) -> P { c + u * (a * rx) + v * (b * ry) }
        return Trazado(tramos: [
            .mover(q(1, 0)), .curva(q(1, k), q(k, 1), q(0, 1)), .curva(q(-k, 1), q(-1, k), q(-1, 0)),
            .curva(q(-1, -k), q(-k, -1), q(0, -1)), .curva(q(k, -1), q(1, -k), q(1, 0)), .cerrar,
        ])
    }

    /// Punto del borde donde una recta de normal `n` toca la elipse por la derecha.
    func tangente(_ n: P) -> P {
        let a = rx * dot(n, u), b = ry * dot(n, v), h = hypot(a, b)
        return c + u * (rx * a / h) + v * (ry * b / h)
    }
}

/// Dos semicorcheas unidas. La unidad es el alto de la cabeza (un «espacio» de pentagrama).
struct Pareja {
    var rx: CGFloat = 0.62, ry: CGFloat = 0.45, giro: CGFloat = 24  // cabeza
    var separacion: CGFloat = 2.6   // entre cabezas
    var subida: CGFloat = 0.45      // cuánto sube la segunda nota (y con ella las barras)
    var alto: CGFloat = 3.1         // de la cabeza al extremo de la plica
    var plica: CGFloat = 0.2
    var barra: CGFloat = 0.5
    var hueco: CGFloat = 0.3
    var inclinacion: CGFloat = 0    // grados hacia delante
    var esquina: CGFloat = 0.05, interior: CGFloat = 0.03

    var k: CGFloat { tan(inclinacion * .pi / 180) }
    var pendiente: CGFloat { subida / separacion }
    var c1: P { .zero }
    var c2: P { P(x: separacion + k * subida, y: -subida) }
    var cabezas: [Elipse] { [c1, c2].map { Elipse(c: $0, rx: rx, ry: ry, giro: giro) } }

    /// Puntos donde el borde derecho de cada plica toca su cabeza.
    var toques: [P] {
        let n = P(x: cos(inclinacion * .pi / 180), y: sin(inclinacion * .pi / 180))
        return cabezas.map { $0.tangente(n) }
    }
    /// Punto sobre la recta `x0` (medida a la altura de `ref`) a `h` por encima de la línea base de las barras.
    func enPlica(_ ref: P, _ dx: CGFloat, _ bajo: CGFloat) -> P {
        // borde de plica: x = ref.x + dx + k*(ref.y - y); línea de barra: y = y0 - pendiente*(x - x0) + bajo
        let x0 = toques[0].x, y0 = -alto
        let X = ref.x + dx + k * ref.y
        // x = X - k*y ; y = y0 + bajo - s*(x - x0)
        let s = pendiente
        let y = (y0 + bajo - s * (X - x0)) / (1 - s * k)
        return P(x: X - k * y, y: y)
    }

    /// Plicas y barras en una sola pieza, con el hueco entre barras calado.
    var marco: Trazado {
        let t = toques, w = plica / cos(inclinacion * .pi / 180)
        let total = 2 * barra + hueco
        var r = poligono([
            (P(x: t[0].x - w, y: t[0].y), 0), (enPlica(t[0], -w, 0), esquina),
            (enPlica(t[1], 0, 0), esquina), (t[1], 0),
            (P(x: t[1].x - w, y: t[1].y), 0), (enPlica(t[1], -w, total), interior),
            (enPlica(t[0], 0, total), interior), (t[0], 0),
        ])
        r.tramos += poligono([
            (enPlica(t[0], 0, barra), interior), (enPlica(t[0], 0, barra + hueco), interior),
            (enPlica(t[1], -w, barra + hueco), interior), (enPlica(t[1], -w, barra), interior),
        ]).tramos
        return r
    }
    /// Solo las plicas, recortadas un poco por debajo del canto superior.
    func plicas(_ bajo: CGFloat = 0) -> [Trazado] {
        let w = plica / cos(inclinacion * .pi / 180)
        return toques.map { t in
            poligono([(P(x: t.x - w, y: t.y), 0), (enPlica(t, -w, bajo), esquina), (enPlica(t, 0, bajo), esquina), (t, 0)])
        }
    }
    /// Una barra suelta (0 = la de arriba), que puede sobresalir por cada lado.
    func barraSuelta(_ i: Int, izquierda: CGFloat = 0, derecha: CGFloat = 0, radio: CGFloat) -> Trazado {
        let w = plica / cos(inclinacion * .pi / 180), y = CGFloat(i) * (barra + hueco), t = toques
        return poligono([
            (enPlica(t[0], -w - izquierda, y + barra), radio), (enPlica(t[0], -w - izquierda, y), radio),
            (enPlica(t[1], derecha, y), radio), (enPlica(t[1], derecha, y + barra), radio),
        ])
    }
    /// Trozo de estela a la izquierda, alineado con la barra `i`, entre dos distancias.
    /// `afilado` recorta el extremo de atrás por arriba y por abajo.
    func estela(_ i: Int, desde a: CGFloat, hasta b: CGFloat, afilado f: CGFloat = 0, radio: CGFloat) -> Trazado {
        let w = plica / cos(inclinacion * .pi / 180), y = CGFloat(i) * (barra + hueco), t = toques[0]
        return poligono([
            (enPlica(t, -w - b, y + barra - f), radio), (enPlica(t, -w - b, y + f), radio),
            (enPlica(t, -w - a, y), radio), (enPlica(t, -w - a, y + barra), radio),
        ])
    }
}

extension Pareja {
    /// Racha horizontal detrás de la primera plica, centrada a la altura `y`. Las distancias se miden desde
    /// el canto izquierdo de la plica; el extremo de atrás mide `punta` de grueso.
    func racha(_ y: CGFloat, grueso g: CGFloat, desde a: CGFloat, hasta b: CGFloat, punta: CGFloat = 0.1,
               radio: CGFloat = 0.05, arriba: Bool = false) -> Trazado {
        let t = toques[0], w = plica / cos(inclinacion * .pi / 180)
        func q(_ d: CGFloat, _ y: CGFloat) -> P { P(x: t.x - w + k * (t.y - y) - d, y: y) }
        let yp = arriba ? y - (g - punta) / 2 : y   // la punta, centrada o a ras del canto superior
        return poligono([
            (q(b, yp + punta / 2), min(radio, punta / 2)), (q(b, yp - punta / 2), min(radio, punta / 2)),
            (q(a, y - g / 2), radio), (q(a, y + g / 2), radio),
        ])
    }
    /// Altura del centro de la barra `i` (solo con barras horizontales).
    func alturaBarra(_ i: Int) -> CGFloat { -alto + barra / 2 + CGFloat(i) * (barra + hueco) }
}

// MARK: - Propuestas

struct Color {
    var r, g, b: CGFloat
    init(_ hex: UInt32) {
        r = CGFloat(hex >> 16 & 255) / 255; g = CGFloat(hex >> 8 & 255) / 255; b = CGFloat(hex & 255) / 255
    }
    var svg: String { String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255)) }
    var icono: String { String(format: "srgb:%.5f,%.5f,%.5f,1.00000", r, g, b) }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
}

struct Capa {
    var nombre: String
    var formas: [Trazado]
    var claro: Color, oscuro: Color
    var mono: Color = Color(0xFFFFFF)
    var desvanece: (P, P)? = nil   // de opaco a transparente entre estos dos puntos
}

struct Propuesta {
    var numero: Int, id: String, nombre: String, lema: String
    var alternativa = false
    var fondoClaro: (Color, Color), fondoOscuro: (Color, Color)
    var capas: [Capa]
    var pequena: [Capa]? = nil    // versión para 16 píxeles, ya colocada en la rejilla
    var translucida = true        // el cristal aclara los glifos oscuros: en ellos se quita la transparencia
    var brilloOscuro = false      // con el glifo opaco, conservar el brillo del borde en oscuro y tintado
    var caja: CGFloat = 600       // lado de la caja en la que se encaja el glifo
    // La ronda 2 se numera 21, 22… y se enseña como 2.1, 2.2…
    var etiqueta: String { numero > 20 ? "2.\(numero - 20)" : "\(numero)" }
    var carpeta: String { numero > 20 ? "ronda-2/\(etiqueta)-\(id)" : String(format: "%02d-%@", numero, id) }
}

/// Escala el glifo y lo centra a medio camino entre su caja y su centro de masas (centrado óptico).
func encajar(_ capas: [Capa], _ lado: CGFloat) -> [Capa] {
    let todo = CGMutablePath()
    capas.forEach { $0.formas.forEach { todo.addPath($0.cg) } }
    let b = todo.boundingBoxOfPath
    let e = min(lado / b.width, lado / b.height)
    // Centro de masas por muestreo.
    var sx: CGFloat = 0, sy: CGFloat = 0, n: CGFloat = 0
    let paso = max(b.width, b.height) / 160
    let cgs = capas.flatMap { $0.formas.map(\.cg) }
    for y in stride(from: b.minY, to: b.maxY, by: paso) {
        for x in stride(from: b.minX, to: b.maxX, by: paso)
        where cgs.contains(where: { $0.contains(P(x: x, y: y), using: .evenOdd) }) { sx += x; sy += y; n += 1 }
    }
    let centro = P(x: b.midX * 0.6 + sx / n * 0.4, y: b.midY * 0.75 + sy / n * 0.25)
    return capas.map { c in
        var c = c
        func f(_ p: P) -> P { (p - centro) * e + P(x: 512, y: 512) }
        c.formas = c.formas.map { $0.transformado(f) }
        c.desvanece = c.desvanece.map { (f($0.0), f($0.1)) }
        return c
    }
}

/// Rejilla de 16 píxeles. El cuadrado del icono ocupa 824 de 1024 y empieza en 100, así que un píxel del
/// lienzo de 16 mide 79,5 unidades del SVG y el centro cae entre los píxeles 8 y 9.
let pixel: CGFloat = 64.0 * 1024 / 824
func enRejilla(_ capas: [Capa], x: CGFloat, y: CGFloat) -> [Capa] {
    capas.map { c in
        var c = c
        c.formas = c.formas.map { $0.transformado { P(x: 512 + ($0.x + x - 8) * pixel, y: 512 + ($0.y + y - 8) * pixel) } }
        return c
    }
}
/// Pareja medida en píxeles: barras de 1 px con 1 px de hueco, horizontales, en las filas 5 y 7.
func parejaPixel(rx: CGFloat = 1.25, ry: CGFloat = 1.05, giro: CGFloat = 0, separacion: CGFloat = 5,
                 plica: CGFloat = 1, inclinacion: CGFloat = 0, esquina: CGFloat = 0.08, interior: CGFloat = 0) -> Pareja {
    Pareja(rx: rx, ry: ry, giro: giro, separacion: separacion, subida: 0, alto: 6.95, plica: plica,
           barra: 1, hueco: 1, inclinacion: inclinacion, esquina: esquina, interior: interior)
}

func glifo(_ p: Pareja, _ claro: UInt32, _ oscuro: UInt32) -> [Capa] {
    [Capa(nombre: "glifo", formas: [p.marco] + p.cabezas.map(\.trazado), claro: Color(claro), oscuro: Color(oscuro))]
}

/// Una semicorchea cuyas barras se cierran en la panza de una «P». `cortes` son ranuras que entran desde
/// la izquierda: altura del centro, grueso y profundidad.
func conPanza(_ p: Pareja, _ largo: CGFloat, cortes: [(CGFloat, CGFloat, CGFloat)] = []) -> [Capa] {
    let t = p.toques[0], w = p.plica / cos(p.inclinacion * .pi / 180), alto = 2 * p.barra + p.hueco
    var muescas: [(P, CGFloat)] = []
    for (y, g, l) in cortes {   // de abajo arriba
        func q(_ d: CGFloat, _ y: CGFloat) -> P { P(x: t.x - w + p.k * (t.y - y) + d, y: y) }
        muescas += [(q(0, y + g / 2), 0.02), (q(l, y + g / 2), 0.02), (q(l, y - g / 2), 0.02), (q(0, y - g / 2), 0.02)]
    }
    var r = poligono([(P(x: t.x - w, y: t.y), 0)] + muescas + [
        (p.enPlica(t, -w, 0), p.esquina), (p.enPlica(t, largo, 0), alto / 2),
        (p.enPlica(t, largo, alto), alto / 2), (p.enPlica(t, 0, alto), 0.03), (t, 0),
    ])
    r.tramos += poligono([
        (p.enPlica(t, 0, p.barra), 0.03), (p.enPlica(t, 0, p.barra + p.hueco), 0.03),
        (p.enPlica(t, largo - p.barra, p.barra + p.hueco), p.hueco / 2),
        (p.enPlica(t, largo - p.barra, p.barra), p.hueco / 2),
    ]).tramos
    return [Capa(nombre: "glifo", formas: [r, p.cabezas[0].trazado], claro: Color(0xFFFFFF), oscuro: Color(0x5FE9D0))]
}

let propuestas: [Propuesta] = {
    var lista: [Propuesta] = []

    // 1. Proporciones de grabado (SMuFL: barra 0,5 y separación 0,25 espacios), con la plica engordada.
    let partitura = Pareja(rx: 0.64, ry: 0.44, giro: 26, separacion: 2.75, subida: 0.5, alto: 3.35,
                           plica: 0.17, barra: 0.5, hueco: 0.27, esquina: 0.02, interior: 0)
    let partituraP = parejaPixel(rx: 1.4, ry: 1, giro: 18, plica: 0.75)
    lista.append(Propuesta(
        numero: 1, id: "partitura", nombre: "Partitura", lema: "Sobria: tal como se imprime en papel",
        fondoClaro: (Color(0xFFFBF1), Color(0xEFE3CB)), fondoOscuro: (Color(0x2A3350), Color(0x141A2E)),
        capas: glifo(partitura, 0x1B2550, 0xF6EBD3), pequena: enRejilla(glifo(partituraP, 0x1B2550, 0xF6EBD3), x: 4.95, y: 10.95),
        translucida: false, caja: 590))

    // 2. Cursiva: todo el conjunto echado hacia delante, esquinas suaves.
    let cursiva = Pareja(rx: 0.68, ry: 0.5, giro: 20, separacion: 2.4, subida: 0.28, alto: 3.2,
                         plica: 0.34, barra: 0.52, hueco: 0.46, inclinacion: 13, esquina: 0.16, interior: 0.06)
    lista.append(Propuesta(
        numero: 2, id: "cursiva", nombre: "Cursiva", lema: "La nota echada hacia delante",
        fondoClaro: (Color(0xFFE14A), Color(0xFFC400)), fondoOscuro: (Color(0x2E2A18), Color(0x14120A)),
        capas: glifo(cursiva, 0x1C1A10, 0xFFD52E),
        pequena: enRejilla(glifo(parejaPixel(rx: 1.35, giro: 14, inclinacion: 9, esquina: 0.2), 0x1C1A10, 0xFFD52E), x: 4.3, y: 10.95),
        translucida: false, caja: 650))

    // 3. Estela: las barras dejan atrás dos trozos sueltos.
    let veloz = Pareja(rx: 0.66, ry: 0.46, giro: 16, separacion: 2.2, subida: 0.16, alto: 2.95,
                       plica: 0.32, barra: 0.5, hueco: 0.34, inclinacion: 20, esquina: 0.05, interior: 0.03)
    func conEstela(_ p: Pareja, _ estela: [Trazado]) -> [Capa] {
        [Capa(nombre: "estela", formas: estela, claro: Color(0xFFDD94), oscuro: Color(0xD9711F), mono: Color(0xB8B8B8))]
            + glifo(p, 0xFFFFFF, 0xFFB13D)
    }
    let velozP = parejaPixel(rx: 1.3, ry: 1, giro: 10, separacion: 4.6, inclinacion: 9)
    lista.append(Propuesta(
        numero: 3, id: "estela", nombre: "Estela", lema: "Velocidad a tope: las barras dejan rastro",
        fondoClaro: (Color(0xFA7A14), Color(0xD63A06)), fondoOscuro: (Color(0x3A2114), Color(0x170C07)),
        capas: conEstela(veloz, [veloz.estela(0, desde: 0.22, hasta: 1.75, afilado: 0.17, radio: 0.05),
                                 veloz.estela(1, desde: 0.22, hasta: 1.15, afilado: 0.17, radio: 0.05)]),
        pequena: enRejilla(conEstela(velozP, [velozP.estela(0, desde: 0.6, hasta: 2.4, radio: 0),
                                              velozP.estela(1, desde: 0.6, hasta: 1.7, radio: 0)]), x: 4.9, y: 10.95),
        caja: 700))

    // 4. Dieciséis: pensada desde la rejilla de 16 píxeles; barras horizontales, cabezas redondas.
    let dieciseis = parejaPixel()
    lista.append(Propuesta(
        numero: 4, id: "dieciseis", nombre: "Dieciséis", lema: "Hecha para leerse a 16 píxeles",
        fondoClaro: (Color(0x9BE8FF), Color(0x3DBDFB)), fondoOscuro: (Color(0x12324F), Color(0x081627)),
        capas: enRejilla(glifo(dieciseis, 0x08233F, 0x6FDCFF), x: 5.15, y: 10.95), translucida: false, caja: 0))

    // 5. Dos cintas: las barras son dos piezas de color cruzadas sobre las plicas.
    func conCintas(_ p: Pareja, vuelo: CGFloat, radio: CGFloat) -> [Capa] {
        [Capa(nombre: "notas", formas: p.plicas(0.12) + p.cabezas.map(\.trazado),
              claro: Color(0xFFFFFF), oscuro: Color(0xCFC8FF), mono: Color(0xC4C4C4)),
         Capa(nombre: "barras", formas: [0, 1].map { p.barraSuelta($0, izquierda: vuelo, derecha: vuelo, radio: radio) },
              claro: Color(0xFFC93C), oscuro: Color(0xFFC145))]
    }
    let cintas = Pareja(rx: 0.6, ry: 0.6, giro: 0, separacion: 2.3, subida: 0.5, alto: 3.2,
                        plica: 0.3, barra: 0.56, hueco: 0.3, esquina: 0.15, interior: 0)
    lista.append(Propuesta(
        numero: 5, id: "cintas", nombre: "Dos cintas", lema: "Las dos barras, en color y por encima",
        fondoClaro: (Color(0x5B4BE0), Color(0x2C1C96)), fondoOscuro: (Color(0x221C4A), Color(0x0E0B22)),
        capas: conCintas(cintas, vuelo: 0.3, radio: 0.28),
        pequena: enRejilla(conCintas(parejaPixel(rx: 1.2, ry: 1.15), vuelo: 0.5, radio: 0.2), x: 5.1, y: 10.95),
        caja: 610))

    // 6. Un trazo: línea de grosor constante, un solo color.
    let trazo = Pareja(rx: 0.5, ry: 0.5, giro: 0, separacion: 2.7, subida: 0.34, alto: 3.0,
                       plica: 0.24, barra: 0.24, hueco: 0.44, esquina: 0.42, interior: 0.18)
    lista.append(Propuesta(
        numero: 6, id: "trazo", nombre: "Un trazo", lema: "Línea fina de un solo color",
        fondoClaro: (Color(0x59636F), Color(0x272D35)), fondoOscuro: (Color(0x2B2F35), Color(0x121417)),
        capas: glifo(trazo, 0xFFFFFF, 0xE6EBF0), 
        pequena: enRejilla(glifo(parejaPixel(rx: 1.1, plica: 0.8, esquina: 0.7), 0xFFFFFF, 0xE6EBF0), x: 5.2, y: 10.95),
        caja: 580))

    // 7. Bloque: una masa maciza; las barras se leen por la rendija que las separa.
    let bloque = Pareja(rx: 0.74, ry: 0.6, giro: 18, separacion: 2.0, subida: 0.62, alto: 2.95,
                        plica: 0.62, barra: 0.72, hueco: 0.24, esquina: 0, interior: 0)
    lista.append(Propuesta(
        numero: 7, id: "bloque", nombre: "Bloque", lema: "Una pieza maciza con una rendija",
        fondoClaro: (Color(0xD3F75A), Color(0x8FDB1E)), fondoOscuro: (Color(0x1F3016), Color(0x0C1408)),
        capas: glifo(bloque, 0x14290C, 0xB9F03C), 
        pequena: enRejilla(glifo(parejaPixel(rx: 1.6, ry: 1.25, giro: 10, separacion: 4.6, plica: 1.4),
                                 0x14290C, 0xB9F03C), x: 4.95, y: 10.95),
        translucida: false, caja: 610))

    // 8. Alternativa: una sola semicorchea cuyas barras se cierran en la panza de una «P».
    let pe = Pareja(rx: 0.74, ry: 0.54, giro: 20, separacion: 2, subida: 0, alto: 3.4, plica: 0.46,
                    barra: 0.5, hueco: 0.52, inclinacion: 10, esquina: 0.08)
    lista.append(Propuesta(
        numero: 8, id: "p-de-presto", nombre: "P de Presto", lema: "Se sale de la idea: nota que es una «P»",
        alternativa: true,
        fondoClaro: (Color(0x12B3A0), Color(0x046C70)), fondoOscuro: (Color(0x0F3A3A), Color(0x061A1B)),
        capas: conPanza(pe, 1.75),
        pequena: enRejilla(conPanza(parejaPixel(rx: 1.4, ry: 1.05, giro: 12, inclinacion: 6), 3.4), x: 5.7, y: 10.95),
        caja: 610))

    return lista.map { p in
        var p = p
        if p.caja > 0 { p.capas = encajar(p.capas, p.caja) }   // 0 = ya viene colocada en la rejilla
        return p
    }
}()

// MARK: - Ronda 2: la «P» con estela

struct Paleta {
    var nombre: String
    var fondoClaro: (Color, Color), fondoOscuro: (Color, Color)
    var glifo: (Color, Color), estela: (Color, Color)   // (clara, oscura)
    var translucida = true
}
/// Los fondos y el glifo son los de la primera ronda.
func paleta(_ nombre: String, como n: Int, estela: (UInt32, UInt32), glifo: (UInt32, UInt32)? = nil) -> Paleta {
    let p = propuestas[n - 1], g = p.capas.first { $0.nombre == "glifo" }
    return Paleta(nombre: nombre, fondoClaro: p.fondoClaro, fondoOscuro: p.fondoOscuro,
                  glifo: glifo.map { (Color($0.0), Color($0.1)) } ?? (g!.claro, g!.oscuro),
                  estela: (Color(estela.0), Color(estela.1)), translucida: p.translucida)
}
let turquesa = paleta("Turquesa", como: 8, estela: (0xA6F7E4, 0x2C9C8B))
let naranja = paleta("Naranja", como: 3, estela: (0xFFDD94, 0xD9711F))
let paletas = [
    turquesa, naranja,
    paleta("Amarillo", como: 2, estela: (0xA56300, 0xB5860F)),
    paleta("Celeste", como: 4, estela: (0x1B6FB3, 0x2F86B5)),
    paleta("Violeta", como: 5, estela: (0xFFC93C, 0xFFC145), glifo: (0xFFFFFF, 0xCFC8FF)),
    paleta("Lima", como: 7, estela: (0x4C7F12, 0x6E9A1E)),
]

extension Propuesta {
    func con(_ c: Paleta) -> Propuesta {
        func pintar(_ capas: [Capa]) -> [Capa] {
            capas.map { k in
                var k = k
                (k.claro, k.oscuro) = k.nombre == "estela" ? c.estela : c.glifo
                k.mono = k.nombre == "estela" ? Color(0xB8B8B8) : Color(0xFFFFFF)
                return k
            }
        }
        var p = self
        p.fondoClaro = c.fondoClaro; p.fondoOscuro = c.fondoOscuro; p.translucida = c.translucida
        p.capas = pintar(p.capas); p.pequena = p.pequena.map(pintar)
        return p
    }
}

let ronda2: [Propuesta] = {
    func pe(_ grados: CGFloat, plica: CGFloat = 0.46, barra: CGFloat = 0.5, hueco: CGFloat = 0.52) -> Pareja {
        Pareja(rx: 0.74, ry: 0.54, giro: 20, separacion: 2, subida: 0, alto: 3.4, plica: plica,
               barra: barra, hueco: hueco, inclinacion: grados, esquina: 0.08)
    }
    func capas(_ p: Pareja, _ largo: CGFloat, _ estela: [Trazado], cortes: [(CGFloat, CGFloat, CGFloat)] = [],
               desvanece: (P, P)? = nil) -> [Capa] {
        let g = conPanza(p, largo, cortes: cortes)
        guard !estela.isEmpty else { return g }
        return [Capa(nombre: "estela", formas: estela, claro: Color(0), oscuro: Color(0), desvanece: desvanece)] + g
    }
    // A 16 píxeles la estela no cabe: se funde con la plica y la «P» parece una «F». Todas usan la «P» sola.
    let pequena = enRejilla(conPanza(parejaPixel(rx: 1.4, ry: 1.05, giro: 12, inclinacion: 6), 3.4), x: 5.7, y: 10.95)

    var l: [Propuesta] = []
    func nueva(_ id: String, _ nombre: String, _ lema: String, _ c: [Capa], caja: CGFloat) {
        l.append(Propuesta(numero: 21 + l.count, id: id, nombre: nombre, lema: lema, fondoClaro: turquesa.fondoClaro,
                           fondoOscuro: turquesa.fondoOscuro, capas: encajar(c, caja), pequena: pequena).con(turquesa))
    }

    let a = pe(14)
    nueva("dos-cunas", "Dos cuñas", "Las dos barras siguen por detrás de la plica",
          capas(a, 1.75, [a.racha(a.alturaBarra(0), grueso: 0.5, desde: 0.2, hasta: 1.75, punta: 0.14),
                          a.racha(a.alturaBarra(1), grueso: 0.5, desde: 0.2, hasta: 1.2, punta: 0.14)]),
          caja: 660)

    let b = pe(10)
    nueva("insinuada", "Insinuada", "Muy contenida: dos puntas que asoman",
          [Capa(nombre: "glifo", formas: conPanza(b, 1.75)[0].formas
                + [b.racha(b.alturaBarra(0), grueso: 0.5, desde: -0.2, hasta: 0.66, punta: 0.1, arriba: true),
                   b.racha(b.alturaBarra(1), grueso: 0.5, desde: -0.2, hasta: 0.44, punta: 0.1, arriba: true)],
                claro: Color(0), oscuro: Color(0))],
          caja: 620)

    let c = pe(14, plica: 0.6, barra: 0.76, hueco: 0.4)
    nueva("cortes", "Cortes", "Una raya de carreras tallada en cada barra",
          capas(c, 1.95, [], cortes: [(c.alturaBarra(1), 0.14, 1.35), (c.alturaBarra(0), 0.14, 1.75)]), caja: 620)

    let d = pe(16)
    let y0 = d.alturaBarra(0), y1 = d.alturaBarra(1)
    nueva("desvanecida", "Desvanecida", "Las barras se pierden hacia atrás",
          capas(d, 1.75, [d.racha(y0, grueso: 0.5, desde: 0, hasta: 2.5, punta: 0.5, radio: 0),
                          d.racha(y1, grueso: 0.5, desde: 0, hasta: 2.5, punta: 0.5, radio: 0)],
                desvanece: (P(x: 1.1, y: 0), P(x: -1.35, y: 0))),
          caja: 720)

    let e = pe(22)
    nueva("a-la-carrera", "A la carrera", "La más expresiva: tres rachas y muy echada",
          capas(e, 1.75, [e.racha(e.alturaBarra(0), grueso: 0.4, desde: 0.2, hasta: 2.5, punta: 0.08),
                          e.racha(e.alturaBarra(1), grueso: 0.4, desde: 0.2, hasta: 1.9, punta: 0.08),
                          e.racha(-1.05, grueso: 0.4, desde: 0.2, hasta: 1.3, punta: 0.08)]),
          caja: 720)

    let g = pe(14)
    nueva("haz", "Haz", "Una sola estela ancha, del alto de la panza",
          capas(g, 1.75, [g.racha((g.alturaBarra(0) + g.alturaBarra(1)) / 2, grueso: 1.52, desde: 0, hasta: 2.6, punta: 0.1, radio: 0)],
                desvanece: (P(x: 1.2, y: 0), P(x: -1.5, y: 0))),
          caja: 720)
    return l
}()

// MARK: - Icono elegido: la 2.1, afinada

/// Como en la ronda 2, con la estela más clara en oscuro para que no se apague.
let coloresFinales = [
    paleta("Amarillo", como: 2, estela: (0xA56300, 0xCC9417)),
    paleta("Turquesa", como: 8, estela: (0xA6F7E4, 0x3FB5A2)),
    paleta("Naranja", como: 3, estela: (0xFFDD94, 0xE58335)),
]
/// EL COLOR DEL ICONO. Para cambiarlo, poner aquí otro nombre de la lista (o añadir una paleta) y regenerar.
let colorElegido = coloresFinales.first { $0.nombre == "Naranja" }!

func iconoFinal(_ color: Paleta) -> Propuesta {
    // Barra más hueco mide una unidad, que en el lienzo son dos píxeles de la rejilla de 16: así, a 16 y a 32
    // píxeles, cada barra de la «P» y el hueco entre ellas caen en filas enteras y no se empastan.
    let unidad = 2 * pixel
    let p = Pareja(rx: 0.72, ry: 0.53, giro: 20, separacion: 2, subida: 0, alto: 3.46, plica: 0.46,
                   barra: 0.49, hueco: 0.51, inclinacion: 14, esquina: 0.08)
    let estela = [p.racha(p.alturaBarra(0), grueso: 0.49, desde: 0.27, hasta: 1.72, punta: 0.18, radio: 0.06),
                  p.racha(p.alturaBarra(1), grueso: 0.49, desde: 0.27, hasta: 1.42, punta: 0.18, radio: 0.06)]
    var capas = [Capa(nombre: "estela", formas: estela, claro: Color(0), oscuro: Color(0))] + conPanza(p, 1.72)
    let todo = CGMutablePath()
    capas.forEach { $0.formas.forEach { todo.addPath($0.cg) } }
    let caja = todo.boundingBoxOfPath
    // Centrado óptico: a medias entre la caja (con la estela) y el centro de masas, que cae más a la izquierda.
    let centro: CGFloat = 512 + 6
    let arriba = 512 - 4 * pixel   // el canto superior, en el borde de la quinta fila
    capas = capas.map { c in
        var c = c
        c.formas = c.formas.map { $0.transformado { P(x: centro + ($0.x - caja.midX) * unidad, y: arriba + ($0.y - caja.minY) * unidad) } }
        return c
    }
    var q = Propuesta(numero: 30, id: "final", nombre: "Presto", lema: "", fondoClaro: color.fondoClaro,
                      fondoOscuro: color.fondoOscuro, capas: capas).con(color)
    q.brilloOscuro = true
    q.capas[0].mono = Color(0xD6D6D6)
    return q
}

/// 1 y 2, las rondas de propuestas; 3, el icono final.
let pedidas = CommandLine.arguments.dropFirst().compactMap { $0 == "final" ? 3 : Int($0) }
let rondas = pedidas.isEmpty ? [1, 2, 3] : Set(pedidas)

// MARK: - Escritura

let raiz = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let fm = FileManager.default
func escribir(_ texto: String, _ ruta: String) {
    let u = raiz.appendingPathComponent(ruta)
    try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! texto.write(to: u, atomically: true, encoding: .utf8)
}
for d in ["svg", "icon", "png"] {
    let u = raiz.appendingPathComponent(d)
    for n in (try? fm.contentsOfDirectory(atPath: u.path)) ?? [] where rondas.contains(["ronda-2": 2, "final": 3][n] ?? 1) {
        try? fm.removeItem(at: u.appendingPathComponent(n))
    }
}

enum Aspecto { case claro, oscuro, mono }

func svg(_ capas: [Capa], fondo: (Color, Color)?, _ a: Aspecto) -> String {
    var s = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"0 0 1024 1024\">\n"
    if let fondo {
        s += """
          <defs>
            <linearGradient id="degradado" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0" stop-color="\(fondo.0.svg)"/>
              <stop offset="1" stop-color="\(fondo.1.svg)"/>
            </linearGradient>
          </defs>
          <g id="fondo">
            <rect width="1024" height="1024" fill="url(#degradado)"/>
          </g>

        """
    }
    for c in capas {
        let color = switch a { case .claro: c.claro; case .oscuro: c.oscuro; case .mono: Color(0) }
        var relleno = color.svg
        if let (de, hasta) = c.desvanece {
            relleno = "url(#desvanecido)"
            s += """
              <defs>
                <linearGradient id="desvanecido" gradientUnits="userSpaceOnUse" x1="\(Int(de.x))" y1="\(Int(de.y))" x2="\(Int(hasta.x))" y2="\(Int(hasta.y))">
                  <stop offset="0" stop-color="\(color.svg)"/>
                  <stop offset="1" stop-color="\(color.svg)" stop-opacity="0"/>
                </linearGradient>
              </defs>

            """
        }
        s += "  <g id=\"\(c.nombre)\" fill=\"\(relleno)\" fill-rule=\"evenodd\">\n"
        for f in c.formas { s += "    <path d=\"\(f.svg)\"/>\n" }
        s += "  </g>\n"
    }
    return s + "</svg>\n"
}

/// Documento de Icon Composer. Cada capa lleva su color para claro, oscuro y tintado.
func documento(_ p: Propuesta, _ capas: [Capa], _ ruta: String) {
    func degradado(_ c: (Color, Color)) -> String { "{ \"linear-gradient\" : [ \"\(c.0.icono)\", \"\(c.1.icono)\" ] }" }
    var grupos: [String] = []
    for (i, c) in capas.enumerated().reversed() {   // en el .icon, el primero es el de delante
        let archivo = "\(i + 1)-\(c.nombre).svg"
        var lisa = c
        lisa.desvanece = nil   // el degradado lo pone el documento
        escribir(svg([lisa], fondo: nil, .claro), ruta + "/Assets/" + archivo)
        // En lo que se desvanece, el brillo del borde y la sombra delatarían el final de la forma.
        let vidrio = p.translucida && c.desvanece == nil
        /// Color liso o, en las capas que se desvanecen, degradado de opaco a transparente.
        func relleno(_ k: Color) -> String {
            guard let (de, hasta) = c.desvanece else { return "{ \"solid\" : \"\(k.icono)\" }" }
            // Icon Composer mide la orientación sobre la caja de la capa, no sobre el lienzo.
            let u = CGMutablePath(); c.formas.forEach { u.addPath($0.cg) }
            let caja = u.boundingBoxOfPath
            func x(_ p: P) -> String { String(format: "%.4f", (p.x - caja.minX) / caja.width) }
            let nada = k.icono.replacingOccurrences(of: ",1.00000", with: ",0.00000")
            return "{ \"linear-gradient\" : [ \"\(k.icono)\", \"\(nada)\" ], \"orientation\" : { "
                + "\"start\" : { \"x\" : \(x(de)), \"y\" : 0.5 }, \"stop\" : { \"x\" : \(x(hasta)), \"y\" : 0.5 } } }"
        }
        grupos.append("""
            {
              "layers" : [
                {
                  "fill-specializations" : [
                    { "value" : \(relleno(c.claro)) },
                    { "appearance" : "dark", "value" : \(relleno(c.oscuro)) },
                    { "appearance" : "tinted", "value" : \(relleno(c.mono)) }
                  ],
                  "image-name" : "\(archivo)",
                  "name" : "\(c.nombre)"
                }
              ],
              "name" : "\(c.nombre)",
              "shadow" : { "kind" : "neutral", "opacity" : \(c.desvanece == nil ? 0.4 : 0) },
              \(vidrio || !p.brilloOscuro ? "\"specular\" : \(vidrio)" : """
              "specular-specializations" : [
                  { "value" : false },
                  { "appearance" : "dark", "value" : true },
                  { "appearance" : "tinted", "value" : true }
                ]
              """),
              "translucency" : { "enabled" : \(vidrio), "value" : 0.25 }
            }
        """)
    }
    escribir("""
    {
      "fill-specializations" : [
        { "value" : \(degradado(p.fondoClaro)) },
        { "appearance" : "dark", "value" : \(degradado(p.fondoOscuro)) }
      ],
      "groups" : [
    \(grupos.joined(separator: ",\n"))
      ],
      "supported-platforms" : { "squares" : [ "macOS" ] }
    }

    """, ruta + "/icon.json")
}

// MARK: - Dibujo con ictool

func abortar(_ m: String) -> Never { print("✗ " + m); exit(1) }

func ictoolRuta() -> String {
    let t = Process(), s = Pipe()
    t.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select"); t.arguments = ["-p"]; t.standardOutput = s
    try! t.run(); t.waitUntilExit()
    let dev = String(decoding: s.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return (dev as NSString).deletingLastPathComponent + "/Applications/Icon Composer.app/Contents/Executables/ictool"
}
let ictool = ictoolRuta()
let margen: CGFloat = 824.0 / 1024.0   // el cuadrado redondeado ocupa 824 de los 1024 del lienzo de macOS

@discardableResult
func dibujar(_ icono: String, _ aspecto: String, _ px: Int, _ salida: String) -> CGImage {
    let u = raiz.appendingPathComponent(salida)
    try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    let t = Process()
    t.executableURL = URL(fileURLWithPath: ictool)
    t.arguments = [raiz.appendingPathComponent(icono).path, "--export-image", "--output-file", u.path,
                   "--platform", "macOS", "--rendition", aspecto, "--width", "\(px)", "--height", "\(px)",
                   "--scale", "1", "--design-generation", "26"]
    if aspecto.hasPrefix("Tinted") { t.arguments! += ["--tint-color", "0.58", "--tint-strength", "1"] }
    t.standardOutput = Pipe(); t.standardError = Pipe()
    try! t.run(); t.waitUntilExit()
    guard let f = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(f, 0, nil)
    else { abortar("ictool no ha podido dibujar \(icono) (\(aspecto), \(px))") }
    return i
}

/// Iconos de 16, 32 y 128 píxeles tal como los produce `actool` al compilar una app, margen incluido.
func compilar(_ icono: String) -> [Int: CGImage] {
    let tmp = fm.temporaryDirectory.appendingPathComponent("presto-icono-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: tmp) }
    try! fm.createDirectory(at: tmp.appendingPathComponent("out"), withIntermediateDirectories: true)
    try! fm.copyItem(at: raiz.appendingPathComponent(icono), to: tmp.appendingPathComponent("AppIcon.icon"))
    // Rutas absolutas: actool trabaja en un proceso aparte que no hereda la carpeta actual.
    func r(_ s: String) -> String { tmp.appendingPathComponent(s).path }
    for args in [["actool", r("AppIcon.icon"), "--compile", r("out"), "--app-icon", "AppIcon", "--platform", "macosx",
                  "--minimum-deployment-target", "26.0", "--output-partial-info-plist", r("p.plist")],
                 ["iconutil", "-c", "iconset", r("out/AppIcon.icns"), "-o", r("s.iconset")]] {
        let t = Process()
        t.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun"); t.arguments = args
        t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice
        try! t.run(); t.waitUntilExit()
    }
    var salida: [Int: CGImage] = [:]
    for (px, n) in [(16, "16x16"), (32, "16x16@2x"), (128, "128x128")] {
        let u = tmp.appendingPathComponent("s.iconset/icon_\(n).png")
        guard let d = try? Data(contentsOf: u), let f = CGImageSourceCreateWithData(d as CFData, nil),
              let i = CGImageSourceCreateImageAtIndex(f, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { abortar("actool no ha generado \(n) para \(icono)") }
        salida[px] = i
    }
    return salida
}

/// Reduce el dibujo de 1024 a un lienzo de `t` píxeles con el margen de macOS.
func reducir(_ i: CGImage, _ t: Int) -> CGImage {
    let c = CGContext(data: nil, width: t, height: t, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    let l = CGFloat(t)
    c.draw(i, in: CGRect(x: l * (1 - margen) / 2, y: l * (1 - margen) / 2, width: l * margen, height: l * margen))
    return c.makeImage()!
}

func guardarPNG(_ i: CGImage, _ ruta: String) {
    let u = raiz.appendingPathComponent(ruta)
    try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    let d = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, i, nil)
    precondition(CGImageDestinationFinalize(d))
}

/// Cuánto se separan las dos barras a 16 píxeles: 100 % = hueco del todo limpio, 0 % = empastadas.
/// Compara, en dos columnas entre las plicas, la luminosidad del hueco con la de las barras y la del fondo.
func separacion(_ i: CGImage) -> Int {
    var b = [UInt8](repeating: 0, count: 16 * 16 * 4)
    let c = CGContext(data: &b, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(i, in: CGRect(x: 0, y: 0, width: 16, height: 16))
    func l(_ x: Int, _ y: Int) -> Double {
        let k = (y * 16 + x) * 4
        return 0.2126 * Double(b[k]) + 0.7152 * Double(b[k + 1]) + 0.0722 * Double(b[k + 2])
    }
    func medir(_ xs: [Int]) -> Double {
        let fondo = xs.map { l($0, 2) }.reduce(0, +) / Double(xs.count)
        return xs.map { x -> Double in
            let d = (3...8).map { abs(l(x, $0) - fondo) }, tope = d.max()!
            var mejor = 0.0
            for h in 1..<5 { mejor = max(mejor, min(d[..<h].max()!, d[(h + 1)...].max()!) - d[h]) }
            return mejor / tope
        }.reduce(0, +) / Double(xs.count)
    }
    // Según lo inclinada que esté, las columnas limpias entre plicas son unas u otras: vale la mejor pareja.
    return Int((max(medir([7, 8]), medir([8, 9])) * 100).rounded())
}

let tamanos = [512, 128, 64, 32, 16]
struct Dibujos {
    var claro, oscuro, tintado, tintadoClaro, transparente: CGImage
    var tam: [Int: CGImage] = [:], tamOscuro: [Int: CGImage] = [:], peq: [Int: CGImage] = [:]
}
var dibujos: [Int: Dibujos] = [:]

/// Escribe los SVG y el .icon de una propuesta y dibuja todas sus apariencias y tamaños.
func preparar(_ p: Propuesta) {
    let base = "svg/\(p.carpeta)/"
    escribir(svg(p.capas, fondo: p.fondoClaro, .claro), base + "claro.svg")
    escribir(svg(p.capas, fondo: p.fondoOscuro, .oscuro), base + "oscuro.svg")
    escribir(svg(p.capas, fondo: nil, .mono), base + "monocromo.svg")
    let ic = "icon/\(p.carpeta).icon", pn = "png/\(p.carpeta)/"
    documento(p, p.capas, ic)
    var d = Dibujos(claro: dibujar(ic, "Default", 1024, pn + "claro-1024.png"),
                    oscuro: dibujar(ic, "Dark", 1024, pn + "oscuro-1024.png"),
                    tintado: dibujar(ic, "TintedDark", 1024, pn + "tintado-oscuro-1024.png"),
                    tintadoClaro: dibujar(ic, "TintedLight", 1024, pn + "tintado-claro-1024.png"),
                    transparente: dibujar(ic, "ClearDark", 1024, pn + "transparente-1024.png"))
    d.tam = compilar(ic)
    d.tam[512] = reducir(d.claro, 512); d.tam[64] = reducir(d.claro, 64)
    for t in tamanos {
        d.tamOscuro[t] = reducir(d.oscuro, t)
        guardarPNG(d.tam[t]!, pn + "claro-\(t).png"); guardarPNG(d.tamOscuro[t]!, pn + "oscuro-\(t).png")
    }
    var nota = "barras separadas a 16 px: \(separacion(d.tam[16]!)) %"
    if let q = p.pequena {
        escribir(svg(q, fondo: p.fondoClaro, .claro), base + "pequeno-claro.svg")
        escribir(svg(q, fondo: p.fondoOscuro, .oscuro), base + "pequeno-oscuro.svg")
        escribir(svg(q, fondo: nil, .mono), base + "pequeno-monocromo.svg")
        let iq = "icon/\(p.carpeta)-pequeno.icon"
        documento(p, q, iq)
        d.peq = compilar(iq)
        for t in [32, 16] { guardarPNG(d.peq[t]!, pn + "pequeno-claro-\(t).png") }
        nota += "; simplificada: \(separacion(d.peq[16]!)) %"
    }
    dibujos[p.numero] = d
    print("✓ \(p.etiqueta) \(p.nombre): \(nota)")
}

if rondas.contains(1) { propuestas.forEach(preparar) }

// MARK: - Hojas de contactos

final class Hoja {
    let c: CGContext, w: CGFloat, h: CGFloat
    init(_ w: Int, _ h: Int) {
        self.w = CGFloat(w); self.h = CGFloat(h)
        c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: self.h); c.scaleBy(x: 1, y: -1)
    }
    func caja(_ r: CGRect, _ color: CGColor, radio: CGFloat = 0) {
        c.setFillColor(color)
        c.addPath(CGPath(roundedRect: r, cornerWidth: radio, cornerHeight: radio, transform: nil)); c.fillPath()
    }
    func degradado(_ r: CGRect, _ colores: [Color]) {
        c.saveGState(); c.clip(to: r)
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colores.map(\.cg) as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: r.origin, end: P(x: r.maxX, y: r.maxY), options: [])
        c.restoreGState()
    }
    func imagen(_ i: CGImage, _ r: CGRect, nitida: Bool = false) {
        c.saveGState()
        c.interpolationQuality = nitida ? .none : .high
        c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1)
        c.draw(i, in: CGRect(origin: .zero, size: r.size))
        c.restoreGState()
    }
    @discardableResult
    func texto(_ s: String, _ x: CGFloat, _ base: CGFloat, _ t: CGFloat, _ peso: NSFont.Weight = .regular,
               _ color: CGColor, centrado: Bool = false) -> CGFloat {
        let a = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: t, weight: peso),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        let l = CTLineCreateWithAttributedString(a)
        let ancho = CTLineGetTypographicBounds(l, nil, nil, nil)
        c.saveGState()
        c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        c.textPosition = P(x: centrado ? x - ancho / 2 : x, y: base)
        CTLineDraw(l, c)
        c.restoreGState()
        return ancho
    }
    func guardar(_ nombre: String) {
        guardarPNG(c.makeImage()!, nombre)
        print("✓ \(nombre)")
    }
}

let tinta = Color(0x1D1D1F).cg, gris = Color(0x6E6E73).cg, blanco = Color(0xFFFFFF).cg

/// Dibuja una miniatura de `t` píxeles a escala `k`, sin suavizar.
func miniatura(_ h: Hoja, _ i: CGImage, _ t: Int, _ x: CGFloat, _ y: CGFloat, escala k: CGFloat = 1) {
    h.imagen(i, CGRect(x: x, y: y, width: CGFloat(t) * k, height: CGFloat(t) * k), nitida: true)
}

func hojaPropuestas() {
    let ancho = 2400, cw: CGFloat = 1130, ch: CGFloat = 900, cab: CGFloat = 230, sep: CGFloat = 40
    let filas = CGFloat((propuestas.count + 1) / 2)
    let h = Hoja(ancho, Int(cab + filas * (ch + sep) + 30))
    h.caja(CGRect(x: 0, y: 0, width: h.w, height: h.h), Color(0xE4E6EA).cg)
    h.texto("Presto: propuestas de icono", 60, 115, 84, .bold, tinta)
    h.texto("Dos semicorcheas unidas: la nota de siempre, con el doble de barras", 60, 180, 44, .regular, gris)
    for (n, p) in propuestas.enumerated() {
        let x = 50 + CGFloat(n % 2) * (cw + sep), y = cab + CGFloat(n / 2) * (ch + sep)
        h.caja(CGRect(x: x, y: y, width: cw, height: ch), blanco, radio: 44)
        h.caja(CGRect(x: x + 40, y: y + 38, width: 84, height: 84), tinta, radio: 42)
        h.texto("\(p.numero)", x + 82, y + 98, 52, .bold, blanco, centrado: true)
        let a = h.texto(p.nombre, x + 148, y + 82, 56, .bold, tinta)
        if p.alternativa {
            h.caja(CGRect(x: x + 172 + a, y: y + 36, width: 230, height: 56), Color(0xE4E6EA).cg, radio: 28)
            h.texto("Alternativa", x + 287 + a, y + 76, 36, .semibold, gris, centrado: true)
        }
        h.texto(p.lema, x + 148, y + 130, 36, .regular, gris)
        let d = dibujos[p.numero]!, s: CGFloat = 330
        for (i, (img, et)) in [(d.claro, "Clara"), (d.oscuro, "Oscura"), (d.tintado, "Tintada")].enumerated() {
            let ix = x + 40 + CGFloat(i) * (s + 30)
            h.imagen(img, CGRect(x: ix, y: y + 172, width: s, height: s))
            h.texto(et, ix + s / 2, y + 552, 36, .medium, gris, centrado: true)
        }
        // Fila de tamaños a escala real y, a la derecha, 32 y 16 ampliados.
        h.caja(CGRect(x: x + 40, y: y + 590, width: cw - 80, height: 270), Color(0xF3F4F6).cg, radio: 28)
        var ix = x + 70
        for t in [128, 64, 32, 16] {
            miniatura(h, d.tam[t]!, t, ix, y + 720 - CGFloat(t) / 2)
            h.texto("\(t)", ix + CGFloat(t) / 2, y + 836, 32, .medium, gris, centrado: true)
            ix += CGFloat(t) + 46
        }
        let amp: [(CGImage, Int, String)] = d.peq.isEmpty
            ? [(d.tam[32]!, 32, "32 ampliado"), (d.tam[16]!, 16, "16 ampliado")]
            : [(d.tam[16]!, 16, "16 ampliado"), (d.peq[16]!, 16, "16 simplificada")]
        for (i, (img, t, et)) in amp.enumerated() {
            let bx = x + 560 + CGFloat(i) * 260, k = 192 / CGFloat(t)
            miniatura(h, img, t, bx, y + 602, escala: k)
            h.texto(et, bx + 96, y + 836, 32, .medium, gris, centrado: true)
        }
    }
    h.guardar("propuestas.png")
}

func hojaTamanos(_ propuestas: [Propuesta], _ archivo: String) {
    let fila: CGFloat = 560
    let h = Hoja(2400, Int(170 + fila * CGFloat(propuestas.count)))
    h.caja(CGRect(x: 0, y: 0, width: h.w, height: h.h), Color(0xF3F4F6).cg)
    h.texto("Prueba de tamaños: 512, 128, 64, 32 y 16 píxeles, a escala real", 60, 105, 60, .bold, tinta)
    for (n, p) in propuestas.enumerated() {
        let y = 150 + CGFloat(n) * fila, d = dibujos[p.numero]!
        h.caja(CGRect(x: 1200, y: y, width: 1200, height: fila), Color(0x26282C).cg)
        h.texto("\(p.etiqueta). \(p.nombre)", 60, y + 60, 44, .bold, tinta)
        for (oscuro, x0) in [(false, CGFloat(60)), (true, 1240)] {
            var x = x0
            for t in tamanos {
                miniatura(h, (oscuro ? d.tamOscuro : d.tam)[t]!, t, x, y + 300 - CGFloat(t) / 2)
                x += CGFloat(t) + 40
            }
            if !oscuro { for t in [32, 16] where d.peq[t] != nil {
                miniatura(h, d.peq[t]!, t, x, y + 300 - CGFloat(t) / 2); x += CGFloat(t) + 30
            } }
        }
    }
    h.guardar(archivo)
}

/// Cada elegida es una propuesta y sus dibujos.
func hojaContexto(_ elegidas: [(Propuesta, Dibujos)], _ archivo: String) {
    let alto: CGFloat = 1040
    let h = Hoja(2400, Int(alto * 2))
    let grises: [[UInt32]] = [[0xB9BEC6, 0x9AA1AB, 0xD3D7DC, 0x868D97], [0x5C626B, 0x747B85, 0x474C54, 0x666C76]]
    for (f, oscuro) in [false, true].enumerated() {
        let y = CGFloat(f) * alto
        h.degradado(CGRect(x: 0, y: y, width: 2400, height: alto),
                    oscuro ? [Color(0x1A2130), Color(0x0B0D13)] : [Color(0xDCE8F2), Color(0xB5C7D9)])
        let t = oscuro ? blanco : tinta
        // Barra de menús con el glifo de un solo color.
        h.caja(CGRect(x: 0, y: y, width: 2400, height: 96), CGColor(gray: oscuro ? 0 : 1, alpha: oscuro ? 0.35 : 0.45))
        h.texto(oscuro ? "Fondo oscuro" : "Fondo claro", 60, y + 66, 48, .bold, t)
        let xMenu = 2370 - CGFloat(elegidas.count) * 130
        h.texto("En la barra de menús:", xMenu - 480, y + 64, 40, .medium, t)
        for (i, (p, _)) in elegidas.enumerated() {
            h.c.saveGState()
            h.c.translateBy(x: xMenu + CGFloat(i) * 130, y: y + 8); h.c.scaleBy(x: 80 / 1024, y: 80 / 1024)
            h.c.translateBy(x: 512, y: 512); h.c.scaleBy(x: 1.45, y: 1.45); h.c.translateBy(x: -512, y: -512)
            h.c.setFillColor(t)
            // En la ronda 2 cabe el dibujo entero, salvo que la estela se desvanezca.
            let entero = p.numero > 20 && !p.capas.contains { $0.desvanece != nil }
            for q in entero ? p.capas : p.pequena ?? p.capas { for s in q.formas { h.c.addPath(s.cg); h.c.fillPath(using: .evenOdd) } }
            h.c.restoreGState()
        }
        // Las elegidas en grande.
        let s: CGFloat = 400
        for (i, (p, d)) in elegidas.enumerated() {
            let cx = 1200 + (CGFloat(i) - CGFloat(elegidas.count - 1) / 2) * (elegidas.count > 3 ? 560 : 640)
            h.imagen(oscuro ? d.oscuro : d.claro, CGRect(x: cx - s / 2, y: y + 160, width: s, height: s))
            h.texto("\(p.etiqueta). \(p.nombre)", cx, y + 630, 50, .semibold, t, centrado: true)
        }
        // El Dock: las elegidas entre vecinos grises.
        let ic: CGFloat = 176, paso: CGFloat = 206
        let total = elegidas.count * 2 + 1 + 2
        let dw = CGFloat(total) * paso + 30, dx = 1200 - dw / 2, dy = y + 730
        h.caja(CGRect(x: dx, y: dy, width: dw, height: 236), CGColor(gray: oscuro ? 0.75 : 1, alpha: oscuro ? 0.18 : 0.5), radio: 64)
        var g = 0
        for k in 0..<total {
            let r = CGRect(x: dx + 30 + CGFloat(k) * paso, y: dy + 30, width: ic, height: ic)
            if k >= 2, k % 2 == 0, (k - 2) / 2 < elegidas.count {
                let d = elegidas[(k - 2) / 2].1
                h.imagen(oscuro ? d.oscuro : d.claro, r)
            } else {
                h.caja(r, Color(grises[f][g % 4]).cg, radio: ic * 0.26); g += 1
            }
        }
    }
    h.guardar(archivo)
}

/// Una misma forma en varias familias de color: forma y color se pueden elegir por separado.
func hojaPaletas(_ nombre: String, _ variantes: [(color: String, nota: String, p: Propuesta)], _ carpeta: String, _ archivo: String) {
    let h = Hoja(2400, 1880)
    h.caja(CGRect(x: 0, y: 0, width: h.w, height: h.h), Color(0xE4E6EA).cg)
    h.texto("\(nombre), en otros colores", 60, 115, 84, .bold, tinta)
    h.texto("La forma y el color se pueden elegir por separado", 60, 180, 44, .regular, gris)
    for (i, v) in variantes.enumerated() {
        let x = 50 + CGFloat(i % 3) * 775, y = 230 + CGFloat(i / 3) * 810
        let ruta = "\(carpeta)/\(v.color.lowercased())"
        documento(v.p, v.p.capas, ruta + ".icon")
        let a = dibujar(ruta + ".icon", "Default", 1024, ruta + "-claro.png"), b = dibujar(ruta + ".icon", "Dark", 1024, ruta + "-oscuro.png")
        h.caja(CGRect(x: x, y: y, width: 750, height: 780), blanco, radio: 44)
        h.imagen(a, CGRect(x: x + 40, y: y + 40, width: 440, height: 440))
        h.imagen(b, CGRect(x: x + 500, y: y + 270, width: 210, height: 210))
        h.imagen(reducir(a, 128), CGRect(x: x + 50, y: y + 515, width: 128, height: 128))
        h.imagen(reducir(a, 64), CGRect(x: x + 210, y: y + 547, width: 64, height: 64))
        h.imagen(reducir(a, 32), CGRect(x: x + 306, y: y + 563, width: 32, height: 32))
        let ancho = h.texto(v.color, x + 40, y + 730, 52, .bold, tinta)
        h.texto(v.nota, x + 64 + ancho, y + 730, 36, .regular, gris)
    }
    h.guardar(archivo)
}

if rondas.contains(1) {
    hojaPropuestas()
    hojaTamanos(propuestas, "tamanos.png")
    let nombres = [2: "Amarillo", 3: "Naranja", 4: "Celeste", 5: "Violeta", 7: "Lima", 8: "Turquesa"]
    hojaPaletas("Cursiva", nombres.keys.sorted().map { k in
        let q = propuestas[k - 1], g = q.capas.first { $0.nombre == "glifo" }
        var p = propuestas[1]
        p.fondoClaro = q.fondoClaro; p.fondoOscuro = q.fondoOscuro; p.translucida = q.translucida
        p.capas = p.capas.map { var c = $0; c.claro = g?.claro ?? Color(0xFFFFFF); c.oscuro = g?.oscuro ?? Color(0xFFC145); return c }
        return (nombres[k]!, k == 2 ? "el de la propuesta" : "como la \(k)", p)
    }, "png/paletas", "paletas.png")
    hojaContexto([2, 3, 4].map { (propuestas[$0 - 1], dibujos[$0]!) }, "en-contexto.png")
}

// MARK: - Hojas de la ronda 2

/// La versión naranja de una variante, clara y oscura.
func prepararNaranja(_ p: Propuesta) -> (Propuesta, Dibujos) {
    let q = p.con(naranja), ic = "icon/\(p.carpeta)-naranja.icon", pn = "png/\(p.carpeta)/naranja-"
    escribir(svg(q.capas, fondo: q.fondoClaro, .claro), "svg/\(p.carpeta)/naranja-claro.svg")
    escribir(svg(q.capas, fondo: q.fondoOscuro, .oscuro), "svg/\(p.carpeta)/naranja-oscuro.svg")
    documento(q, q.capas, ic)
    var d = dibujos[p.numero]!
    d.claro = dibujar(ic, "Default", 1024, pn + "claro-1024.png")
    d.oscuro = dibujar(ic, "Dark", 1024, pn + "oscuro-1024.png")
    return (q, d)
}

func hojaRonda2(_ naranjas: [Int: (Propuesta, Dibujos)]) {
    let cw: CGFloat = 1130, ch: CGFloat = 1470, cab: CGFloat = 230, sep: CGFloat = 40
    let h = Hoja(2400, Int(cab + 3 * (ch + sep) + 30))
    h.caja(CGRect(x: 0, y: 0, width: h.w, height: h.h), Color(0xE4E6EA).cg)
    h.texto("Ronda 2: la «P» con estela", 60, 115, 84, .bold, tinta)
    h.texto("La nota que es una «P» (8) con el rastro de velocidad (3)", 60, 180, 44, .regular, gris)
    for (n, p) in ronda2.enumerated() {
        let x = 50 + CGFloat(n % 2) * (cw + sep), y = cab + CGFloat(n / 2) * (ch + sep)
        let d = dibujos[p.numero]!, o = naranjas[p.numero]!.1
        h.caja(CGRect(x: x, y: y, width: cw, height: ch), blanco, radio: 44)
        h.caja(CGRect(x: x + 40, y: y + 38, width: 120, height: 84), tinta, radio: 42)
        h.texto(p.etiqueta, x + 100, y + 97, 50, .bold, blanco, centrado: true)
        h.texto(p.nombre, x + 184, y + 82, 56, .bold, tinta)
        h.texto(p.lema, x + 184, y + 130, 36, .regular, gris)
        for (i, img) in [d.claro, o.claro].enumerated() {
            h.imagen(img, CGRect(x: x + 40 + CGFloat(i) * 545, y: y + 172, width: 505, height: 505))
        }
        for (i, (img, et)) in [(d.oscuro, "Oscura"), (o.oscuro, "Oscura"), (d.tintado, "Tintada")].enumerated() {
            let ix = x + 40 + CGFloat(i) * 360
            h.imagen(img, CGRect(x: ix, y: y + 717, width: 330, height: 330))
            h.texto(et, ix + 165, y + 1097, 36, .medium, gris, centrado: true)
        }
        h.caja(CGRect(x: x + 40, y: y + 1140, width: cw - 80, height: 290), Color(0xF3F4F6).cg, radio: 28)
        var ix = x + 64
        for t in [128, 64, 32, 16] {
            miniatura(h, d.tam[t]!, t, ix, y + 1262 - CGFloat(t) / 2)
            h.texto("\(t)", ix + CGFloat(t) / 2, y + 1396, 32, .medium, gris, centrado: true)
            ix += CGFloat(t) + 36
        }
        for (i, (img, t, a, b)) in [(d.tam[32]!, 32, "32", "ampliado"), (d.tam[16]!, 16, "16", "ampliado"),
                                    (d.peq[16]!, 16, "16", "simplificada")].enumerated() {
            let bx = x + 490 + CGFloat(i) * 200
            miniatura(h, img, t, bx, y + 1160, escala: 192 / CGFloat(t))
            h.texto(a, bx + 96, y + 1374, 32, .semibold, gris, centrado: true)
            h.texto(b, bx + 96, y + 1410, 32, .medium, gris, centrado: true)
        }
    }
    h.guardar("ronda-2-propuestas.png")
}

if rondas.contains(2) {
    ronda2.forEach(preparar)
    let naranjas = Dictionary(uniqueKeysWithValues: ronda2.map { ($0.numero, prepararNaranja($0)) })
    hojaRonda2(naranjas)
    hojaTamanos(ronda2, "ronda-2-tamanos.png")
    let favorita = ronda2[0]
    hojaPaletas("\(favorita.etiqueta) \(favorita.nombre)", paletas.map { ($0.nombre, "", favorita.con($0)) },
                "png/ronda-2/paletas", "ronda-2-paletas.png")
    // La Cursiva de la primera ronda, como referencia.
    if dibujos[2] == nil { preparar(propuestas[1]) }
    hojaContexto([(ronda2[0], dibujos[21]!), (ronda2[2], dibujos[23]!), naranjas[24]!, (propuestas[1], dibujos[2]!)],
                 "ronda-2-en-contexto.png")
}

// MARK: - Icono final

let iconoApp = "../../App/AppIcon.icon"

/// Glifo de un solo color para la barra de menús y para usarlo dentro de la app: lienzo de 18 × 18 puntos.
func plantilla(_ capas: [Capa], _ nombre: String) {
    let todo = CGMutablePath()
    capas.forEach { $0.formas.forEach { todo.addPath($0.cg) } }
    let b = todo.boundingBoxOfPath, lado: CGFloat = 180, e = 160 / max(b.width, b.height)
    let formas = capas.flatMap(\.formas).map { f in
        f.transformado { P(x: lado / 2 + ($0.x - b.midX) * e, y: lado / 2 + ($0.y - b.midY) * e) }
    }
    // Coordenadas a décimas de punto para no perder precisión al redondear.
    var s = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"18\" height=\"18\" viewBox=\"0 0 180 180\">\n  <g id=\"glifo\" fill=\"#000000\" fill-rule=\"evenodd\">\n"
    for f in formas { s += "    <path d=\"\(f.svg)\"/>\n" }
    s += "  </g>\n</svg>\n"
    let u = raiz.appendingPathComponent(nombre)
    // El PDF lleva la fecha dentro: solo se reescribe si el dibujo cambia.
    if fm.fileExists(atPath: u.path + ".pdf"), (try? String(contentsOfFile: u.path + ".svg", encoding: .utf8)) == s { return }
    escribir(s, nombre + ".svg")
    var caja = CGRect(x: 0, y: 0, width: 18, height: 18)
    let c = CGContext(URL(fileURLWithPath: u.path + ".pdf") as CFURL, mediaBox: &caja, nil)!
    c.beginPDFPage(nil)
    c.translateBy(x: 0, y: 18); c.scaleBy(x: 0.1, y: -0.1)
    c.setFillColor(gray: 0, alpha: 1)
    for f in formas { c.addPath(f.cg); c.fillPath(using: .evenOdd) }
    c.endPDFPage(); c.closePDF()
}

/// Un Dock simulado con el icono entre vecinos grises.
func dock(_ h: Hoja, _ r: CGRect, _ icono: CGImage, oscuro: Bool) {
    let grises: [UInt32] = oscuro ? [0x5C626B, 0x747B85, 0x474C54, 0x666C76] : [0xB9BEC6, 0x9AA1AB, 0xD3D7DC, 0x868D97]
    h.c.saveGState()
    h.c.addPath(CGPath(roundedRect: r, cornerWidth: 44, cornerHeight: 44, transform: nil)); h.c.clip()
    h.degradado(r, oscuro ? [Color(0x1A2130), Color(0x0B0D13)] : [Color(0xDCE8F2), Color(0xB5C7D9)])
    let ic: CGFloat = 176, paso: CGFloat = 206, dw = 5 * paso + 30, dx = r.midX - dw / 2, dy = r.midY - 118
    h.caja(CGRect(x: dx, y: dy, width: dw, height: 236), CGColor(gray: oscuro ? 0.75 : 1, alpha: oscuro ? 0.18 : 0.5), radio: 64)
    for k in 0..<5 {
        let q = CGRect(x: dx + 30 + CGFloat(k) * paso, y: dy + 30, width: ic, height: ic)
        if k == 2 { h.imagen(icono, q) } else { h.caja(q, Color(grises[k % 4]).cg, radio: ic * 0.26) }
    }
    h.c.restoreGState()
}

func hojaFinal(_ p: Propuesta) {
    let ruta = "png/final/"
    func ver(_ a: String, _ n: String) -> CGImage { dibujar(iconoApp, a, 1024, ruta + n + ".png") }
    let claro = ver("Default", "clara"), oscuro = ver("Dark", "oscura"), tintado = ver("TintedDark", "tintada-oscura")
    let tintadoClaro = ver("TintedLight", "tintada-clara")
    let transpClaro = ver("ClearLight", "transparente-clara"), transpOscuro = ver("ClearDark", "transparente-oscura")
    var tam = compilar(iconoApp)
    for t in [512, 256, 64] { tam[t] = reducir(claro, t) }
    tam[1024] = reducir(claro, 1024)
    for (t, i) in tam { guardarPNG(i, ruta + "tamano-\(t).png") }

    // La 2.1 de la ronda 2 con el mismo color, para que se compare solo la forma.
    let antes = ronda2[0].con(colorElegido), rutaAntes = ruta + "antes.icon"
    documento(antes, antes.capas, rutaAntes)
    let antesGrande = dibujar(rutaAntes, "Default", 1024, ruta + "antes.png"), antesTam = compilar(rutaAntes)
    print("  barras separadas a 16 px: antes \(separacion(antesTam[16]!)) %, ahora \(separacion(tam[16]!)) %")

    let h = Hoja(2400, 6140)
    h.caja(CGRect(x: 0, y: 0, width: h.w, height: h.h), Color(0xE4E6EA).cg)
    h.texto("El icono de Presto", 60, 125, 96, .bold, tinta)
    h.texto("2.1 «Dos cuñas», afinado", 60, 195, 48, .regular, gris)
    var y: CGFloat = 250
    func bloque(_ titulo: String, _ alto: CGFloat, _ nota: String = "") -> CGFloat {
        h.caja(CGRect(x: 50, y: y, width: 2300, height: alto), blanco, radio: 44)
        let a = h.texto(titulo, 100, y + 85, 56, .bold, tinta)
        h.texto(nota, 130 + a, y + 85, 40, .regular, gris)
        defer { y += alto + 40 }
        return y + 130
    }

    var t = bloque("Apariencias", 1080)
    for (i, (img, et)) in [(claro, "Clara"), (oscuro, "Oscura")].enumerated() {
        let x = 100 + CGFloat(i) * 740
        h.imagen(img, CGRect(x: x, y: t, width: 700, height: 700))
        h.texto(et, x + 350, t + 765, 44, .medium, gris, centrado: true)
    }
    for (i, (a, b, et)) in [(tintado, tintadoClaro, "Tintada"), (transpOscuro, transpClaro, "Transparente")].enumerated() {
        let yy = t + CGFloat(i) * 480
        h.imagen(a, CGRect(x: 1590, y: yy, width: 340, height: 340))
        h.imagen(b, CGRect(x: 1960, y: yy, width: 340, height: 340))
        h.texto(et, 1945, yy + 400, 44, .medium, gris, centrado: true)
    }

    t = bloque("Tamaños", 1330, "de 1024 a 16 píxeles, a escala real")
    var x: CGFloat = 85
    for k in [1024, 512, 256, 128, 64, 32, 16] {
        let l = CGFloat(k)
        miniatura(h, tam[k]!, k, x, t + 1024 - l)
        h.texto("\(k)", x + l / 2, t + 1090, 40, .medium, gris, centrado: true)
        x += l + 34
    }
    for (i, k) in [32, 16].enumerated() {
        let bx = 1230 + CGFloat(i) * 520
        miniatura(h, tam[k]!, k, bx, t, escala: 448 / CGFloat(k))
        h.texto("\(k) ampliado", bx + 224, t + 490, 40, .medium, gris, centrado: true)
    }

    t = bloque("Antes y después", 960)
    for (i, (img, peq, et)) in [(antesGrande, antesTam, "Antes"), (claro, tam, "Después")].enumerated() {
        let x = 100 + CGFloat(i) * 760
        h.imagen(img, CGRect(x: x, y: t, width: 500, height: 500))
        for (j, k) in [32, 16].enumerated() { miniatura(h, peq[k]!, k, x + 510, t + 10 + CGFloat(j) * 250, escala: 224 / CGFloat(k)) }
        h.texto(et, x + 250, t + 570, 48, .semibold, tinta, centrado: true)
        h.texto("32 y 16", x + 622, t + 570, 40, .medium, gris, centrado: true)
    }
    // Las dos siluetas superpuestas.
    h.c.saveGState()
    h.c.translateBy(x: 1660, y: t - 60); h.c.scaleBy(x: 0.62, y: 0.62)
    h.c.setFillColor(Color(0xC9CDD3).cg)
    for q in p.capas { for f in q.formas { h.c.addPath(f.cg); h.c.fillPath(using: .evenOdd) } }
    h.c.setStrokeColor(Color(0xD6336C).cg); h.c.setLineWidth(5)
    for q in antes.capas { for f in q.formas { h.c.addPath(f.cg); h.c.strokePath() } }
    h.c.restoreGState()
    h.texto("Gris: después. Línea: antes", 1975, t + 570, 40, .medium, gris, centrado: true)
    for (i, l) in ["Las dos cuñas casi igual de largas y más separadas de la plica: se cuentan como dos.",
                   "Barras y hueco encajados en la rejilla de píxeles, y estela más clara en oscuro."].enumerated() {
        h.texto(l, 100, t + 690 + CGFloat(i) * 60, 42, .regular, tinta)
    }

    t = bloque("Colores", 760, "el elegido es el \(colorElegido.nombre.lowercased()); los otros, solo para comparar")
    for (i, c) in coloresFinales.enumerated() {
        let q = iconoFinal(c), r = ruta + c.nombre.lowercased(), x = 100 + CGFloat(i) * 750
        documento(q, q.capas, r + ".icon")
        h.imagen(dibujar(r + ".icon", "Default", 1024, r + "-claro.png"), CGRect(x: x, y: t, width: 470, height: 470))
        h.imagen(dibujar(r + ".icon", "Dark", 1024, r + "-oscuro.png"), CGRect(x: x + 490, y: t + 260, width: 210, height: 210))
        h.imagen(reducir(dibujar(r + ".icon", "Default", 1024, r + "-claro.png"), 128), CGRect(x: x + 531, y: t + 70, width: 128, height: 128))
        h.texto(c.nombre, x, t + 560, 52, .bold, tinta)
    }

    t = bloque("En el Dock", 660, "simulado")
    dock(h, CGRect(x: 100, y: t, width: 1085, height: 470), claro, oscuro: false)
    dock(h, CGRect(x: 1215, y: t, width: 1085, height: 470), oscuro, oscuro: true)

    t = bloque("Sacado de la app compilada", 860, "Presto.app, sin abrirla")
    let app = raiz.appendingPathComponent("../../build/Build/Products/Release/Presto.app").standardizedFileURL
    if fm.fileExists(atPath: app.path) {
        // El icono que da el sistema para el paquete, y el .icns que lleva dentro.
        var caja = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        let icono = NSWorkspace.shared.icon(forFile: app.path)
        icono.size = caja.size
        let sistema = icono.cgImage(forProposedRect: &caja, context: nil, hints: nil)!
        guardarPNG(sistema, ruta + "app-sistema.png")
        h.imagen(sistema, CGRect(x: 100, y: t - 10, width: 620, height: 620))
        h.texto("Icono que le da el sistema", 410, t + 670, 40, .medium, gris, centrado: true)
        if let f = CGImageSourceCreateWithURL(app.appendingPathComponent("Contents/Resources/AppIcon.icns") as CFURL, nil) {
            let todas = (0..<CGImageSourceGetCount(f)).compactMap { CGImageSourceCreateImageAtIndex(f, $0, nil) }.sorted { $0.width > $1.width }
            var x: CGFloat = 860
            for i in todas {
                let l = CGFloat(i.width)
                h.imagen(i, CGRect(x: x, y: t + 300 - l / 2, width: l, height: l), nitida: true)
                h.texto("\(i.width)", x + l / 2, t + 490, 40, .medium, gris, centrado: true)
                x += l + 70
            }
            h.texto("Imágenes de AppIcon.icns", 1150, t + 670, 40, .medium, gris, centrado: true)
        }
    } else {
        h.texto("Sin compilar: ejecuta Scripts/build.sh Release y vuelve a generar la hoja.", 100, t + 100, 44, .regular, tinta)
    }
    assert(y <= h.h, "La hoja se queda corta: hacen falta \(Int(y)) píxeles de alto")
    h.guardar("final.png")
}

if rondas.contains(3) {
    let p = iconoFinal(colorElegido)
    try? fm.removeItem(at: raiz.appendingPathComponent(iconoApp).standardizedFileURL)
    documento(p, p.capas, iconoApp)
    escribir(svg(p.capas, fondo: p.fondoClaro, .claro), "svg/final/claro.svg")
    escribir(svg(p.capas, fondo: p.fondoOscuro, .oscuro), "svg/final/oscuro.svg")
    escribir(svg(p.capas, fondo: nil, .mono), "svg/final/monocromo.svg")
    plantilla(p.capas, "plantilla")
    plantilla(p.capas.filter { $0.nombre == "glifo" }, "plantilla-sin-estela")
    print("✓ App/AppIcon.icon y plantillas")
    hojaFinal(p)
}
