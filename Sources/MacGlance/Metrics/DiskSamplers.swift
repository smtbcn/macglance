import Foundation
import IOKit

/// Görünür birimlerin doluluğu. Ulaşılamayan (takılan) bir birim yalnız kendi iş parçacığını
/// bekletir; çağıran en fazla `timeout` kadar bekler ve eski değeri kullanır.
final class VolumeSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlight = Set<String>()
    private var cache: [String: DiskVolume] = [:]
    private let timeout: TimeInterval

    init(timeout: TimeInterval = 3) {
        self.timeout = timeout
    }

    /// Arka plan kuyruğunda çağrılmalı; ana iş parçacığında çağrılmaz.
    func sample() -> [DiskVolume] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil,
            options: [.skipHiddenVolumes]
        ) ?? []

        var volumes: [DiskVolume] = []
        for url in urls {
            let path = url.path
            if let volume = fetch(url: url, path: path) {
                volumes.append(volume)
            }
        }
        // Önce sistem birimi, sonra ada göre.
        volumes.sort { lhs, rhs in
            if lhs.isRoot != rhs.isRoot { return lhs.isRoot }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        lock.lock()
        let alive = Set(urls.map(\.path))
        cache = cache.filter { alive.contains($0.key) }
        lock.unlock()
        return volumes
    }

    private func fetch(url: URL, path: String) -> DiskVolume? {
        lock.lock()
        if inFlight.contains(path) {
            let stale = cache[path]
            lock.unlock()
            return stale
        }
        inFlight.insert(path)
        lock.unlock()

        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async { [self] in
            let volume = Self.read(url: url, path: path)
            lock.lock()
            if let volume { cache[path] = volume }
            inFlight.remove(path)
            lock.unlock()
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            lock.lock()
            let stale = cache[path]
            lock.unlock()
            return stale
        }
        lock.lock()
        let fresh = cache[path]
        lock.unlock()
        return fresh
    }

    private static func read(url: URL, path: String) -> DiskVolume? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0 else { return nil }

        var available: Int64 = values.volumeAvailableCapacityForImportantUsage ?? 0
        if available <= 0 {
            available = Int64(values.volumeAvailableCapacity ?? 0)
        }
        let name = values.volumeName ?? url.lastPathComponent
        return DiskVolume(
            path: path,
            name: name.isEmpty ? path : name,
            total: UInt64(total),
            available: UInt64(max(0, min(available, Int64(total)))),
            isRoot: path == "/"
        )
    }
}

/// IOBlockStorageDriver istatistiklerinden toplam okuma/yazma hızı.
final class DiskIOSampler {
    private struct Counters {
        var read: UInt64
        var write: UInt64
    }

    private var previous: [UInt64: Counters]?
    private var previousTime: Double = 0

    func reset() {
        previous = nil
    }

    /// İlk çağrıda (taban çizgisi) nil döner.
    func sample() -> DiskIO? {
        let now = monotonicSeconds()
        let current = readCounters()
        defer {
            previous = current
            previousTime = now
        }
        guard let previous else { return nil }
        let elapsed = now - previousTime
        guard elapsed > 0.05 else { return nil }

        var read: UInt64 = 0
        var write: UInt64 = 0
        for (id, counters) in current {
            // Yeni görünen sürücü ya da geri giden sayaç (disk çıkarıldı/yeniden takıldı) 0 sayılır.
            guard let old = previous[id] else { continue }
            if counters.read >= old.read { read += counters.read - old.read }
            if counters.write >= old.write { write += counters.write - old.write }
        }
        return DiskIO(
            readBytesPerSecond: Double(read) / elapsed,
            writeBytesPerSecond: Double(write) / elapsed
        )
    }

    private func readCounters() -> [UInt64: Counters] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else {
            return [:]
        }
        defer { IOObjectRelease(iterator) }

        var result: [UInt64: Counters] = [:]
        var service = IOIteratorNext(iterator)
        while service != 0 {
            var entryID: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS,
               let property = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0),
               let stats = property.takeRetainedValue() as? [String: Any] {
                let read = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                let write = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
                result[entryID] = Counters(read: read, write: write)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return result
    }
}
