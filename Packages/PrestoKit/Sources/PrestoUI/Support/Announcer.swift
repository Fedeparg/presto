import SwiftUI

/// Lo que hay que decirle a quien usa VoiceOver porque ocurre sin que mueva el cursor. Todos los
/// avisos pasan por aquí para que una prueba pueda oírlos.
@MainActor
enum Announcer {
    static var post: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
}
