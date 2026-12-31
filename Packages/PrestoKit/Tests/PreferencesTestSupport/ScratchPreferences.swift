import Foundation

/// Preferencias de usar y tirar para las pruebas.
///
/// Con un nombre suelto (`presto.tests.<UUID>`), `UserDefaults` escribe en `~/Library/Preferences`, y vaciarlo con
/// `removePersistentDomain` no borra el archivo: quedaba uno de 42 bytes por prueba y pasada, miles en el Mac de
/// quien las pasa. Con una ruta completa como nombre, el sistema lo guarda en esa ruta: todos van a una carpeta
/// temporal de este proceso, que se borra al acabar.
public enum ScratchPreferences {
    private static let folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appending(path: "presto-tests-preferences-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        atexit { try? FileManager.default.removeItem(at: ScratchPreferences.folder) }
        return folder
    }()

    /// Un nombre nuevo para `UserDefaults(suiteName:)`. Dos con el mismo nombre comparten lo guardado, como siempre.
    public static func name() -> String { folder.appending(path: UUID().uuidString).path }
}
