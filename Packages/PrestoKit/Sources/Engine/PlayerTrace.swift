// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import Foundation
import ObjectiveC
import os

/// Apunta desde qué hilo se toca el reproductor de MediaPlayer que hay debajo de MusicKit, y cuánto tarda cada
/// llamada. Es la única forma de saber en qué hilo acaban las funciones asíncronas de MusicKit. Solo para las
/// pruebas con la app real: envuelve métodos del sistema, y dura lo que el proceso.
public enum PlayerTrace {
    public struct Entry: Codable, Sendable {
        public var method: String
        public var isMain: Bool
        public var count = 0
        public var maximum = 0.0
        public var total = 0.0
        /// Cada llamada de más de 4 ms: cuándo (reloj del sistema) y cuántos milisegundos.
        public var slow: [[Double]] = []
    }

    private static let entries = OSAllocatedUnfairLock(initialState: [String: Entry]())

    public static var report: [Entry] { entries.withLock { $0.values.sorted { ($0.method, $0.isMain ? 0 : 1) < ($1.method, $1.isMain ? 0 : 1) } } }

    private static func measure<T>(_ name: String, _ body: () -> T) -> T {
        let isMain = Thread.isMainThread, start = ContinuousClock.now
        defer {
            let ms = (ContinuousClock.now - start).seconds * 1000
            entries.withLock {
                var entry = $0["\(name)|\(isMain)"] ?? Entry(method: name, isMain: isMain)
                entry.count += 1
                entry.total += ms
                entry.maximum = max(entry.maximum, ms)
                if ms > 4 { entry.slow.append([Date.now.timeIntervalSince1970, ms]) }
                $0["\(name)|\(isMain)"] = entry
            }
        }
        return body()
    }

    /// Hay que llamarla antes de crear el reproductor.
    public static func start() {
        // MusicKit lo carga cuando le hace falta; aquí tiene que estar ya.
        dlopen("/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer", RTLD_NOW)
        let base = "MPMusicPlayerController", application = "MPMusicPlayerApplicationController"
        // Sin la posición guardada, leerla pregunta al servicio y espera.
        let snapshot = (NSClassFromString(base) as AnyClass?).flatMap { class_getInstanceVariable($0, "_serverTimeSnapshot") }.map(ivar_getOffset)
        wrap(base, "currentPlaybackTime") { original, selector in
            let call = unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector) -> Double).self)
            let block: @convention(block) (AnyObject) -> Double = { player in
                let isKept = snapshot.map { Unmanaged.passUnretained(player).toOpaque().load(fromByteOffset: $0, as: UInt.self) != 0 } ?? true
                return measure(isKept ? "currentPlaybackTime" : "currentPlaybackTime (pregunta)") { call(player, selector) }
            }
            return block
        }
        wrap(base, "setCurrentPlaybackTime:") { original, selector in
            let call = unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector, Double) -> Void).self)
            let block: @convention(block) (AnyObject, Double) -> Void = { player, seconds in measure("setCurrentPlaybackTime:") { call(player, selector, seconds) } }
            return block
        }
        wrap(application, "setRelativeVolume:") { original, selector in
            let call = unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector, Float) -> Void).self)
            let block: @convention(block) (AnyObject, Float) -> Void = { player, volume in measure("setRelativeVolume:") { call(player, selector, volume) } }
            return block
        }
        for name in ["play", "pause", "stop", "skipToNextItem", "skipToPreviousItem", "skipToBeginning", "_clearConnection"] {
            wrap(base, name) { original, selector in
                let call = unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector) -> Void).self)
                let block: @convention(block) (AnyObject) -> Void = { player in measure(name) { call(player, selector) } }
                return block
            }
        }
        for name in ["playbackState", "repeatMode"] {
            wrap(base, name) { original, selector in
                let call = unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector) -> Int).self)
                let block: @convention(block) (AnyObject) -> Int = { player in measure(name) { call(player, selector) } }
                return block
            }
        }
        wrap(base, "nowPlayingItem") { original, selector in
            let call = unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?).self)
            let block: @convention(block) (AnyObject) -> Unmanaged<AnyObject>? = { player in measure("nowPlayingItem") { call(player, selector) } }
            return block
        }
        for (type, name) in [(base, "setQueueWithDescriptor:"), (base, "_onQueue_applyServerStateUpdateRecord:"), (base, "prepareToPlayWithCompletionHandler:"), (base, "onServer:"), (base, "setNowPlayingItem:"), (base, "_setNowPlayingItemWithIdentifier:")] {
            wrap(type, name) { original, selector in
                let call = unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector, AnyObject?) -> Void).self)
                let block: @convention(block) (AnyObject, AnyObject?) -> Void = { player, value in measure(name) { call(player, selector, value) } }
                return block
            }
        }
        wrap(application, "performQueueTransaction:completionHandler:") { original, selector in
            let call = unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector, AnyObject?, AnyObject?) -> Void).self)
            let block: @convention(block) (AnyObject, AnyObject?, AnyObject?) -> Void = { player, transaction, done in
                measure("performQueueTransaction:") { call(player, selector, transaction, done) }
            }
            return block
        }
    }

    private static func wrap(_ type: String, _ name: String, _ block: (IMP, Selector) -> Any) {
        let selector = Selector((name))
        guard let type = NSClassFromString(type), let method = class_getInstanceMethod(type, selector) else { return }
        method_setImplementation(method, imp_implementationWithBlock(block(method_getImplementation(method), selector)))
    }
}
#endif
