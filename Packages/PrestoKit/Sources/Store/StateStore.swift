import Foundation
import GRDB
import Metrics
import os

/// Clave de un valor pequeño de estado, con su tipo y su valor por defecto.
///
///     extension StateKey where Value == Double {
///         static let sidebarWidth = StateKey("sidebar.width", default: 220)
///     }
public struct StateKey<Value: Codable & Sendable>: Sendable {
    public let name: String
    public let defaultValue: Value

    public init(_ name: String, default defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

/// Estado pequeño de la app: última sección abierta, ancho de la barra lateral, etc.
///
/// Todos los valores se cargan en memoria al abrir, así que leer no toca el disco. Escribir
/// cambia la memoria al momento y el disco poco después, agrupando los cambios seguidos
/// (arrastrar el borde de la barra lateral produce una escritura, no sesenta por segundo).
public final class StateStore: Sendable {
    private struct State {
        /// Valores codificados en JSON.
        var values: [String: Data]
        /// Claves cambiadas que aún no están en disco.
        var dirty: Set<String> = []
        var isFlushScheduled = false
    }

    private static let flushDelay = Duration.milliseconds(250)

    private let connection: StoreConnection
    private let state: OSAllocatedUnfairLock<State>

    init(connection: StoreConnection) throws {
        self.connection = connection
        let values = try connection.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT key, value FROM appState")
            return Dictionary(uniqueKeysWithValues: rows.map { ($0[0] as String, $0[1] as Data) })
        }
        state = OSAllocatedUnfairLock(initialState: State(values: values))
    }

    /// Valor guardado, o el de por defecto si no hay ninguno o ya no encaja con el tipo.
    public func value<Value>(for key: StateKey<Value>) -> Value {
        guard let data = state.withLock({ $0.values[key.name] }) else { return key.defaultValue }
        do { return try JSONDecoder().decode(Value.self, from: data) } catch {
            StoreConnection.logger.error("Estado ilegible en \(key.name, privacy: .public): \(error)")
            return key.defaultValue
        }
    }

    /// Cambia un valor. Se ve en la siguiente lectura y llega al disco en segundo plano.
    /// Solo lanza un error si el valor no se puede codificar en JSON (un `Double` infinito, por ejemplo).
    public func set<Value>(_ value: Value, for key: StateKey<Value>) throws {
        update(key.name, to: try JSONEncoder().encode(value))
    }

    /// Vuelve al valor por defecto.
    public func remove<Value>(_ key: StateKey<Value>) {
        update(key.name, to: nil)
    }

    private func update(_ name: String, to data: Data?) {
        let mustSchedule = state.withLock { state in
            guard state.values[name] != data else { return false }
            state.values[name] = data
            state.dirty.insert(name)
            defer { state.isFlushScheduled = true }
            return !state.isFlushScheduled
        }
        guard mustSchedule else { return }
        Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(for: Self.flushDelay)
            do { try await flush() } catch {
                StoreConnection.logger.error("No se ha podido guardar el estado: \(error)")
            }
        }
    }

    /// Escribe ya los cambios pendientes. Si falla, siguen pendientes para el próximo intento.
    public func flush() async throws {
        guard hasChanges else { return }
        let interval = Metrics.begin("store.state.write")
        defer { interval.end() }
        let taken = OSAllocatedUnfairLock(initialState: Set<String>())
        do { try await connection.writeAsync { [self] in try writeChanges($0, taken: taken) } } catch {
            restore(taken)
            throw error
        }
    }

    func flushBlocking() throws {
        guard hasChanges else { return }
        let interval = Metrics.begin("store.state.write", "bloqueante")
        defer { interval.end() }
        let taken = OSAllocatedUnfairLock(initialState: Set<String>())
        do { try connection.write { try writeChanges($0, taken: taken) } } catch {
            restore(taken)
            throw error
        }
    }

    private var hasChanges: Bool { state.withLock { !$0.dirty.isEmpty } }

    /// Recoge los cambios ya dentro de la escritura. Las escrituras van de una en una, así que
    /// un valor antiguo nunca puede llegar al disco después de uno más nuevo.
    private func writeChanges(_ db: Database, taken: OSAllocatedUnfairLock<Set<String>>) throws {
        let changes = state.withLock { state in
            let changes = state.dirty.map { (name: $0, data: state.values[$0]) }
            state.dirty.removeAll()
            state.isFlushScheduled = false
            return changes
        }
        taken.withLock { $0 = Set(changes.map(\.name)) }
        for change in changes {
            if let data = change.data {
                try db.execute(
                    sql: "INSERT INTO appState (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                    arguments: [change.name, data]
                )
            } else {
                try db.execute(sql: "DELETE FROM appState WHERE key = ?", arguments: [change.name])
            }
        }
    }

    private func restore(_ taken: OSAllocatedUnfairLock<Set<String>>) {
        let names = taken.withLock { $0 }
        state.withLock { $0.dirty.formUnion(names) }
    }
}
