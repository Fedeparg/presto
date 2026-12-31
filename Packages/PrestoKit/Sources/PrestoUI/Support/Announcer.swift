import SwiftUI

/// Lo que hay que decirle a quien usa VoiceOver porque ocurre sin que mueva el cursor. Todos los
/// avisos pasan por aquí para que una prueba pueda oírlos.
@MainActor
enum Announcer {
    static var post: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    /// Lo de las páginas: cuál ha llegado y qué se elige en ella. Aparte porque cada página que se monta dice
    /// algo, y las pruebas montan muchas a la vez: quien escucha lo demás puede callarlo.
    static var postPage: (String) -> Void = { post($0) }
}
