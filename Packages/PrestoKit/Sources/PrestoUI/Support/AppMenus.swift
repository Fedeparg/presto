import SwiftUI

// Órdenes de los menús que no son de una sola pieza: ir a la canción que suena, la canción que
// suena en el menú «Canción» y la playlist nueva del menú «Archivo». Los nombres, los atajos y el
// sitio son los de Música: están en su `MainMenu.nib`, dentro de macOS.

// Órdenes de los menús que no son de una sola pieza. Los nombres, los atajos y el sitio son los de
// Música: están en su `MainMenu.nib`, dentro de macOS.

extension RootModel {
    /// Con la letra a pantalla completa la página no se ve: lo que la cambia no se ofrece.
    var canNavigate: Bool { !isLyricsFullScreen }
    var canGoBackFromMenu: Bool { canNavigate && navigation.canGoBack }
    var canGoForwardFromMenu: Bool { canNavigate && navigation.canGoForward }
}
