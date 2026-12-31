// Ventanas vistas desde fuera, con la lista del sistema. Dueño, tamaño y orden no piden permisos.
import AppKit

struct Ventana {
    let id: CGWindowID
    let pid: pid_t
    let marco: CGRect
}

enum Ventanas {
    /// Ventanas normales en pantalla, de la de más arriba a la de más abajo.
    static func enPantalla() -> [Ventana] { lista([.optionOnScreenOnly, .excludeDesktopElements]) }

    private static func lista(_ cuales: CGWindowListOption) -> [Ventana] {
        let lista = CGWindowListCopyWindowInfo(cuales, kCGNullWindowID)
            as? [[String: Any]] ?? []
        return lista.compactMap { v in
            guard v[kCGWindowLayer as String] as? Int == 0, (v[kCGWindowAlpha as String] as? Double ?? 0) > 0,
                  let pid = v[kCGWindowOwnerPID as String] as? pid_t, let id = v[kCGWindowNumber as String] as? CGWindowID,
                  let d = v[kCGWindowBounds as String] as? NSDictionary, let m = CGRect(dictionaryRepresentation: d)
            else { return nil }
            return Ventana(id: id, pid: pid, marco: m)
        }
    }

    /// La ventana más grande de la app que llega al tamaño mínimo.
    static func principal(de pid: pid_t, minimo: CGSize) -> Ventana? {
        enPantalla()
            .filter { $0.pid == pid && $0.marco.width >= minimo.width && $0.marco.height >= minimo.height }
            .max { $0.marco.width * $0.marco.height < $1.marco.width * $1.marco.height }
    }

    /// ¿Tiene una ventana normal que no se ve? Pasa cuando macOS la devuelve a otro escritorio.
    static func enOtroEscritorio(_ pid: pid_t, minimo: CGSize) -> Bool {
        lista(.optionAll).contains { $0.pid == pid && $0.marco.width >= minimo.width && $0.marco.height >= minimo.height }
    }

    /// Qué parte de la ventana se ve, mirando 20 × 20 puntos: una app tapada suele dejar de pintar,
    /// y eso cambia lo que gasta.
    static func parteVisible(_ v: Ventana) -> Double {
        let encima = enPantalla().prefix { $0.id != v.id }.map(\.marco)
        var pantallas = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &pantallas, &n)
        let zonas = pantallas.prefix(Int(n)).map(CGDisplayBounds)
        var visibles = 0
        for i in 0..<20 {
            for j in 0..<20 {
                let p = CGPoint(x: v.marco.minX + (Double(i) + 0.5) / 20 * v.marco.width,
                                y: v.marco.minY + (Double(j) + 0.5) / 20 * v.marco.height)
                if zonas.contains(where: { $0.contains(p) }), !encima.contains(where: { $0.contains(p) }) { visibles += 1 }
            }
        }
        return Double(visibles) / 400
    }

    /// PID de la app que está delante, según el sistema.
    static func delante() -> pid_t? {
        let asn = orden("/usr/bin/lsappinfo", ["front"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asn.isEmpty else { return nil }
        let info = orden("/usr/bin/lsappinfo", ["info", "-only", "pid", asn])
        return numeroDeProceso(info)
    }

    /// El número de proceso en la respuesta de `lsappinfo`. Es `"pid"=123` o, en macOS 27, una ficha de varias líneas
    /// con `pid = 123` y más campos detrás.
    static func numeroDeProceso(_ info: String) -> pid_t? {
        info.firstMatch(of: #/\bpid"?\s*=\s*(\d+)/#).flatMap { pid_t($0.1) }
    }
}
