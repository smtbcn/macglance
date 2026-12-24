import AppKit
import Foundation

/// Arka plan örnekleme motoru. Ölçümler ana iş parçacığının dışında yapılır, sonuçlar
/// geri çağrılarla ana iş parçacığına bırakılır.
///  - Sistem (CPU, RAM, takas, baskı, G/Ç): 2 sn
///  - Diskler: 30 sn (bağlama/çıkarmada hemen)
///  - İşlemler: yalnız istenirken (panel açıkken), 3 sn
final class MetricsEngine: @unchecked Sendable {
    static let systemInterval: TimeInterval = 2
    static let diskInterval: TimeInterval = 30
    static let processInterval: TimeInterval = 3
    /// `top` her çalışmada ~0,33 sn CPU harcar; bellek değerleri yavaş değiştiği için seyrek çalıştırılır.
    static let topInterval: TimeInterval = 60

    private let systemQueue = DispatchQueue(label: "com.smtbcn.macglance.system", qos: .utility)
    private let diskQueue = DispatchQueue(label: "com.smtbcn.macglance.disk", qos: .utility)
    private let processQueue = DispatchQueue(label: "com.smtbcn.macglance.process", qos: .utility)
    private let topQueue = DispatchQueue(label: "com.smtbcn.macglance.top", qos: .utility)

    private let cpu = CPUSampler()
    private let memory = MemorySampler()
    private let io = DiskIOSampler()
    private let volumes = VolumeSampler()
    private let processes = ProcessSampler()

    private var systemTimer: DispatchSourceTimer?
    private var diskTimer: DispatchSourceTimer?
    private var processTimer: DispatchSourceTimer?
    private var topTimer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []

    /// Geri çağrılar ana iş parçacığında çalışır.
    var onSystem: (@MainActor (SystemReading) -> Void)?
    var onDisks: (@MainActor ([DiskVolume]) -> Void)?
    var onProcesses: (@MainActor (ProcessReading) -> Void)?

    func start() {
        let system = makeTimer(on: systemQueue, interval: Self.systemInterval, leeway: .milliseconds(250)) { [weak self] in
            self?.tickSystem()
        }
        systemTimer = system
        let disk = makeTimer(on: diskQueue, interval: Self.diskInterval, leeway: .seconds(2)) { [weak self] in
            self?.tickDisks()
        }
        diskTimer = disk

        let center = NSWorkspace.shared.notificationCenter
        // Uyku sonrası ilk fark atılır: tick sayaçları ve saat uyku boyunca tutarsız ilerler.
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.resetBaselines()
        })
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.diskQueue.async { self?.tickDisks() }
            })
        }
    }

    func stop() {
        systemTimer?.cancel()
        diskTimer?.cancel()
        processTimer?.cancel()
        systemTimer = nil
        diskTimer = nil
        processTimer = nil
        topTimer = nil
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers = []
    }

    /// İşlem listesi yalnız panel ya da masaüstü paneli görünürken örneklenir.
    func setProcessesWanted(_ wanted: Bool) {
        processQueue.async { [self] in
            if wanted {
                guard processTimer == nil else { return }
                processes.reset()
                _ = processes.sample() // taban çizgisi
                let timer = DispatchSource.makeTimerSource(queue: processQueue)
                // İlk gerçek ölçüm 1 sn sonra, sonra 3 sn aralıkla.
                timer.schedule(deadline: .now() + 1, repeating: Self.processInterval, leeway: .milliseconds(400))
                timer.setEventHandler { [weak self] in self?.tickProcesses() }
                processTimer = timer
                timer.resume()

                // Başka kullanıcıya/root'a ait süreçlerin belleği için ayrı ve seyrek `top`; panel açılınca hemen.
                let top = DispatchSource.makeTimerSource(queue: topQueue)
                top.schedule(deadline: .now(), repeating: Self.topInterval, leeway: .seconds(5))
                top.setEventHandler { [weak self] in self?.processes.refreshTopMemory() }
                topTimer = top
                top.resume()
            } else {
                processTimer?.cancel()
                processTimer = nil
                topTimer?.cancel()
                topTimer = nil
            }
        }
    }

    private func resetBaselines() {
        systemQueue.async { [self] in
            cpu.reset()
            io.reset()
        }
        processQueue.async { [self] in
            processes.reset()
            if processTimer != nil { _ = processes.sample() }
        }
    }

    private func makeTimer(on queue: DispatchQueue, interval: TimeInterval, leeway: DispatchTimeInterval, handler: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval, leeway: leeway)
        timer.setEventHandler(handler: handler)
        timer.resume()
        return timer
    }

    private func tickSystem() {
        let reading = SystemReading(cpu: cpu.sample(), memory: memory.read(), io: io.sample())
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onSystem?(reading) }
        }
    }

    private func tickDisks() {
        let list = volumes.sample()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onDisks?(list) }
        }
    }

    private func tickProcesses() {
        guard let reading = processes.sample() else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onProcesses?(reading) }
        }
    }

    // MARK: - Doğrulama kipleri için eşzamanlı okuma

    /// İki örnek arası `interval` bekleyip tüm ölçümleri tek seferde döndürür.
    static func measureOnce(interval: TimeInterval) -> DumpReport {
        let cpu = CPUSampler(), memory = MemorySampler(), io = DiskIOSampler()
        let volumes = VolumeSampler(), processes = ProcessSampler(listSize: 10, largestCount: 200)
        processes.refreshTopMemory() // ilk çıktıda root süreç belleği hazır olsun
        _ = cpu.sample(); _ = io.sample(); _ = processes.sample()
        Thread.sleep(forTimeInterval: interval)
        let cpuReading = cpu.sample()
        let ioReading = io.sample()
        let processReading = processes.sample()
        return DumpReport(
            intervalSeconds: interval,
            cpu: cpuReading,
            memory: memory.read(),
            io: ioReading,
            disks: volumes.sample(),
            processes: processReading
        )
    }
}

struct DumpReport: Codable {
    var intervalSeconds: Double
    var cpu: CPUReading?
    var memory: MemoryReading?
    var io: DiskIO?
    var disks: [DiskVolume]
    var processes: ProcessReading?
}
