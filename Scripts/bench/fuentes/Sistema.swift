// Lectura del sistema desde fuera: reloj, procesos, consumo y carga del Mac.
// Todo sale de llamadas que cualquier usuario puede hacer sobre sus propios procesos, sin permisos.
import AppKit
import Darwin

// MARK: Reloj

enum Reloj {
    private static let base: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// Pasa de unidades del reloj de la máquina a segundos. En Apple Silicon una unidad no es un
    /// nanosegundo (son 41,67), y los tiempos de procesador del sistema vienen en esas unidades.
    static func segundos(_ unidades: UInt64) -> Double {
        Double(unidades) * Double(base.numer) / Double(base.denom) / 1e9
    }

    /// Mismo reloj que las marcas de tiempo de los fotogramas de ScreenCaptureKit.
    static var ahora: Double { segundos(mach_absolute_time()) }

    static func espera(_ s: Double) {
        if s > 0 { usleep(UInt32(s * 1_000_000)) }
    }
}

// MARK: Procesos

struct Consumo {
    var huella: UInt64 = 0
    var cpu: Double = 0
    var despertaresInactivo: UInt64 = 0
    var despertaresTotal: UInt64 = 0
}

enum Procesos {
    static func todos() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 200)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return n > 0 ? pids.prefix(Int(n)).filter { $0 > 0 } : []
    }

    static func ruta(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    static func ficha(_ pid: pid_t) -> (padre: pid_t, nacimiento: Double)? {
        var info = proc_bsdinfo()
        let tam = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, tam) == tam else { return nil }
        return (pid_t(info.pbi_ppid), Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
    }

    static func hilos(_ pid: pid_t) -> Int? {
        var info = proc_taskinfo()
        let tam = Int32(MemoryLayout<proc_taskinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, tam) == tam ? Int(info.pti_threadnum) : nil
    }

    /// `ri_phys_footprint` es la misma cifra que la columna MEM de `top` y «Memoria» del Monitor
    /// de Actividad. Devuelve nil si el proceso es de otro usuario o ya no existe.
    static func consumo(_ pid: pid_t) -> Consumo? {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard r == 0 else { return nil }
        return Consumo(
            huella: info.ri_phys_footprint,
            cpu: Reloj.segundos(info.ri_user_time + info.ri_system_time),
            despertaresInactivo: info.ri_pkg_idle_wkups,
            despertaresTotal: info.ri_interrupt_wkups)
    }

    private typealias FuncionResponsable = @convention(c) (pid_t) -> pid_t
    private static let funcionResponsable: FuncionResponsable? = {
        guard let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(s, to: FuncionResponsable.self)
    }()

    /// La app por cuenta de la que trabaja un proceso auxiliar (los XPC y los de WebKit cuelgan de
    /// launchd, así que por parentesco no se ven). Es lo que usa el Monitor de Actividad para agrupar.
    static func responsable(_ pid: pid_t) -> pid_t? { funcionResponsable.map { $0(pid) } }

    static func conRuta(_ ejecutable: String) -> [pid_t] { todos().filter { ruta($0) == ejecutable } }
}

// MARK: Familia de una app

enum Vinculo: String, Codable {
    case principal, descendiente, responsable
    /// Servicio del sistema que se carga a esta app porque su perfil lo nombra.
    case porNombre
    /// Servicio vigilado que no se suma: está en la lista de la otra app o en `--vigilar`.
    case vigilado
    var propio: Bool { self == .principal || self == .descendiente || self == .responsable }
    var suma: Bool { self != .vigilado }
}

/// Sigue a la app y a sus auxiliares durante una pasada. Recuerda lo último visto de cada proceso
/// para no perder el gasto de los que mueren a mitad.
final class Familia {
    struct Miembro {
        let pid: pid_t
        let nombre: String
        let vinculo: Vinculo
        let yaEstaba: Bool
        let inicial: Consumo
        var ultimo: Consumo
        var vivo = true
    }

    let principal: pid_t
    private let previos: Set<pid_t>
    private let porNombre: NSRegularExpression?
    private let vigilados: NSRegularExpression?
    private var vistos = Set<pid_t>()
    private(set) var miembros: [pid_t: Miembro] = [:]
    private(set) var nuevosAjenos: [String] = []
    private(set) var ilegibles: [String] = []

    /// - Parameter antes: consumo, justo antes de abrir la app, de los servicios que ya vivían.
    init(principal: pid_t, perfil: Perfil, antes: [pid_t: Consumo], previos: Set<pid_t>) {
        self.principal = principal
        self.previos = previos
        porNombre = perfil.ayudantes.flatMap { try? NSRegularExpression(pattern: $0) }
        vigilados = perfil.vigilados.flatMap { try? NSRegularExpression(pattern: $0) }
        self.antes = antes
        actualiza()
    }
    private let antes: [pid_t: Consumo]

    static func coincide(_ regex: NSRegularExpression?, _ nombre: String) -> Bool {
        regex?.firstMatch(in: nombre, range: NSRange(nombre.startIndex..., in: nombre)) != nil
    }

    private func vinculo(_ pid: pid_t, nombre: String) -> Vinculo? {
        if pid == principal { return .principal }
        if let p = Procesos.ficha(pid)?.padre, p > 1, p == principal || miembros[p]?.vinculo.propio == true {
            return .descendiente
        }
        if Procesos.responsable(pid) == principal { return .responsable }
        if Self.coincide(porNombre, nombre) { return .porNombre }
        if Self.coincide(vigilados, nombre) { return .vigilado }
        return nil
    }

    func actualiza() {
        let ahora = Procesos.todos()
        for pid in ahora.sorted() where !vistos.contains(pid) {
            vistos.insert(pid)
            guard let ruta = Procesos.ruta(pid) else { continue }
            let nombre = (ruta as NSString).lastPathComponent
            guard let v = vinculo(pid, nombre: nombre) else {
                if !previos.contains(pid) { nuevosAjenos.append(nombre) }
                continue
            }
            guard let c = Procesos.consumo(pid) else { ilegibles.append(nombre); continue }
            let yaEstaba = previos.contains(pid)
            // Un proceso que nace con la app cuenta desde cero; uno que ya vivía, desde donde estaba.
            miembros[pid] = Miembro(pid: pid, nombre: nombre, vinculo: v, yaEstaba: yaEstaba,
                                    inicial: yaEstaba ? (antes[pid] ?? c) : Consumo(), ultimo: c)
        }
        relee()
    }

    func relee() {
        for (pid, m) in miembros where m.vivo {
            if let c = Procesos.consumo(pid) { miembros[pid]!.ultimo = c } else { miembros[pid]!.vivo = false }
        }
    }

    var sumados: [Miembro] { miembros.values.filter { $0.vinculo.suma } }

    /// Segundos de procesador gastados desde que se abrió la app por todo lo que se le suma.
    var cpu: Double { sumados.reduce(0) { $0 + $1.ultimo.cpu - $1.inicial.cpu } }

    func foto() -> Foto {
        actualiza()
        let lista = miembros.values.filter(\.vivo).sorted { $0.ultimo.huella > $1.ultimo.huella }
        let mb = { (c: Consumo) in Double(c.huella) / 1_048_576 }
        let procesos = lista.map { m in
            ProcesoMedido(pid: m.pid, nombre: m.nombre, vinculo: m.vinculo, yaEstaba: m.yaEstaba,
                          mb: mb(m.ultimo), mbAntes: m.yaEstaba ? mb(m.inicial) : nil,
                          hilos: Procesos.hilos(m.pid))
        }
        let suma = { (f: (ProcesoMedido) -> Bool) in procesos.filter(f).reduce(0) { $0 + $1.mb } }
        return Foto(principal: suma { $0.vinculo == .principal }, propios: suma { $0.vinculo.propio },
                    total: suma { $0.vinculo.suma },
                    hilosPrincipal: Procesos.hilos(principal) ?? 0,
                    hilosTotal: procesos.filter { $0.vinculo.suma }.reduce(0) { $0 + ($1.hilos ?? 0) },
                    procesos: procesos)
    }
}

struct ProcesoMedido: Codable {
    var pid: Int32
    var nombre: String
    var vinculo: Vinculo
    var yaEstaba: Bool
    var mb: Double
    var mbAntes: Double?
    var hilos: Int?
}

/// Memoria e hilos en un instante. `propios` = app + descendientes + los que trabajan por su cuenta;
/// `total` añade los servicios del sistema que su perfil nombra.
struct Foto: Codable {
    var principal: Double
    var propios: Double
    var total: Double
    var hilosPrincipal: Int
    var hilosTotal: Int
    var procesos: [ProcesoMedido]
}

// MARK: Carga y estado del Mac

struct Carga {
    let ocupado: UInt64
    let total: UInt64
    static func lee() -> Carga {
        var info = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &n)
            }
        }
        let t = info.cpu_ticks
        return Carga(ocupado: UInt64(t.0) + UInt64(t.1) + UInt64(t.3),
                     total: UInt64(t.0) + UInt64(t.1) + UInt64(t.2) + UInt64(t.3))
    }

    /// Núcleos ocupados de media entre dos lecturas.
    static func nucleos(_ a: Carga, _ b: Carga) -> Double {
        let total = Double(b.total &- a.total)
        guard total > 0 else { return 0 }
        return Double(b.ocupado &- a.ocupado) / total * Double(ProcessInfo.processInfo.activeProcessorCount)
    }

    static func nucleos(durante s: Double) -> Double {
        let a = lee()
        Reloj.espera(s)
        return nucleos(a, lee())
    }
}

struct Entorno: Codable {
    var modelo, chip, macOS: String
    var nucleos: Int
    var memoriaGB: Int
    var encendidoHoras: Double
    var carga1min: Double
    var termico: String
    var bajoConsumo: Bool
    var conBateria: Bool
    var pantallaBloqueada: Bool

    static func texto(_ clave: String) -> String {
        var n = 0
        guard sysctlbyname(clave, nil, &n, nil, 0) == 0, n > 0 else { return "?" }
        var b = [CChar](repeating: 0, count: n)
        sysctlbyname(clave, &b, &n, nil, 0)
        return String(cString: b)
    }

    static func lee() -> Entorno {
        let p = ProcessInfo.processInfo
        var media = [0.0, 0, 0]
        getloadavg(&media, 3)
        var arranque = timeval()
        var n = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &arranque, &n, nil, 0)
        let sesion = CGSessionCopyCurrentDictionary() as? [String: Any]
        let v = p.operatingSystemVersion
        return Entorno(
            modelo: texto("hw.model"), chip: texto("machdep.cpu.brand_string"),
            macOS: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion) (\(texto("kern.osversion")))",
            nucleos: p.activeProcessorCount, memoriaGB: Int(p.physicalMemory / 1_073_741_824),
            encendidoHoras: (Date().timeIntervalSince1970 - Double(arranque.tv_sec)) / 3600,
            carga1min: media[0],
            termico: ["normal", "templado", "serio", "crítico"][min(3, p.thermalState.rawValue)],
            bajoConsumo: p.isLowPowerModeEnabled,
            conBateria: orden("/usr/bin/pmset", ["-g", "batt"]).contains("Battery Power"),
            pantallaBloqueada: (sesion?["CGSSessionScreenIsLocked"] as? Bool) ?? false)
    }

    /// Motivos por los que una pasada no vale, sin contar la carga.
    var pegas: [String] {
        var r: [String] = []
        if pantallaBloqueada { r.append("pantalla bloqueada") }
        if bajoConsumo { r.append("modo de bajo consumo") }
        if conBateria { r.append("con batería") }
        if termico == "serio" || termico == "crítico" { r.append("Mac caliente (\(termico))") }
        return r
    }
}

/// Ejecuta una orden y devuelve su salida.
@discardableResult
func orden(_ ruta: String, _ args: [String]) -> String {
    let p = Process(), tubo = Pipe()
    p.executableURL = URL(fileURLWithPath: ruta)
    p.arguments = args
    p.standardOutput = tubo
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let d = tubo.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: d, as: UTF8.self)
}

/// Procesador acumulado del WindowServer. Es de otro usuario y solo `ps` puede leerlo.
func cpuWindowServer() -> Double? {
    let filas = orden("/bin/ps", ["-axo", "time=,comm="]).split(separator: "\n")
    guard let f = filas.first(where: { $0.hasSuffix("/WindowServer") }) else { return nil }
    let t = f.split(separator: " ")[0].replacingOccurrences(of: ",", with: ".")
    return t.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
}

/// Segundos desde la última pulsación de ratón o teclado de quien usa el Mac. No dice cuál fue.
func segundosSinEntrada() -> Double {
    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
}
