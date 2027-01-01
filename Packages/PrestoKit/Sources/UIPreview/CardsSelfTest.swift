import AppKit
import PrestoUI

/// Lo que cuesta cambiar el tamaño de la ventana con las tarjetas a la vista: imágenes que se piden y vistas que se
/// rehacen. `PRESTO_SELFTEST_ONLY=cards`, con `PRESTO_PREVIEW_ARTWORK=generated`.
@MainActor
enum CardsSelfTest {
    private static var loads: [URL] = []
    private static let counted = ["MediaCardView", "LargeCardView", "AnimatedArtwork"]

    static func run() async {
        print("\nTarjetas al cambiar el tamaño de la ventana:")
        ArtworkPipeline.onLoad = { loads.append($0) }
        defer { ArtworkPipeline.onLoad = nil }
        let original = SelfTest.window.contentLayoutRect.size
        defer { SelfTest.window.setContentSize(original) }
        let height = SelfTest.window.frame.height
        SelfTest.window.setContentSize(CGSize(width: 1326, height: height))
        UIAutomation.select(section: .home)
        await SelfTest.pause(3000)
        await resize(from: 1326, to: 1512, height: height)
        await resize(from: 1512, to: 1000, height: height)
        await resize(from: 1000, to: 1512, height: height)
        for action in ["abrir", "cerrar"] {
            start()
            UIAutomation.toggleQueue()
            await SelfTest.pause(2000)
            report("\(action) la cola a 1512")
        }
    }

    private static func start() {
        loads = []
        BodyCount.reset()
    }

    /// De cuatro en cuatro puntos, como al arrastrar el borde sin prisa.
    private static func resize(from: CGFloat, to: CGFloat, height: CGFloat) async {
        start()
        let steps = Int(abs(to - from) / 4)
        for step in 1...steps {
            SelfTest.window.setContentSize(CGSize(width: from + (to > from ? 4 : -4) * CGFloat(step), height: height))
            SelfTest.window.contentView?.layoutSubtreeIfNeeded()
            await SelfTest.pause(16)
        }
        let during = loads.count
        await SelfTest.pause(2500)
        report("\(Int(from)) → \(Int(to)) (\(steps) pasos; \(during) imágenes antes de parar)")
    }

    private static func report(_ name: String) {
        print("  \(name): \(loads.count) imágenes pedidas, \(Set(loads).count) distintas; " + counted.map { "\($0) \(BodyCount.counts[$0] ?? 0)" }.joined(separator: ", "))
    }
}
