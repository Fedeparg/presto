import Foundation

/// «Obtener información» desde código, para la prueba automática y las capturas de UIPreview.
extension UIAutomation {
    /// Como ⌘I con esa fila de la página que se ve elegida. Devuelve si había de qué informar.
    @discardableResult public static func showInfo(ofTrackAt index: Int) -> Bool {
        guard let root else { return false }
        let page = root.page(for: root.navigation.current)
        guard let tracks = page.state.content?.tracks, tracks.indices.contains(index) else { return false }
        page.click(index)
        return showInfo()
    }

    /// Como ⌘I: de la canción elegida o, sin ninguna, del álbum o la playlist que se ve.
    @discardableResult public static func showInfo() -> Bool {
        guard let root, let target = root.infoTarget else { return false }
        root.showInfo(of: target)
        return root.info.isPresented
    }

    /// Como el botón del panel.
    public static func closeInfo() { root?.info.close() }

    public static var isInfoOpen: Bool { root?.info.isPresented == true }
    /// El título de lo que enseña el panel.
    public static var infoTitle: String? { root.flatMap { $0.info.isPresented ? $0.info.item?.title : nil } }
    /// Los datos que enseña, «nombre: valor», en su orden.
    public static var infoRows: [String] {
        guard let root, root.info.isPresented, let info = root.info.item else { return [] }
        return InfoFields.sections(for: info).flatMap(\.fields).map { "\($0.label): \($0.value)" }
    }
    /// Ha contestado la fuente: lo que se ve ya es todo lo que se sabe.
    public static func infoCompleted() async { await root?.info.completion?.value }
    /// Los créditos que enseña, «nombre: papeles», o el mensaje que hay en su lugar.
    public static var infoCredits: [String] {
        guard let root, root.info.isPresented, case .answered(let answer) = root.info.credits else { return [] }
        switch answer {
        case .found(let sections): return sections.flatMap(\.people).map { "\($0.name): \($0.roles.joined(separator: ", "))" }
        case .failed(let reason): return [reason]
        }
    }
    public static var areInfoCreditsLoading: Bool { root?.info.credits == .loading }
    public static func infoCreditsLoaded() async { await root?.info.creditsLoad?.value }
    /// Como llama el menú a la orden.
    public static var getInfoTitle: String { L10n.getInfo.text }
    /// La página que se ve ha terminado de pintarse, para capturarla. `false` si se agota el plazo.
    @discardableResult public static func pagePainted() async -> Bool {
        await PaintMonitor.shared.waitUntilSettled(.content, quiet: .milliseconds(600), timeout: .seconds(15))
    }
}

extension UIAutomation {
    /// Como «Obtener información» en el menú «…» de la cabecera: del álbum o la playlist que se ve.
    @discardableResult public static func showInfoOfPage() -> Bool {
        guard let root, let target = root.pageTarget else { return false }
        root.showInfo(of: target)
        return root.info.isPresented
    }
}
