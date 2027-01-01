import Network

/// Si el Mac tiene por dónde salir a la red. Se pregunta solo cuando algo ha fallado: no se queda nada vigilando.
enum NetworkPath {
    static func isOffline() async -> Bool {
        // Lo primero que da es cómo está ahora.
        for await path in NWPathMonitor() { return path.status == .unsatisfied }
        return false
    }
}
