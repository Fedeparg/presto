/// Las órdenes que organizan la barra lateral. Las que son sobre una playlist, un álbum o una canción, como fijar,
/// están en `LibraryCommand`.
public enum SidebarCommand: Hashable, Sendable {
    /// Crea una playlist vacía, fuera de las carpetas.
    case createPlaylist(name: String)
    /// Crea una carpeta, suelta o dentro de otra y, si se dice, mete en ella una playlist u otra carpeta.
    case createFolder(name: String, parent: String? = nil, containing: String? = nil)
    case renameFolder(id: String, name: String)
    /// Solo si está vacía.
    case removeFolder(id: String)
    /// Mete una playlist o una carpeta en otra, al final. `nil`: fuera de todas.
    case move(id: String, folder: String?)
    /// Pone un fijado detrás de otro, o el primero si es `nil`.
    case movePin(id: String, after: String?)
}
