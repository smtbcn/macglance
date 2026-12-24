import SwiftUI

/// Masaüstü paneli içeriği: CPU, RAM, diskler ve ilk 3 işlem. Etkileşimli öğe yok (sürüklenebilir).
struct DesktopPanelView: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: Settings

    static let width: CGFloat = 250

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            cpuBlock
            memoryBlock
            diskBlock
            processBlock
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .transaction { $0.animation = nil }
    }

    private var cpuBlock: some View {
        let total = store.cpu?.total
        let level = total.map(LoadLevel.cpu) ?? .normal
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("İşlemci").font(.subheadline.weight(.semibold))
                Spacer()
                if level != .normal {
                    Image(systemName: level.symbolName).foregroundStyle(level.color).accessibilityHidden(true)
                }
                Text(total.map(Format.percent) ?? "–")
                    .font(.title3.weight(.semibold).monospacedDigit())
            }
            Sparkline(values: store.cpuHistory, level: level)
                .frame(height: 30)
        }
        .accessibilityElement(children: .contain)
    }

    private var memoryBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Bellek").font(.subheadline.weight(.semibold))
                Spacer()
                Text(store.memory.map { Format.bytesPair($0.used, $0.total, binary: true) } ?? "–")
                    .font(.callout.monospacedDigit())
            }
            if let memory = store.memory {
                UsageBar(fraction: memory.fraction, level: memory.pressure.level, height: 5)
                HStack {
                    Text("Baskı")
                    Spacer()
                    LevelLabel(level: memory.pressure.level, text: memory.pressure.label)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Bellek baskısı")
                .accessibilityValue(memory.pressure.label)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var diskBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Diskler").font(.subheadline.weight(.semibold))
            ForEach(store.disks) { volume in
                DiskVolumeRow(volume: volume, compact: true)
            }
            DiskIORow(io: store.io, compact: true)
        }
        .accessibilityElement(children: .contain)
    }

    private var processBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(settings.processSort == .cpu ? "En çok işlemci kullanan" : "En çok bellek kullanan")
                .font(.subheadline.weight(.semibold))
            ProcessRows(reading: store.processes, sort: settings.processSort, count: 3)
                .frame(minHeight: 3 * 20, alignment: .top)
        }
        .accessibilityElement(children: .contain)
    }
}
