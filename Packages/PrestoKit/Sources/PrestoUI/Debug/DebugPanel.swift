import Metrics
import SwiftUI

/// Últimas medidas y memoria. Solo trabaja mientras está visible.
struct DebugPanel: View {
    let root: RootModel

    /// Tope de memoria de la app con el proceso de audio incluido.
    static let memoryLimitMB = 150.0

    @State private var samples: [Metrics.Sample] = []
    @State private var memory: MemoryProbe.Reading?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: L10n.debugPanel.text).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { root.isDebugPanelVisible = false } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain)
            }
            if let memory { memoryView(memory) }
            Divider()
            samplesView
        }
        .padding(12)
        .frame(width: 340)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        .task {
            while !Task.isCancelled {
                samples = Metrics.recent.suffix(60).reversed()
                // Recorre los procesos del sistema: fuera del hilo principal.
                memory = await Task.detached(priority: .utility) { MemoryProbe.read() }.value
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func memoryView(_ memory: MemoryProbe.Reading) -> some View {
        let isOver = memory.totalMB > Self.memoryLimitMB
        return VStack(alignment: .leading, spacing: 4) {
            line(L10n.debugApp.text, megabytes(memory.appMB))
            line(L10n.debugAudio.text, megabytes(memory.audioServiceMB))
            line(L10n.debugTotal.text, "\(megabytes(memory.totalMB)) / \(Int(Self.memoryLimitMB)) MB")
                .fontWeight(.semibold)
                .foregroundStyle(isOver ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(isOver ? .red : .green).frame(width: proxy.size.width * min(1, memory.totalMB / Self.memoryLimitMB))
                }
            }
            .frame(height: 4)
        }
        .font(.system(size: 11).monospacedDigit())
    }

    private var samplesView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                if samples.isEmpty { Text(verbatim: L10n.debugNoSamples.text).foregroundStyle(.secondary) }
                ForEach(samples) { sample in
                    HStack(spacing: 6) {
                        Text(verbatim: sample.name).fontWeight(.medium).fixedSize()
                        Text(verbatim: sample.detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(verbatim: sample.milliseconds.formatted(.number.precision(.fractionLength(1))) + " ms").fixedSize()
                    }
                }
            }
        }
        .frame(height: 220)
        .font(.system(size: 10.5, design: .monospaced))
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: name)
            Spacer()
            Text(verbatim: value)
        }
    }

    private func megabytes(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " MB"
    }
}

/// Botón discreto en la esquina de la barra de herramientas.
struct DebugPanelButton: View {
    let root: RootModel

    var body: some View {
        Button { root.isDebugPanelVisible.toggle() } label: {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 13))
                .foregroundStyle(root.isDebugPanelVisible ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.debugPanel.text)
        .accessibilityLabel(L10n.debugPanel.text)
    }
}
