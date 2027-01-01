import Foundation
import Updates

/// What the coordinator asks of the updater. The tests give one that touches nothing.
struct UpdateWork: Sendable {
    var checkPlace: @Sendable () throws -> Void
    var check: @Sendable () async throws -> AvailableUpdate?
    var download: @Sendable (AvailableUpdate, @escaping @Sendable (Double) -> Void) async throws -> URL
    var stage: @Sendable (URL, AvailableUpdate) async throws -> StagedUpdate
    var swap: @Sendable (StagedUpdate) throws -> Void
    var discard: @Sendable (StagedUpdate) -> Void
    var reopen: @Sendable () throws -> Void
    /// Deletes the download.
    var forget: @Sendable () -> Void

    static func live(app: InstalledApp, source: UpdateSource, folder: URL) -> UpdateWork {
        let installer = UpdateInstaller(app: app)
        return UpdateWork(
            checkPlace: { try installer.checkPlace() },
            check: { try await UpdateClient(app: app, source: source).check() },
            download: { try await UpdateClient(app: app, source: source).download($0, to: folder, progress: $1) },
            stage: { try await installer.stage($0, $1) },
            swap: { try installer.swap($0) },
            discard: { installer.discard($0) },
            reopen: { try installer.reopenAfterExit() },
            forget: { try? FileManager.default.removeItem(at: folder) }
        )
    }
}
