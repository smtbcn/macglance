import Combine
import Foundation

/// Arayüzün okuduğu en güncel değerler ve son ~60 örneklik geçmiş.
@MainActor
final class MetricsStore: ObservableObject {
    static let historyLength = 60

    @Published private(set) var cpu: CPUReading?
    @Published private(set) var memory: MemoryReading?
    @Published private(set) var io: DiskIO?
    @Published private(set) var disks: [DiskVolume] = []
    @Published private(set) var processes: ProcessReading?
    @Published private(set) var cpuHistory: [Double] = []

    func apply(_ reading: SystemReading) {
        // nil (taban çizgisi ya da uyku sonrası atılan fark) eski değeri bozmaz.
        if let cpu = reading.cpu {
            self.cpu = cpu
            cpuHistory.append(cpu.total)
            if cpuHistory.count > Self.historyLength {
                cpuHistory.removeFirst(cpuHistory.count - Self.historyLength)
            }
        }
        if let memory = reading.memory { self.memory = memory }
        if let io = reading.io { self.io = io }
    }

    func apply(disks: [DiskVolume]) {
        if self.disks != disks { self.disks = disks }
    }

    func apply(processes: ProcessReading) {
        self.processes = processes
    }

    func clearProcesses() {
        if processes != nil { processes = nil }
    }

    /// Sistem biriminin doluluk yüzdesi (menü çubuğundaki "Disk").
    var systemDiskPercent: Double? {
        guard let volume = disks.first(where: \.isRoot) ?? disks.first else { return nil }
        return volume.fraction * 100
    }

    /// Anlık görüntü ve test için doğrudan doldurma.
    func seed(cpuHistory: [Double]) {
        self.cpuHistory = cpuHistory
    }
}
