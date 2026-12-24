import Darwin
import Foundation

/// host_processor_info tick farklarından toplam CPU kullanımı.
/// Tek bir seri kuyrukta kullanılır; iç durumu kilitlemez.
final class CPUSampler {
    private let host: mach_port_t = mach_host_self()
    /// Çekirdek başına önceki tick'ler: [user, system, idle, nice].
    private var previous: [[UInt32]]?

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    /// Uyku sonrası gibi durumlarda bir sonraki örneği taban çizgisi yapar (fark atılır).
    func reset() {
        previous = nil
    }

    /// İlk çağrıda (taban çizgisi) nil döner.
    func sample() -> CPUReading? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            // Çekirdeğin ayırdığı diziyi geri ver; aksi halde her örnekte bellek sızar.
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), size)
        }

        let stride = Int(CPU_STATE_MAX)
        var current: [[UInt32]] = []
        current.reserveCapacity(Int(cpuCount))
        for core in 0..<Int(cpuCount) {
            let base = core * stride
            current.append([
                UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            ])
        }
        defer { previous = current }

        guard let previous, previous.count == current.count else { return nil }

        var user: UInt64 = 0, system: UInt64 = 0, idle: UInt64 = 0, nice: UInt64 = 0
        for core in 0..<current.count {
            // Sayaçlar 32 bit; taşmaya karşı her çekirdekte sarmalı çıkarma.
            user += UInt64(current[core][0] &- previous[core][0])
            system += UInt64(current[core][1] &- previous[core][1])
            idle += UInt64(current[core][2] &- previous[core][2])
            nice += UInt64(current[core][3] &- previous[core][3])
        }
        let total = user + system + idle + nice
        guard total > 0 else { return nil }
        let scale = 100.0 / Double(total)
        return CPUReading(
            total: Double(user + system + nice) * scale,
            user: Double(user + nice) * scale,
            system: Double(system) * scale
        )
    }
}
