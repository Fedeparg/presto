import Metrics
import SwiftUI

/// Ventana auxiliar con las últimas medidas y la memoria. Es del sistema: flota sobre la app y se
/// esconde al cambiar a otra.
public struct DebugPanelScene: Scene {
    static let id = "debug"

    public init() {}

    public var body: some Scene {
        UtilityWindow(L10n.debugPanel.text, id: Self.id) { DebugPanel() }
            .defaultSize(width: 340, height: 360)
            .defaultPosition(.topTrailing)
            // La orden de menú que añade el sistema sale como «Show Window», sin decir cuál: la
            // pone `PrestoCommands`.
            .commandsRemoved()
            // Solo aparece si se pide: ni al arrancar ni porque se quedara abierta la última vez.
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
    }
}

/// Últimas medidas y memoria. Solo trabaja mientras está visible.
struct DebugPanel: View {
    /// Tope de memoria de la app con el proceso de audio incluido.
    static let memoryLimitMB = 150.0

    @State private var samples: [Metrics.Sample] = []
    @State private var failures: [Metrics.Sample] = []
    @State private var memory: MemoryProbe.Reading?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let memory { memoryView(memory) }
            if !failures.isEmpty { failuresView }
            samplesView
        }
        .padding(12)
        .frame(minWidth: 300, minHeight: 240)
        .task {
            while !Task.isCancelled {
                samples = Metrics.recent.suffix(60).reversed()
                failures = Metrics.failures.reversed()
                // Recorre los procesos del sistema: fuera del hilo principal.
                memory = await Task.detached(priority: .utility) { MemoryProbe.read() }.value
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func memoryView(_ memory: MemoryProbe.Reading) -> some View {
        let isOver = memory.totalMB > Self.memoryLimitMB
        return Form {
            LabeledContent(L10n.debugApp.text, value: megabytes(memory.appMB))
            LabeledContent(L10n.debugAudio.text, value: megabytes(memory.audioServiceMB))
            LabeledContent(L10n.debugTotal.text, value: "\(megabytes(memory.totalMB)) / \(Int(Self.memoryLimitMB)) MB")
                .fontWeight(.semibold)
                .foregroundStyle(isOver ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            ProgressView(value: min(memory.totalMB, Self.memoryLimitMB), total: Self.memoryLimitMB)
                .tint(isOver ? .red : .green)
                .accessibilityHidden(true)
        }
        .formStyle(.columns)
        .font(.subheadline.monospacedDigit())
    }

    /// Se pueden seleccionar para copiarlos.
    private var failuresView: some View {
        GroupBox(L10n.debugFailures.text) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(failures) { failure in
                        Text(verbatim: "\(failure.date.formatted(date: .omitted, time: .standard))  \(failure.detail)")
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 96)
            .font(.caption.monospaced())
        }
    }

    private var samplesView: some View {
        Table(samples) {
            TableColumn(L10n.debugSample.text) { sample in
                Text(verbatim: "\(sample.name)  \(sample.detail)").truncationMode(.middle).help(sample.detail)
            }
            TableColumn("ms") { sample in
                Text(verbatim: sample.milliseconds.formatted(.number.precision(.fractionLength(1))))
            }
            .width(56)
            .alignment(.trailing)
        }
        .font(.caption.monospaced())
        .overlay { if samples.isEmpty { Text(verbatim: L10n.debugNoSamples.text).foregroundStyle(.secondary) } }
    }

    private func megabytes(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " MB"
    }
}

/// Botón discreto en la esquina de la barra de herramientas.
struct DebugPanelButton: View {
    /// Escondido, guarda el mismo sitio y no existe para VoiceOver ni para el teclado.
    let isShown: Bool

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if isShown { button } else { Color.clear.frame(width: Self.side, height: Self.side).accessibilityHidden(true) }
    }

    private static let side: CGFloat = 24

    private var button: some View {
        Button { openWindow(id: DebugPanelScene.id) } label: {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.body)
                .foregroundStyle(.tertiary)
                .frame(width: Self.side, height: Self.side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.debugPanel.text)
        .accessibilityLabel(L10n.debugPanel.text)
    }
}
