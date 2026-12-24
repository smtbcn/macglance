import SwiftUI

/// Menü çubuğu simgesine tıklayınca açılan panel.
struct PopoverView: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: Settings
    @ObservedObject var loginItem: LoginItem
    var openActivityMonitor: () -> Void
    var quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                cpuSection
                Divider()
                memorySection
                Divider()
                diskSection
                Divider()
                processSection
            }
            .padding(14)

            Divider()
            footer
                .padding(14)
        }
        .frame(width: 330)
        .transaction { $0.animation = nil }
    }

    // MARK: İşlemci

    private var cpuSection: some View {
        let total = store.cpu?.total
        let level = total.map(LoadLevel.cpu) ?? .normal
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("İşlemci").font(.headline)
                Spacer()
                if level != .normal {
                    LevelLabel(level: level, text: level == .high ? "Çok yoğun" : "Yoğun")
                }
                Text(total.map(Format.percent) ?? "–")
                    .font(.title2.weight(.semibold).monospacedDigit())
            }
            Sparkline(values: store.cpuHistory, level: level)
                .frame(height: 32)
            if let cpu = store.cpu {
                Text("Kullanıcı \(Format.percent(cpu.user))  ·  Sistem \(Format.percent(cpu.system))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Bellek

    private var memorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Bellek").font(.headline)
                Spacer()
                if let memory = store.memory {
                    Text(Format.bytesPair(memory.used, memory.total, binary: true))
                        .font(.title3.weight(.semibold).monospacedDigit())
                } else {
                    Text("–").font(.title3)
                }
            }
            if let memory = store.memory {
                UsageBar(fraction: memory.fraction, level: memory.pressure.level)
                    .accessibilityHidden(true)
                PressureRow(memory: memory)
                HStack {
                    Text("Takas")
                    Spacer()
                    Text(memory.swapTotal > 0
                         ? Format.bytesPair(memory.swapUsed, memory.swapTotal, binary: true)
                         : Format.bytes(memory.swapUsed, binary: true))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Takas kullanımı")
                .accessibilityValue(Format.bytes(memory.swapUsed, binary: true))
                Text("Uygulama \(Format.bytes(memory.app, binary: true))  ·  Sabit \(Format.bytes(memory.wired, binary: true))  ·  Sıkıştırılmış \(Format.bytes(memory.compressed, binary: true))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Diskler

    private var diskSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Diskler").font(.headline)
            if store.disks.isEmpty {
                Text("Ölçülüyor…").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.disks) { volume in
                DiskVolumeRow(volume: volume)
            }
            DiskIORow(io: store.io)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: İşlemler

    private var processSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("En çok kullananlar").font(.headline)
                Spacer()
                Picker("Sıralama", selection: $settings.processSort) {
                    ForEach(ProcessSort.allCases) { sort in
                        Text(sort.title).tag(sort)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .accessibilityLabel("İşlem sıralaması")
            }
            ProcessRows(reading: store.processes, sort: settings.processSort, count: 5)
                .frame(minHeight: 5 * 20, alignment: .top)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Alt bölüm

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Masaüstünde göster", isOn: $settings.desktopPanel)
                .toggleStyle(.checkbox)

            VStack(alignment: .leading, spacing: 4) {
                Text("Menü çubuğunda göster")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Toggle("İşlemci", isOn: $settings.showCPU)
                    Toggle("Bellek", isOn: $settings.showMemory)
                    Toggle("Disk", isOn: $settings.showDisk)
                }
                .toggleStyle(.checkbox)
            }

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Oturum açılınca başlat", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.setEnabled($0) }
                ))
                .toggleStyle(.checkbox)
                if let message = loginItem.errorMessage {
                    Label {
                        Text(message).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.caption)
                }
            }

            HStack {
                Button("Etkinlik Monitörü'nü aç", action: openActivityMonitor)
                Spacer()
                Button("Çık", action: quit)
                    .keyboardShortcut("q")
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
    }
}

/// Tek disk birimi: ad, boş/toplam, doluluk çubuğu.
struct DiskVolumeRow: View {
    let volume: DiskVolume
    var compact = false

    var body: some View {
        let percent = volume.fraction * 100
        let level = LoadLevel.disk(percent)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: volume.isRoot ? "internaldrive" : "externaldrive")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(volume.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if level != .normal {
                    Image(systemName: level.symbolName)
                        .foregroundStyle(level.color)
                        .accessibilityHidden(true)
                }
                Text(Format.percent(percent)).monospacedDigit()
            }
            .font(.callout)
            UsageBar(fraction: volume.fraction, level: level, height: 5)
            if !compact {
                Text("\(Format.bytes(volume.available)) boş / \(Format.bytes(volume.total))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(volume.name)
        .accessibilityValue("Yüzde \(Int(percent.rounded())) dolu, \(Format.bytes(volume.available)) boş, toplam \(Format.bytes(volume.total))\(level == .normal ? "" : level == .high ? ", dolmak üzere" : ", az boş alan")")
    }
}
