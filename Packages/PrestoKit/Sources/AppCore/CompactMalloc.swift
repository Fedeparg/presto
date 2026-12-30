import Darwin
import Foundation

/// Pone el asignador de memoria del sistema en modo compacto.
///
/// En su modo normal se queda con las páginas que va liberando: tras recorrer la biblioteca,
/// la app ocupa 77 MB, de los que 21 son páginas vacías, y `malloc_zone_pressure_relief` no las
/// devuelve. En modo compacto ocupa 44 MB y pintar una página tarda lo mismo.
///
/// El modo solo se puede elegir con una variable de entorno que se lee al nacer el proceso, así
/// que la app se vuelve a ejecutar a sí misma con ella puesta. Sigue siendo el mismo proceso.
/// Ponerla en `LSEnvironment` del `Info.plist` ahorraría ese paso, pero entonces el sistema se
/// niega a abrir la app algunas veces después de recompilarla.
///
/// La variable no está documentada. Si un macOS futuro la ignora, todo funciona igual y solo
/// se vuelve a ocupar más.
enum CompactMalloc {
    static let variable = "MallocSpaceEfficient"

    /// Hay que llamarla lo primero de todo: lo que se haya hecho antes en el proceso se pierde.
    static func relaunchIfNeeded() {
        // Con la variable ya puesta, a lo que sea, no se toca nada: así nunca entra en bucle.
        guard getenv(variable) == nil, let executable = Bundle.main.executablePath else { return }
        setenv(variable, "1", 1)
        // Solo vuelve si ha fallado; en ese caso se sigue arrancando con el asignador normal.
        execv(executable, CommandLine.unsafeArgv)
        unsetenv(variable)
    }
}
