import Foundation
import PreferencesTestSupport
import Testing
@testable import PrestoUI

@MainActor
private final class FakeAccount: PageSource {
    var account: SidebarAccount?
    let updates = AsyncStream<SidebarAccount?>.makeStream()

    init(_ account: SidebarAccount?) { self.account = account }

    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func cachedSidebar() -> SidebarContents { SidebarContents(account: account) }
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func sidebarAccount() -> AsyncStream<SidebarAccount?> { updates.stream }
    func play(_ track: TrackRow, in route: Route) {}
}

@MainActor
private final class Rig {
    private let name = ScratchPreferences.name()
    let defaults: UserDefaults
    let source: FakeAccount
    let session: AccountSession
    let editing: SwitchSetting
    let model: SettingsModel
    private var following: Task<Void, Never>?

    init(account: SidebarAccount? = SidebarAccount(name: "Laura Ejemplo"), editingLock: SwitchSetting.Lock? = nil) {
        defaults = UserDefaults(suiteName: name)!
        source = FakeAccount(account)
        session = AccountSession(defaults: defaults)
        editing = SwitchSetting(key: SwitchSetting.libraryEditingKey, lock: editingLock, defaults: defaults)
        model = SettingsModel(source: source, animatedArtwork: SwitchSetting(key: SwitchSetting.animatedArtworkKey, defaults: defaults), libraryEditing: editing, session: session)
    }

    /// Como abrir la ventana.
    func open() async {
        following = Task { [model] in await model.followAccount() }
        await settle()
    }

    func settle() async { for _ in 0..<20 { await Task.yield() } }

    func close() {
        following?.cancel()
        defaults.removePersistentDomain(forName: name)
    }
}

@MainActor
@Suite("Ajustes")
struct SettingsTests {
    @Test("Un interruptor nace encendido, se guarda y avisa una vez por cambio")
    func switchIsSaved() {
        let rig = Rig()
        defer { rig.close() }
        var changes: [Bool] = []
        rig.editing.onChange = { changes.append($0) }
        #expect(rig.editing.isOn && rig.defaults.object(forKey: SwitchSetting.libraryEditingKey) == nil)
        rig.editing.isOn = true
        rig.editing.isOn = false
        rig.editing.isOn = false
        #expect(changes == [false])
        #expect(!SwitchSetting(key: SwitchSetting.libraryEditingKey, defaults: rig.defaults).isOn)
        rig.editing.isOn = true
        #expect(changes == [false, true])
        #expect(SwitchSetting(key: SwitchSetting.libraryEditingKey, defaults: rig.defaults).isOn)
    }

    @Test("Guardado desde fuera sin ser un booleano: se entiende, y lo que no se entiende es apagado", arguments: [
        ("NO", false), ("false", false), ("0", false), ("", false), ("apagado", false), ("YES", true), ("1", true),
    ])
    func switchSavedAsText(text: String, isOn: Bool) {
        let rig = Rig()
        defer { rig.close() }
        // Como lo deja «defaults write app.presto.Presto library.editing NO», sin «-bool».
        rig.defaults.set(text, forKey: SwitchSetting.libraryEditingKey)
        #expect(SwitchSetting(key: SwitchSetting.libraryEditingKey, defaults: rig.defaults).isOn == isOn)
        rig.defaults.set(["NO"], forKey: SwitchSetting.libraryEditingKey)
        #expect(!SwitchSetting(key: SwitchSetting.libraryEditingKey, defaults: rig.defaults).isOn)
    }

    @Test("Fijado al abrir la app: manda eso, no se guarda nada y se dice por qué", arguments: [
        SwitchSetting.Lock.variable("PRESTO_X", isOn: false), .variable("PRESTO_X", isOn: true), .unattended,
    ])
    func lockedSwitch(lock: SwitchSetting.Lock) throws {
        let rig = Rig(editingLock: lock)
        defer { rig.close() }
        rig.defaults.set(!lock.isOn, forKey: SwitchSetting.libraryEditingKey)
        let setting = SwitchSetting(key: SwitchSetting.libraryEditingKey, lock: lock, defaults: rig.defaults)
        setting.onChange = { _ in Issue.record("no ha cambiado nada") }
        #expect(setting.isOn == lock.isOn)
        setting.isOn.toggle()
        #expect(setting.isOn == lock.isOn)
        #expect(rig.defaults.bool(forKey: SwitchSetting.libraryEditingKey) == !lock.isOn)
        let reason = try #require(SettingsModel.explanation(of: lock))
        if case .variable(let name, _) = lock { #expect(reason.contains(name)) } else { #expect(reason == L10n.lockedUnattended.text) }
        #expect(SettingsModel.explanation(of: nil) == nil)
    }

#if !PRESTO_PUBLICA
    @Test("Las variables que fijan las carátulas animadas")
    func artworkLock() {
        #expect(MotionSettings.lock([:]) == nil)
        #expect(MotionSettings.lock(["PRESTO_ANIMATED_ARTWORK": ""]) == nil)
        #expect(MotionSettings.lock(["PRESTO_ANIMATED_ARTWORK": "0"]) == .variable("PRESTO_ANIMATED_ARTWORK", isOn: false))
        #expect(MotionSettings.lock(["PRESTO_ANIMATED_ARTWORK": "1"]) == .variable("PRESTO_ANIMATED_ARTWORK", isOn: true))
    }
#endif

    @Test("La cuenta es la de la barra lateral y sigue sus cambios")
    func accountFollowsTheSidebar() async {
        let rig = Rig()
        defer { rig.close() }
        #expect(rig.model.account == .none, "con la ventana cerrada no se ha preguntado nada")
        await rig.open()
        #expect(rig.model.account == .signedIn(SidebarAccount(name: "Laura Ejemplo")))
        rig.source.updates.continuation.yield(.unnamed)
        await rig.settle()
        #expect(rig.model.account == .signedIn(.unnamed) && rig.model.account.name == L10n.account.text)
        rig.source.updates.continuation.yield(nil)
        await rig.settle()
        #expect(rig.model.account == .none)
    }

    @Test("Cerrar la sesión pregunta antes, y cancelar no hace nada")
    func signingOutAsksFirst() async {
        let rig = Rig()
        defer { rig.close() }
        var changes: [Bool] = []
        rig.session.onChange = { changes.append($0) }
        await rig.open()
        rig.model.askToSignOut()
        #expect(rig.model.isConfirmingSignOut && !rig.session.isSignedOut)
        rig.model.isConfirmingSignOut = false
        #expect(changes.isEmpty && !rig.session.isSignedOut)

        rig.model.askToSignOut()
        rig.model.confirmSignOut()
        // Aunque la fuente aún no lo sepa, la cuenta ya no se enseña.
        #expect(rig.model.account == .signedOut && !rig.model.isConfirmingSignOut)
        #expect(changes == [true] && AccountSession(defaults: rig.defaults).isSignedOut)
        rig.source.updates.continuation.yield(nil)
        await rig.settle()
        #expect(rig.model.account == .signedOut)

        rig.model.signIn()
        #expect(changes == [true, false] && !AccountSession(defaults: rig.defaults).isSignedOut)
        #expect(rig.model.account == .none)
        rig.source.updates.continuation.yield(SidebarAccount(name: "Laura Ejemplo"))
        await rig.settle()
        #expect(rig.model.account == .signedIn(SidebarAccount(name: "Laura Ejemplo")))
    }

    @Test("Sin sesión en el Mac no hay nada que cerrar")
    func nothingToSignOut() async {
        let rig = Rig(account: nil)
        defer { rig.close() }
        await rig.open()
        rig.model.askToSignOut()
        #expect(!rig.model.isConfirmingSignOut)
    }

    @Test("La ventana se ensancha la mitad que el texto")
    func width() {
        #expect(SettingsView.width(textScale: 1) == 500 && SettingsView.width(textScale: 2) == 750)
    }
}
