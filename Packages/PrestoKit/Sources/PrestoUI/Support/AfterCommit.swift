import Foundation

/// Ejecuta algo cuando el fotograma en curso ya se ha entregado al sistema: al final
/// de la vuelta del bucle principal, después de que AppKit y Core Animation confirmen
/// los cambios. Es lo más cerca de «ya se ve» que se puede medir desde la app; falta
/// como mucho el refresco de la pantalla.
@MainActor
enum AfterCommit {
    static func run(_ action: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            MainActor.assumeIsolated(action)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
