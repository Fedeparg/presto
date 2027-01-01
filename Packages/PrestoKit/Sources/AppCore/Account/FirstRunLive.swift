import Engine
import Foundation
import LibrarySync
import MusicAPI
import MusicKit
import PrestoUI

/// El permiso de Apple Music aún no se ha decidido. No es lo mismo que denegado: no hay nada que olvidar.
struct MusicAccessUndecided: Error {}

/// Token de usuario que da el sistema. No pide el permiso: eso lo hace la pantalla de bienvenida, después de
/// explicar para qué es. Si no, el diálogo del sistema saldría solo, con la primera petición.
struct SystemUserTokens: UserTokenProviding {
    let session = MusicSession()
    var access: @Sendable () -> MusicAccess = { MusicSession().access }

    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String {
        switch access() {
        case .authorized: return try await session.userToken(developerToken: developerToken, forceRefresh: forceRefresh)
        case .notDetermined: throw MusicAccessUndecided()
        case .denied, .restricted: throw MusicAccessDenied()
        }
    }
}

extension FirstRunPermission {
    init(_ access: MusicAccess) {
        switch access {
        case .notDetermined: self = .notDetermined
        case .authorized: self = .authorized
        case .denied: self = .denied
        case .restricted: self = .restricted
        }
    }
}

extension ConnectionProblem {
    /// Qué le falta al usuario, según el fallo de conectar.
    init(_ error: any Error) {
        switch error {
        case is MusicAccessDenied, is MusicAccessUndecided: self = .permissionDenied
        case is MusicSessionClosed: self = .noSession
        case let error as MusicTokenRequestError:
            switch error {
            case .privacyAcknowledgementRequired: self = .privacyNotAccepted
            case .userTokenRequestFailed: self = .offline
            default: self = .serviceUnavailable
            }
        case is URLError: self = .offline
        case DeveloperTokenError.transport: self = .offline
        case let error as MusicAPIError:
            switch error {
            case .transport: self = .offline
            case .developerTokenUnavailable(let underlying): self.init(underlying)
            case .userTokenUnavailable(let underlying?): self.init(underlying)
            case .unauthorized(.subscription, _): self = .noSubscription
            default: self = .serviceUnavailable
            }
        default: self = .serviceUnavailable
        }
    }
}

extension LibrarySyncStatus.Part {
    init(_ phase: LibrarySyncProgress.Phase) {
        switch phase {
        case .albums: self = .albums
        case .playlists: self = .playlists
        case .artists: self = .artists
        case .songs: self = .songs
        case .playlistTracks: self = .playlistTracks
        }
    }
}

/// Lo que la primera ejecución le pregunta a MusicKit sobre este Mac. Las pruebas ponen otro: no pueden
/// sacar diálogos ni mirar la cuenta de nadie. Consultar el permiso le cuesta al sistema de 13 a 27 ms cada
/// vez: nada de esto está atado al hilo principal.
struct SystemMusic {
    /// Sin memoria: es lo que se mira al volver de Ajustes del Sistema.
    var access: @Sendable () -> MusicAccess = { MusicSession().refreshAccess() }
    var requestAccess: @MainActor () async -> MusicAccess = { await MusicSession().requestAccess() }
    var canPlayCatalog: @Sendable () async -> Bool? = {
        guard MusicSession().access == .authorized else { return nil }
        return try? await MusicSubscription.current.canPlayCatalogContent
    }
}

extension FirstRunModel {
    /// La primera ejecución de la app de verdad.
    static func live(
        session: AccountSession, developerTokens: any DeveloperTokenProviding, userTokens: any UserTokenProviding, access: APIAccess, library: LibraryService,
        system: SystemMusic = SystemMusic()
    ) -> FirstRunModel {
        let model = FirstRunModel(session: session, probes: FirstRunProbes(
            permission: { FirstRunPermission(system.access()) },
            requestPermission: { FirstRunPermission(await system.requestAccess()) },
            // La tienda solo se sabe habiendo entrado, y al cerrarse la sesión se olvida.
            hasConnected: { access.context != nil },
            connect: {
                do {
                    let app = try await developerTokens.developerToken(replacing: nil)
                    // Siempre: con la tienda guardada, `ready()` no nota que ya no hay sesión.
                    _ = try await userTokens.userToken(developerToken: app, forceRefresh: false)
                    _ = try await access.ready()
                    return nil
                } catch {
                    return ConnectionProblem(error)
                }
            },
            canPlayCatalog: { await system.canPlayCatalog() },
            becameReady: { [weak library] in library?.syncSoon() },
            retrySync: { [weak library] in
                do { try await library?.sync() } catch { return false }
                return true
            }
        ))
        library.onSyncStatus = { [weak model] in model?.sync = $0 }
        library.onSession = { [weak model] change in
            switch change {
            case .closed: model?.sessionClosed()
            // Ha vuelto a haber token: si se estaba esperando a eso, adelante.
            case .another: model?.refresh()
            }
        }
        return model
    }
}
