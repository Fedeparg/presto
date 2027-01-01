import SwiftUI

/// La página que se ve y, debajo y sin pintarse, la anterior.
///
/// Volver es lo que más se hace después de abrir algo, y montar Inicio otra vez costaba lo mismo que la primera. Y al
/// abrir, lo que tardaba en desmontarse la anterior lo esperaba la nueva. La que no se ve no se pulsa, no se lee, no tiene
/// el teclado ni mueve sus carátulas. Las cifras, en `docs/fases/fase-10-abrir-pagina.md`.
struct PageStack: View {
    let root: RootModel
    let width: CGFloat
    let layout: PageLayout
    let breakpoints: PageBreakpoints

    @State private var held = HeldPages()
    /// Sube al desmontar las que sobran.
    @State private var trims = 0

    var body: some View {
        let _ = trims
        let entry = root.navigation.current
        let pages = held.show(entry, root.page(for: entry), width: width)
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
        .background { PageName(page: root.page(for: entry)) }
        .onChange(of: entry.id, initial: true) { bringToolbar() }
        .task(id: entry.id) {
            // Cuando ya se ve la nueva y nada se mueve: desmontar una página pasa de un fotograma.
            try? await Task.sleep(for: .milliseconds(600))
            await MotionSettings.shared.settled()
            if !Task.isCancelled, held.trim(before: root.navigation) { trims += 1 }
        }
    }

    /// Lo que la página pone en la barra, cuando ya se ve la página. Colocar la barra cuesta unos 50 ms de sistema.
    private func bringToolbar() {
        let page = root.page(for: root.navigation.current)
        page.hasPageBehind = root.navigation.canGoBack
        page.whenPainted = { [weak root] in root?.updateToolbar() }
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
                if !isShown { hasKeyboard = false } else if page.shown != nil { page.contentAppeared() }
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

    /// La que se va a ver y las que ya estaban. Con otro ancho, solo esa: colocar las demás no lo ve nadie.
    func show(_ entry: NavigationModel.Entry, _ page: PageModel, width: CGFloat) -> [Item] {
        if width != self.width { items.removeAll { $0.id != entry.id } }
        self.width = width
        items.removeAll { $0.id != entry.id && !$0.page.route.canBeHeld }
        if !items.contains(where: { $0.id == entry.id && $0.page === page }) {
            items.removeAll { $0.id == entry.id }
            items.append(Item(id: entry.id, page: page))
        }
        return items
    }

    /// Deja la que se ve y aquella a la que se vuelve. Devuelve si sobraba alguna.
    func trim(before navigation: NavigationModel) -> Bool {
        let back = navigation.index > 0 ? navigation.entries[navigation.index - 1].id : nil
        let count = items.count
        items.removeAll { $0.id != navigation.current.id && $0.id != back }
        return items.count != count
    }
}

private extension Route {
    /// Buscar, Canciones y Artistas llevan su propio teclado y sueltan lo suyo al desmontarse.
    var canBeHeld: Bool { ![.search, .librarySongs, .libraryArtists].contains(self) }
}
