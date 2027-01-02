import SwiftUI

/// La página que se ve y, debajo y sin pintarse, la anterior y las de las secciones por las que se ha pasado.
///
/// Choosing a section again is the other thing done all the time, and building its page took most of the change, a good
/// part of it taking down the page being left. The section pages that can start over stay mounted.
///
/// Volver es lo que más se hace después de abrir algo, y montar Inicio otra vez costaba lo mismo que la primera. Y al
/// abrir, lo que tardaba en desmontarse la anterior lo esperaba la nueva. La que no se ve no se pulsa, no se lee, no tiene
/// el teclado ni mueve sus carátulas. Las cifras, en `docs/fases/fase-10-abrir-pagina.md`.
struct PageStack: View {
    let root: RootModel
    let width: CGFloat
    let layout: PageLayout
    let breakpoints: PageBreakpoints

    /// A screen reader, or any other app that reads the window the way one does.
    @Environment(\.accessibilityEnabled) private var isRead

    @State private var held = HeldPages()
    /// Sube al desmontar las que sobran.
    @State private var trims = 0

    var body: some View {
        let _ = trims
        let entry = root.navigation.current
        let pages = held.show(root.page(for: entry), in: root.navigation, width: width, sections: root.heldSections)
        ZStack {
            ForEach(pages) { item in
                let isShown = item.id == entry.id
                PageView(page: item.page)
                    .environment(\.pageLayout, layout)
                    .environment(\.pageBreakpoints, breakpoints)
                    .modifier(HeldPage(page: item.page, isShown: isShown))
                    // Instantáneo, como hace el sistema al cambiar de sección o de página: la nueva se
                    // ve entera en el primer fotograma.
                    .transition(.identity)
                    .zIndex(isShown ? 1 : 0)
            }
        }
        .onChange(of: isRead, initial: true) { PageModel.isRead = isRead }
        .background { PageName(page: root.page(for: entry)) }
        .onChange(of: entry.id, initial: true) { bringToolbar() }
        .task(id: entry.id) {
            // Cuando ya se ve la nueva y nada se mueve: desmontar una página pasa de un fotograma.
            try? await Task.sleep(for: .milliseconds(600))
            await MotionSettings.shared.settled()
            if !Task.isCancelled, held.trim(in: root.navigation, sections: root.heldSections) { trims += 1 }
        }
    }

    /// Lo que la página pone en la barra, cuando ya se ve la página. Colocar la barra cuesta unos 50 ms de sistema. Also after its covers, which come
    /// from the disk a moment later and would wait for it.
    private func bringToolbar() {
        let page = root.page(for: root.navigation.current)
        page.hasPageBehind = root.navigation.canGoBack
        page.whenPainted = { [weak root] in
            Task {
                await PaintMonitor.shared.coversDrawn()
                root?.updateToolbar()
            }
        }
        // Con el esqueleto puesto tampoco se espera más que esto: hay que poder volver.
        Task { [weak root, weak page] in
            try? await Task.sleep(for: .milliseconds(250))
            page?.whenPainted = nil
            root?.updateToolbar()
        }
    }
}

/// No se ve en la barra, pero es el nombre de la ventana en el menú Ventana, en Mission Control y para VoiceOver.
private struct PageName: View {
    let page: PageModel

    var body: some View { Color.clear.navigationTitle(page.state.content?.title ?? "Presto") }
}

private struct HeldPage: ViewModifier {
    let page: PageModel
    let isShown: Bool

    /// Algo de la página tiene el teclado.
    @FocusState private var hasKeyboard: Bool

    func body(content: Content) -> some View {
        content
            .focused($hasKeyboard)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
            .disabled(!isShown)
            .environment(\.isPageShown, isShown)
            // Al volver no aparece nada, que ya estaba puesto.
            .onChange(of: isShown) { _, isShown in
                if !isShown { hasKeyboard = false } else if page.shown != nil { page.contentAppeared(isHeld: true) }
            }
    }
}

extension EnvironmentValues {
    /// La página está delante. Las que se conservan montadas siguen ahí, y lo que se mueve tiene que saberlo.
    @Entry var isPageShown = true
}

/// Qué páginas siguen montadas. No se observa: la pregunta quien las pinta.
@MainActor
final class HeldPages {
    struct Item: Identifiable {
        let id: NavigationModel.Entry.ID
        /// La suya, aunque el historial ya la haya olvidado.
        let page: PageModel
    }

    private(set) var items: [Item] = []
    private var width: CGFloat?
    /// La última que se ha enseñado.
    private var shown: NavigationModel.Entry.ID?

    /// La que se va a ver y, debajo, la que se deja, aquella a la que se vuelve y las de `sections`: pasando deprisa de
    /// una a otra no se juntan más. Con otro ancho, solo la que se ve: colocar las demás no lo ve nadie.
    func show(_ page: PageModel, in navigation: NavigationModel, width: CGFloat, sections: Set<NavigationModel.Entry.ID> = []) -> [Item] {
        let id = navigation.current.id
        keep(width == self.width ? [id, shown, Self.back(in: navigation)] : [id], or: width == self.width ? sections : [])
        (self.width, shown) = (width, id)
        items.removeAll { $0.id == id ? $0.page !== page : !$0.page.route.canBeHeld }
        if !items.contains(where: { $0.id == id }) { items.append(Item(id: id, page: page)) }
        return items
    }

    /// Deja la que se ve, aquella a la que se vuelve y las de `sections`. Devuelve si sobraba alguna.
    func trim(in navigation: NavigationModel, sections: Set<NavigationModel.Entry.ID> = []) -> Bool {
        let count = items.count
        keep([navigation.current.id, Self.back(in: navigation)], or: sections)
        return items.count != count
    }

    private func keep(_ ids: [NavigationModel.Entry.ID?], or others: Set<NavigationModel.Entry.ID>) { items.removeAll { !ids.contains($0.id) && !others.contains($0.id) } }

    private static func back(in navigation: NavigationModel) -> NavigationModel.Entry.ID? {
        navigation.canGoBack ? navigation.entries[navigation.index - 1].id : nil
    }
}

extension Route {
    /// Buscar, Canciones y Artistas llevan su propio teclado y sueltan lo suyo al desmontarse.
    var canBeHeld: Bool { ![.search, .librarySongs, .libraryArtists].contains(self) }
}
