import AppCore
import SwiftUI

@main
struct PrestoApp: App {
    @NSApplicationDelegateAdaptor(PrestoAppDelegate.self) private var delegate

    init() { AppBootstrap.start() }

    var body: some Scene { PrestoScene() }
}
