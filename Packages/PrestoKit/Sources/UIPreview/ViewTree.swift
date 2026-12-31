import AppKit

extension NSView {
    /// Ella y sus descendientes de ese tipo, en el orden de la jerarquía.
    func descendants<View>(of type: View.Type) -> [View] {
        ((self as? View).map { [$0] } ?? []) + subviews.flatMap { $0.descendants(of: type) }
    }
}
