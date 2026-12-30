import AppKit
import Metrics
import PrestoUI

/// Prueba la barra lateral: orden de las filas, grupo de fijados, selección y cambios que llegan
/// con la app abierta. `PRESTO_SELFTEST_ONLY=sidebar`.
@MainActor
enum SidebarSelfTest {
    /// Filas con los fijados y las carpetas plegados. Los títulos de sección también cuentan.
    enum Row {
        static let home = 1, radio = 3, pins = 5, albums = 8, songs = 9, musicVideos = 10, madeForYou = 11, allPlaylists = 13, favorites = 14
        /// Centro de la fila en la ventana, desde arriba: 32 puntos por fila más el título de «Biblioteca».
        static func y(_ row: Int) -> CGFloat { row < 4 ? 69 + CGFloat(row) * 32 : 228 + CGFloat(row - 5) * 32 }
    }

    private static let expandedKey = "sidebar.pins.expanded"

    static func prepare() { UserDefaults.standard.set(false, forKey: expandedKey) }

    static func run(source: PreviewSource, isActive: Bool) async {
        print("\nBarra lateral:")
        for (row, route) in [(Row.musicVideos, Route.libraryMusicVideos), (Row.madeForYou, .madeForYou), (Row.allPlaylists, .libraryPlaylists), (Row.pins, .pins), (Row.favorites, .playlist(id: "20", library: true))] {
            SelfTest.openSection(row: row)
            await SelfTest.pause(700)
            SelfTest.check("la fila \(row) abre \(route.name)", UIAutomation.currentRoute == route)
        }

        let collapsed = SelfTest.sidebarTable?.numberOfRows ?? 0
        if isActive {
            // El triángulo del grupo, con la animación de la lista.
            SelfTest.click(x: 18, y: Row.y(Row.pins))
        } else {
            UserDefaults.standard.set(true, forKey: expandedKey)
        }
        await SelfTest.pause(800)
        SelfTest.check("desplegar los fijados enseña \(PreviewData.pins.count) filas más", SelfTest.sidebarTable?.numberOfRows == collapsed + PreviewData.pins.count)
        SelfTest.shot("barra-fijados")

        // El primer fijado es también una playlist de más abajo: solo se marca la fila pulsada.
        SelfTest.openSection(row: Row.pins + 1)
        await SelfTest.pause(700)
        SelfTest.check("un fijado abre su página", UIAutomation.currentRoute == PreviewData.pins[0].route)
        SelfTest.check("y se marca él, no su playlist", SelfTest.sidebarTable?.selectedRowIndexes == [Row.pins + 1])

        // Con el grupo desplegado y algo elegido, llegan cambios de la sincronización.
        source.changeSidebar(playlists: [SidebarPlaylist(id: "nueva", name: "Recién llegada", route: .playlist(id: "99", library: true))] + PreviewData.playlists, pins: Array(PreviewData.sidebarPins.dropLast()))
        await SelfTest.pause(900)
        SelfTest.check("una playlist más y un fijado menos", SelfTest.sidebarTable?.numberOfRows == collapsed + PreviewData.pins.count)
        SelfTest.check("la selección se conserva", SelfTest.sidebarTable?.selectedRowIndexes == [Row.pins + 1])
        SelfTest.shot("barra-cambios")
        source.changeSidebar(playlists: PreviewData.playlists, pins: PreviewData.sidebarPins)
        await SelfTest.pause(900)

        UserDefaults.standard.set(false, forKey: expandedKey)
        await SelfTest.pause(800)
        SelfTest.check("plegarlos las quita", SelfTest.sidebarTable?.numberOfRows == collapsed)
        SelfTest.openSection(row: Row.home)
        await SelfTest.pause(600)
    }
}
