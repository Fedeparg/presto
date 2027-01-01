import SwiftUI

/// Something VoiceOver, Voice Control and Switch Control can do with an element, by name.
struct NamedAction {
    let name: String
    let run: @MainActor () -> Void

    init(_ name: String, run: @escaping @MainActor () -> Void) {
        self.name = name
        self.run = run
    }
}

extension View {
    /// The same as `accessibilityActions`, in the order they are read, without mounting a button for each one.
    ///
    /// With another app reading the window, those buttons took a third of what opening an album costs: five per row
    /// (`docs/fases/fase-10-accessible-pages.md`). All the actions share one modifier, so having more or fewer does not
    /// make the view a different one.
    func accessibilityActions(_ actions: [NamedAction]) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityAddTraits([]).accessibilityActions(actions)
    }
}

@MainActor extension ModifiedContent where Modifier == AccessibilityAttachmentModifier {
    /// On an element that already says something, still in the same modifier.
    func accessibilityActions(_ actions: [NamedAction]) -> Self {
        // SwiftUI reads them from the last to the first.
        actions.reversed().reduce(self) { element, action in element.accessibilityAction(named: Text(verbatim: action.name)) { action.run() } }
    }
}
