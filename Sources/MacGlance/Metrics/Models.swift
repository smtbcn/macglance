import Foundation

// Ölçüm sonuçlarını taşıyan değer tipleri. Hepsi Codable: --dump çıktısı doğrudan bunlardan üretilir.

/// İşlemci kullanımı, yüzde (0-100). Tüm çekirdeklerin toplamı üzerinden.
struct CPUReading: Codable, Equatable {
    var total: Double
    var user: Double
    var system: Double
}

enum MemoryPressure: String, Codable {
    case normal
    case warning
    case critical

    init(sysctlLevel: Int32) {
        switch sysctlLevel {
        case 4: self = .critical
        case 2: self = .warning
        default: self = .normal
        }
    }

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Uyarı"
        case .critical: return "Yüksek"
        }
    }

    var level: LoadLevel {
        switch self {
        case .normal: return .normal
        case .warning: return .warning
        case .critical: return .high
        }
    }
}

struct MemoryReading: Codable, Equatable {
    /// Etkinlik Monitörü'ndeki "Kullanılan Bellek": uygulama + sabit + sıkıştırılmış.
    var used: UInt64
    var total: UInt64
    var app: UInt64
    var wired: UInt64
    var compressed: UInt64
    var pressure: MemoryPressure
    var swapUsed: UInt64
    var swapTotal: UInt64

    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

struct DiskVolume: Codable, Equatable, Identifiable {
    var id: String { path }
    var path: String
    var name: String
    var total: UInt64
    var available: UInt64
    var isRoot: Bool

    var used: UInt64 { total > available ? total - available : 0 }
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

struct DiskIO: Codable, Equatable {
    var readBytesPerSecond: Double
    var writeBytesPerSecond: Double
}

/// Bir uygulamaya (ya da adı kendi adı olan tek bir sürece) ait alt süreç.
struct ProcessMember: Codable, Equatable {
    var pid: Int32
    var name: String
    var cpu: Double
    var memory: UInt64
}

/// Sorumlu uygulamaya göre toplanmış satır. İşlemci tek çekirdek = %100 (Etkinlik Monitörü gibi);
/// değerler üyelerin toplamıdır.
struct ProcessEntry: Codable, Equatable, Identifiable {
    /// Uygulama paketinin yolu ya da "proc:<ad>".
    var id: String
    var name: String
    /// Uygulama simgesi için en dıştaki .app paketi; yoksa nil.
    var appPath: String?
    var cpu: Double
    var memory: UInt64
    var processCount: Int
    /// İşlemci kullanımına göre azalan sırada.
    var members: [ProcessMember]
}

struct ProcessReading: Codable, Equatable {
    var byCPU: [ProcessEntry]
    var byMemory: [ProcessEntry]
    /// Belleğe göre en büyük tek tek süreçler (gruplanmamış). Yalnız tam tarama yapılan örneklerde dolu;
    /// doğrulama (`--dump`) içindir.
    var largest: [ProcessMember] = []
}

/// Her 2 sn'lik turda üretilen sistem ölçümü. CPU ve G/Ç ilk turda (fark yok) nil olur.
struct SystemReading {
    var cpu: CPUReading?
    var memory: MemoryReading?
    var io: DiskIO?
}

/// Yük düzeyi: renk ve metin birlikte kullanılır (yalnız renge güvenilmez).
enum LoadLevel: Int, Comparable {
    case normal = 0
    case warning = 1
    case high = 2

    static func < (lhs: LoadLevel, rhs: LoadLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    static func cpu(_ percent: Double) -> LoadLevel {
        percent >= 90 ? .high : (percent >= 70 ? .warning : .normal)
    }

    static func disk(_ percent: Double) -> LoadLevel {
        percent >= 95 ? .high : (percent >= 85 ? .warning : .normal)
    }
}

/// Monotonik saat (uykuda ilerlemez); hız hesapları bununla yapılır.
func monotonicSeconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
}
