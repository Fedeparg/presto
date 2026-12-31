// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
/// Espera a que se cumpla algo mirándolo cada poco, para los modos de prueba y de medida.
/// Devuelve si se ha cumplido antes de agotar el plazo.
/// - Parameter step: cada cuánto se mira: es también la resolución de lo que se mida.
@MainActor
@discardableResult
func waitUntil(_ timeout: Duration, every step: Duration, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: step)
    }
    return condition()
}
#endif
