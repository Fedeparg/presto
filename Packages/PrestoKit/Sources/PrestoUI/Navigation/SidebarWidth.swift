import AppKit

/// Lo que mide la barra lateral.
///
/// La de Música mide 208 puntos, que es también lo que le da el sistema a una barra lateral. Lo que no cabe se corta con
/// puntos suspensivos, y se puede ensanchar. No crece con el texto de la app: ampliado, el nombre pasa a la línea
/// siguiente.
@MainActor
enum SidebarWidth {
    static let standard: CGFloat = 208
    /// Las medidas con las que salía antes, con los iconos medianos y con los grandes.
    static let former: [CGFloat] = [238, 260]
    static let key = "sidebar.standardWidth"

    /// El sistema recuerda el ancho aunque nadie lo haya tocado. Una sola vez, a quien la tenga como salía antes se le pone
    /// como sale ahora; a quien la haya movido, no.
    static func adopt(in split: NSSplitView, defaults: UserDefaults = .standard) {
        guard defaults.double(forKey: key) != standard, let sidebar = split.arrangedSubviews.first, !split.isSubviewCollapsed(sidebar), sidebar.frame.width > 0 else { return }
        defaults.set(standard, forKey: key)
        if former.contains(where: { abs($0 - sidebar.frame.width) <= 1 }) { split.setPosition(standard, ofDividerAt: 0) }
    }
}
