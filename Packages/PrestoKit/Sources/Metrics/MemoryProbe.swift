import Darwin
import Foundation

/// Memoria real (la «huella» que enseña el Monitor de Actividad) de Presto y
/// del proceso del sistema que reproduce el audio.
public enum MemoryProbe {
    public struct Reading: Sendable, Hashable {
        public let appMB: Double
        public let audioServiceMB: Double
        public var totalMB: Double { appMB + audioServiceMB }
    }

    public static func footprintMB(pid: pid_t = getpid()) -> Double {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : 0
    }

    /// Tiempo de procesador gastado por un proceso desde que nació.
    public static func cpuMilliseconds(pid: pid_t = getpid()) -> Double {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        var base = mach_timebase_info_data_t()
        guard result == 0, mach_timebase_info(&base) == KERN_SUCCESS else { return 0 }
        return milliseconds(user: info.ri_user_time, system: info.ri_system_time, base: base)
    }

    /// El núcleo lo cuenta en pasos de su reloj, no en nanosegundos. Se suma ya con decimales:
    /// como enteros, la suma podría no caber.
    static func milliseconds(user: UInt64, system: UInt64, base: mach_timebase_info_data_t) -> Double {
        guard base.denom > 0 else { return 0 }
        return (Double(user) + Double(system)) * Double(base.numer) / Double(base.denom) / 1_000_000
    }

    /// Identificadores de los procesos con ese nombre exacto. Solo ve los del usuario actual:
    /// el sistema no da el nombre de los procesos de otros usuarios.
    public static func pids(named name: String) -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var all = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&all, Int32(all.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: 256)
        return all.prefix(Int(filled)).filter { pid in
            guard pid > 0, proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
            return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) == name
        }
    }

    public static func read() -> Reading {
        let audio = pids(named: "RemotePlayerService").reduce(0) { $0 + footprintMB(pid: $1) }
        return Reading(appMB: footprintMB(), audioServiceMB: audio)
    }
}
