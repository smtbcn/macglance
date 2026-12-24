import AppKit
import SwiftUI

extension LoadLevel {
    /// Çizim rengi (çubuk, grafik, simge). Metin rengi için kullanılmaz; durum ayrıca yazıyla belirtilir.
    var color: Color {
        switch self {
        case .normal: return .accentColor
        case .warning: return .orange
        case .high: return .red
        }
    }

    var symbolName: String {
        switch self {
        case .normal: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle.fill"
        case .high: return "exclamationmark.octagon.fill"
        }
    }
}

/// Durum rozeti: renkli simge + metin.
struct LevelLabel: View {
    let level: LoadLevel
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: level.symbolName)
                .foregroundStyle(level.color)
        }
        .font(.caption)
        .labelStyle(.titleAndIcon)
    }
}

/// Doluluk çubuğu.
struct UsageBar: View {
    let fraction: Double
    let level: LoadLevel
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(level.color)
                    .frame(width: max(height, geometry.size.width * CGFloat(min(max(fraction, 0), 1))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Son ~60 örneğin mini grafiği (0-100 sabit ölçek). Sağa doğru akar.
struct Sparkline: View {
    let values: [Double]
    var capacity: Int = MetricsStore.historyLength
    var level: LoadLevel = .normal

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let step = width / CGFloat(max(capacity - 1, 1))
            let startX = width - step * CGFloat(max(values.count - 1, 0))
            let points = values.enumerated().map { index, value in
                CGPoint(
                    x: startX + step * CGFloat(index),
                    y: height - height * CGFloat(min(max(value, 0), 100) / 100)
                )
            }
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.quaternary.opacity(0.5))
                if points.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: height))
                        path.closeSubpath()
                    }
                    .fill(level.color.opacity(0.2))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(level.color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .accessibilityElement()
        .accessibilityLabel("İşlemci geçmişi grafiği")
        .accessibilityValue(accessibilityText)
    }

    private var accessibilityText: String {
        guard let last = values.last, let peak = values.max() else { return "Veri yok" }
        return "Son örnek \(Format.percent(last)), en yüksek \(Format.percent(peak)), \(values.count) örnek"
    }
}

/// Uygulama simgeleri (yol başına bir kez yüklenir).
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(forAppAt path: String) -> NSImage {
        if let cached = cache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 16, height: 16)
        cache[path] = image
        return image
    }
}

/// İşlem listesi satırları (uygulamaya göre toplanmış; İşlemci ya da Bellek sıralı).
struct ProcessRows: View {
    let reading: ProcessReading?
    let sort: ProcessSort
    let count: Int

    var body: some View {
        if let reading {
            let rows = Array((sort == .cpu ? reading.byCPU : reading.byMemory).prefix(count))
            VStack(spacing: 4) {
                ForEach(rows) { entry in
                    ProcessRow(entry: entry, sort: sort)
                }
            }
        } else {
            Text("Ölçülüyor…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

struct ProcessRow: View {
    let entry: ProcessEntry
    let sort: ProcessSort

    private var valueText: String {
        sort == .cpu ? Format.percentDecimal(entry.cpu) : Format.bytes(entry.memory, binary: true)
    }

    /// Satırın asıl süreçleri: seçili ölçüte göre en yüksek 3.
    private var tooltip: String {
        let top = entry.members
            .sorted { sort == .cpu ? $0.cpu > $1.cpu : $0.memory > $1.memory }
            .prefix(3)
        let lines = top.map { member in
            "\(member.name)  \(sort == .cpu ? Format.percentDecimal(member.cpu) : Format.bytes(member.memory, binary: true))"
        }
        let header = entry.processCount > 1 ? "\(entry.name) (\(entry.processCount) süreç)" : entry.name
        return ([header] + lines).joined(separator: "\n")
    }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let path = entry.appPath {
                    Image(nsImage: AppIcons.icon(forAppAt: path))
                        .resizable()
                } else {
                    Image(systemName: "gearshape")
                        .resizable()
                        .scaledToFit()
                        .padding(2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
            Text(entry.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if entry.processCount > 1 {
                Text("\(entry.processCount)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 8)
            Text(valueText)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.processCount > 1 ? "\(entry.name), \(entry.processCount) süreç" : entry.name)
        .accessibilityValue(sort == .cpu ? "İşlemci \(valueText)" : "Bellek \(valueText)")
    }
}

/// Toplam okuma/yazma hızı satırı. Dar panelde yalnız ok simgesi ve değer gösterilir.
struct DiskIORow: View {
    let io: DiskIO?
    var compact = false

    var body: some View {
        HStack(spacing: 14) {
            Label {
                Text("\(compact ? "" : "Okuma ")\(io.map { Format.rate($0.readBytesPerSecond) } ?? "–")")
                    .monospacedDigit()
            } icon: {
                Image(systemName: "arrow.down")
            }
            Label {
                Text("\(compact ? "" : "Yazma ")\(io.map { Format.rate($0.writeBytesPerSecond) } ?? "–")")
                    .monospacedDigit()
            } icon: {
                Image(systemName: "arrow.up")
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .lineLimit(1)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk hızı")
        .accessibilityValue(io.map {
            "Okuma \(Format.rate($0.readBytesPerSecond)), yazma \(Format.rate($0.writeBytesPerSecond))"
        } ?? "Ölçülüyor")
    }
}

/// Bellek baskısı satırı.
struct PressureRow: View {
    let memory: MemoryReading

    var body: some View {
        HStack {
            Text("Bellek baskısı")
            Spacer()
            LevelLabel(level: memory.pressure.level, text: memory.pressure.label)
        }
        .font(.callout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bellek baskısı")
        .accessibilityValue(memory.pressure.label)
    }
}
