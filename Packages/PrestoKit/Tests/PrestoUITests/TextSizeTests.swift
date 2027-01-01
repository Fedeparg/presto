import AppKit
import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

@Suite(.alone) struct TextSizeTests {
    @Test func goesUpToTwiceTheSizeAndNeverBelowTheSystem() {
        #expect(TextSize.steps.first == 100 && TextSize.steps.last == 200)
        #expect(TextSize.steps == TextSize.steps.sorted())
        // El estilo más pequeño ya mide el mínimo de la guía: por eso no se puede reducir más.
        let smallest = NSFont.preferredFont(forTextStyle: .caption2).pointSize
        #expect(smallest * TextSize.scale(TextSize.steps[0]) >= 10)
    }

    @Test func walksTheStepsAndStopsAtTheEnds() {
        var percent = 100, visited = [100]
        while let next = TextSize.larger(than: percent) { percent = next; visited.append(next) }
        #expect(visited == TextSize.steps)
        while let next = TextSize.smaller(than: percent) { percent = next }
        #expect(percent == 100)
    }

    @Test(arguments: [(0, 100), (99, 100), (118, 125), (150, 150), (900, 200), (-3, 100)])
    func strangeSavedValuesBecomeAStep(saved: Int, expected: Int) {
        #expect(TextSize.normalized(saved) == expected)
    }

    @Test func commandsAreDisabledWhenThereIsNothingToDo() {
        func enabled(at percent: Int) -> [TextSizeCommand] { TextSizeCommand.allCases.filter { $0.target(from: percent) != nil } }
        #expect(enabled(at: 100) == [.increase])
        #expect(enabled(at: 150) == [.increase, .decrease, .actual])
        #expect(enabled(at: 200) == [.decrease, .actual])
    }

    @Test func isRememberedBetweenLaunches() throws {
        let name = ScratchPreferences.name()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(TextSize.percent(in: defaults) == 100)
        TextSizeCommand.increase.perform(in: defaults)
        TextSizeCommand.increase.perform(in: defaults)
        #expect(TextSize.percent(in: try #require(UserDefaults(suiteName: name))) == 125)
        TextSizeCommand.actual.perform(in: defaults)
        #expect(TextSize.percent(in: defaults) == 100)
        TextSizeCommand.decrease.perform(in: defaults)
        #expect(TextSize.percent(in: defaults) == 100)
    }

    @Test func shortcuts() {
        #expect(TextSizeCommand.increase.key == "+" && TextSizeCommand.decrease.key == "-" && TextSizeCommand.increase.modifiers == .command)
        // ⌘0 es la ventana principal.
        #expect(TextSizeCommand.actual.key == "0" && TextSizeCommand.actual.modifiers == [.command, .shift])
        #expect(TextSizeAlternateKey.key == "=")
        #expect(TextSizeAlternateKey.command(isShiftDown: false) == .increase && TextSizeAlternateKey.command(isShiftDown: true) == .actual)
    }

    /// El tamaño guardado llega a las vistas de dentro.
    @MainActor @Test func theChosenSizeReachesTheViews() async throws {
        let name = ScratchPreferences.name()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(150, forKey: TextSize.key)
        let seen = Seen()
        let host = NSHostingView(rootView: Probe(seen: seen).modifier(TextSizing(store: defaults)))
        host.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        host.layoutSubtreeIfNeeded()
        #expect(seen.scale == 1.5)
    }

    private final class Seen { var scale: CGFloat? }

    private struct Probe: View {
        let seen: Seen
        @Environment(\.textScale) private var scale

        var body: some View {
            let _ = seen.scale = scale
            Text(verbatim: "a").prestoFont(.body)
        }
    }

    @Test func layoutMakesRoomForLargerText() {
        #expect(PageLayout(width: 1118, textScale: 1) == PageLayout(width: 1118))
        let large = PageLayout(width: 1118, textScale: 2)
        #expect(large.columns == 4 && large.cardSide > PageLayout(width: 1118).cardSide && !large.isWide)
        #expect(large.largeCardWidth == PageLayout(width: 1118).largeCardWidth)
        #expect(PageLayout(width: 552).columns == 3 && PageLayout(width: 552, textScale: 2).columns == 2)
    }
}

@MainActor
@Suite(.alone) struct TextScaleViewTests {
    private struct Bar: View {
        @TextScaled var height = 46
        var body: some View { Color.clear.frame(width: 10, height: height) }
    }

    private func size(_ view: some View, scale: CGFloat) -> CGSize {
        NSHostingView(rootView: view.environment(\.textScale, scale)).fittingSize
    }

    /// `Font.scaled(by:)` sobre cada estilo del sistema, medido en pantalla.
    @Test func everyStyleGrowsWithTheFactor() {
        for font in [Font.largeTitle, .title, .title2, .title3, .headline, .body, .callout, .subheadline, .footnote, .caption] {
            let text = Text(verbatim: "Una canción cualquiera").prestoFont(font).fixedSize()
            let normal = size(text, scale: 1), double = size(text, scale: 2)
            #expect(normal == size(Text(verbatim: "Una canción cualquiera").font(font).fixedSize(), scale: 1), "al 100 % es la del sistema")
            #expect((1.8...2.2).contains(double.width / normal.width) && double.height > normal.height * 1.7)
        }
    }

    @Test func measuresThatDependOnTheTextGrowToo() {
        #expect(size(Bar(), scale: 1).height == 46 && size(Bar(), scale: 1.5).height == 69 && size(Bar(), scale: 2).height == 92)
    }

    @Test func largerTextWrapsBeforeBeingCut() {
        let text = Text(verbatim: "Un título que no cabe en una línea tan corta").prestoFont(.body).prestoLineLimit(1).frame(width: 120)
        #expect(size(text, scale: 1).height < 20)
        #expect(size(text, scale: 2).height > 80)
    }
}
