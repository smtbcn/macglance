import Darwin
import Foundation

/// Etkinlik Monitörü ile aynı bellek hesabı, bellek baskısı ve takas.
final class MemorySampler {
    private let host: mach_port_t = mach_host_self()
    private let pageSize: UInt64
    private let totalMemory: UInt64

    init() {
        var size: vm_size_t = 0
        // Çekirdeğin sayfa boyutu (Apple Silicon'da 16 KB); vm_stat da bunu kullanır.
        host_page_size(host, &size)
        pageSize = size > 0 ? UInt64(size) : UInt64(vm_kernel_page_size)
        totalMemory = ProcessInfo.processInfo.physicalMemory
    }

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    func read() -> MemoryReading? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        // Uygulama belleği = dahili sayfalar - temizlenebilir sayfalar.
        let app = (internalPages > purgeable ? internalPages - purgeable : 0) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize

        let swap = readSwap()
        let level: Int32 = sysctlValue("kern.memorystatus_vm_pressure_level") ?? 1

        return MemoryReading(
            used: min(app + wired + compressed, totalMemory),
            total: totalMemory,
            app: app,
            wired: wired,
            compressed: compressed,
            pressure: MemoryPressure(sysctlLevel: level),
            swapUsed: swap?.used ?? 0,
            swapTotal: swap?.total ?? 0
        )
    }

    private func readSwap() -> (used: UInt64, total: UInt64)? {
        guard let usage: xsw_usage = sysctlValue("vm.swapusage") else { return nil }
        return (usage.xsu_used, usage.xsu_total)
    }
}

/// Sabit boyutlu bir sysctl değerini okur.
func sysctlValue<T>(_ name: String) -> T? {
    var size = MemoryLayout<T>.size
    let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
    defer { value.deallocate() }
    guard sysctlbyname(name, value, &size, nil, 0) == 0, size == MemoryLayout<T>.size else { return nil }
    return value.pointee
}
