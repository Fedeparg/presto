import Foundation
import Updates

extension UpdateError {
    /// What happened and what can be done, for whoever is looking at the window.
    var text: String {
        switch self {
        case .unreachable: Strings.text("updates.error.unreachable")
        case .rateLimited(let date?): String(format: Strings.text("updates.error.rateLimited.until"), date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Strings.locale)))
        case .rateLimited(nil): Strings.text("updates.error.rateLimited")
        case .server, .unexpectedAnswer: Strings.text("updates.error.server")
        case .badSignature, .wrongUpdate, .notNewer, .badContents, .noKey: Strings.text("updates.error.untrusted")
        case .damagedDownload: Strings.text("updates.error.damaged")
        case .needsNewerSystem(let version): String(format: Strings.text("updates.error.needsSystem"), version)
        case .translocated: Strings.text("updates.error.translocated")
        case .notWritable, .swapFailed: Strings.text("updates.error.notWritable")
        case .replacedMeanwhile: Strings.text("updates.error.replaced")
        case .openElsewhere: Strings.text("updates.error.openElsewhere")
        case .noSpace: Strings.text("updates.error.noSpace")
        case .toolFailed: Strings.text("updates.error.generic")
        }
    }
}
