import Darwin
import Foundation

// MARK: - Sorumlu uygulama çözümleme

private typealias ResponsiblePIDFunction = @convention(c) (pid_t) -> pid_t

/// Özel (belgelenmemiş) `responsibility_get_pid_responsible_for_pid`; sistem de aynı bilgiyi kullanır.
/// Bulunamazsa nil kalır ve süreç kendi adıyla gruplanır.
private let responsiblePIDFunction: ResponsiblePIDFunction? = {
    // RTLD_DEFAULT = (void *)-2
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else {
        return nil
    }
    return unsafeBitCast(symbol, to: ResponsiblePIDFunction.self)
}()

/// pid + başlangıç zamanının özeti: pid yeniden kullanımını ayırt eder (String üretmeden).
private struct ProcessKey: Hashable {
    var pid: Int32
    var startHash: UInt64
}

private struct RawProcess {
    var key: ProcessKey
    var cpuSeconds: Double
    var rssBytes: UInt64
    /// `PSSnapshot.bytes` içindeki yol aralığı; String'e yalnız gerektiğinde çevrilir.
    var pathStart: Int
    var pathEnd: Int
    var pid: Int32 { key.pid }
}

/// ps çıktısı ve ayrıştırılmış satırlar.
private struct PSSnapshot {
    var bytes: [UInt8]
    var processes: [RawProcess]

    func path(_ raw: RawProcess) -> String {
        String(decoding: bytes[raw.pathStart..<raw.pathEnd], as: UTF8.self)
    }

    /// Yolun son bileşeni.
    func name(_ raw: RawProcess) -> String {
        var start = raw.pathEnd
        while start > raw.pathStart, bytes[start - 1] != UInt8(ascii: "/") { start -= 1 }
        return String(decoding: bytes[start..<raw.pathEnd], as: UTF8.self)
    }
}

private struct GroupIdentity {
    var id: String
    var name: String
    var appPath: String?
}

/// Süreci uygulamaya eşler. Sonuçlar pid+başlangıç anahtarıyla, paket adları paket yoluyla önbelleğe alınır;
/// her örnekte diskten okuma yapılmaz.
private final class AppResolver {
    private var byProcess: [ProcessKey: GroupIdentity] = [:]
    private var bundleNames: [String: String] = [:]

    func identity(for raw: RawProcess, in snapshot: PSSnapshot, pathOf: (Int32) -> String?) -> GroupIdentity {
        if let cached = byProcess[raw.key] { return cached }

        // Önce sorumlu sürecin uygulaması (Terminal'den başlatılan araç Terminal'e, VM Docker'a gider),
        // yoksa sürecin kendi uygulaması, o da yoksa sürecin kendi adı.
        var candidates: [String] = []
        if let function = responsiblePIDFunction {
            let responsible = function(raw.pid)
            if responsible > 0, responsible != raw.pid,
               let path = pathOf(responsible) ?? Self.processPath(responsible) {
                candidates.append(path)
            }
        }
        let ownPath = snapshot.path(raw)
        candidates.append(ownPath)

        var result: GroupIdentity?
        for path in candidates {
            if let bundle = Self.outermostBundle(in: path) {
                result = GroupIdentity(id: bundle, name: bundleName(at: bundle), appPath: bundle)
                break
            }
        }
        let identity = result ?? {
            let name = Self.systemName(for: snapshot.name(raw))
            return GroupIdentity(id: "proc:" + name, name: name, appPath: nil)
        }()
        byProcess[raw.key] = identity
        return identity
    }

    func prune(keeping keys: Set<ProcessKey>) {
        if byProcess.count > keys.count {
            byProcess = byProcess.filter { keys.contains($0.key) }
        }
    }

    func reset() {
        byProcess = [:]
    }

    /// Yoldaki en dıştaki ".app" paketi.
    private static func outermostBundle(in path: String) -> String? {
        if let range = path.range(of: ".app/") {
            return String(path[..<path.index(before: range.upperBound)])
        }
        return path.hasSuffix(".app") ? path : nil
    }

    private func bundleName(at path: String) -> String {
        if let cached = bundleNames[path] { return cached }
        var name: String?
        if let bundle = Bundle(path: path) {
            for key in ["CFBundleDisplayName", "CFBundleName"] {
                if let value = bundle.object(forInfoDictionaryKey: key) as? String, !value.isEmpty {
                    name = value
                    break
                }
            }
        }
        if name == nil {
            var file = (path as NSString).lastPathComponent
            if file.hasSuffix(".app") { file.removeLast(4) }
            name = file
        }
        let resolved = name ?? path
        bundleNames[path] = resolved
        return resolved
    }

    private static func processPath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Yaygın sistem süreçleri için Türkçe karşılıklar. Emin olunmayan süreç çevrilmez.
    private static func systemName(for name: String) -> String {
        switch name {
        case "WindowServer": return "Ekran çizimi (WindowServer)"
        case "kernel_task": return "Sistem çekirdeği (kernel_task)"
        case "mds", "mds_stores": return "Spotlight dizinleme"
        case "backupd": return "Time Machine"
        default:
            return name.hasPrefix("mdworker") ? "Spotlight dizinleme" : name
        }
    }
}

// MARK: - Örnekleyici

/// /bin/ps çıktısından, uygulamaya göre toplanmış en çok kaynak kullanan işlemler.
/// ps, root işlemlerini de (WindowServer, mds) listeler; libproc ile bunlar okunamaz.
final class ProcessSampler {
    private struct Accumulator {
        var identity: GroupIdentity
        var cpu = 0.0
        var rss: UInt64 = 0
        var indices: [Int] = []
    }

    private var previous: [ProcessKey: Double] = [:]
    private var previousTime: Double?
    private let listSize: Int
    /// Doğrulama (`--dump`) için tek tek süreç listesinin uzunluğu; uygulamada 0 (kapalı).
    private let largestCount: Int
    private let resolver = AppResolver()

    /// Footprint'i büyük (ama RSS'i küçük görünebilen: sanal makine gibi) süreçler.
    private var heavyPIDs = Set<Int32>()
    /// proc_pid_rusage'ın başarısız olduğu (başka kullanıcıya/root'a ait) süreçler; tekrar denenmez.
    private var rusageFailed = Set<ProcessKey>()
    /// Bu süreçler için `top` çıktısından alınan bellek ve onun 256 MB üstü olanları.
    private var resolvedTop: [ProcessKey: UInt64] = [:]
    private var heavyFromTop = Set<Int32>()

    /// `refreshTopMemory` (başka kuyruk) ile `sample` arasında paylaşılan tek durum.
    private let lock = NSLock()
    private var pendingTop: [Int32: UInt64]?
    private var ownTopPID: Int32 = 0
    private var sampleCount = 0
    private var needsFullScan = true
    private static let heavyThreshold: UInt64 = 256 << 20
    private static let fullScanInterval = 10

    init(listSize: Int = 10, largestCount: Int = 0) {
        self.listSize = listSize
        self.largestCount = largestCount
    }

    func reset() {
        previous = [:]
        previousTime = nil
        resolver.reset()
        needsFullScan = true
    }

    /// İlk çağrıda (taban çizgisi) nil döner.
    func sample() -> ProcessReading? {
        let start = monotonicSeconds()
        guard let snapshot = runPS() else { return nil }
        let end = monotonicSeconds()
        let now = (start + end) / 2
        let raws = snapshot.processes
        consumePendingTop(raws)

        var current: [ProcessKey: Double] = [:]
        current.reserveCapacity(raws.count)
        for raw in raws { current[raw.key] = raw.cpuSeconds }
        defer {
            previous = current
            previousTime = now
        }
        guard let previousTime else { return nil }
        let elapsed = now - previousTime
        guard elapsed > 0.05 else { return nil }

        sampleCount += 1
        if sampleCount % Self.fullScanInterval == 0 {
            let alive = Set(current.keys)
            resolver.prune(keeping: alive)
            rusageFailed.formIntersection(alive)
            if resolvedTop.count > alive.count { resolvedTop = resolvedTop.filter { alive.contains($0.key) } }
        }

        // Sorumlu sürecin yolu için pid dizini yalnız önbellek kaçırılınca (yeni süreç) kurulur.
        var pidIndex: [Int32: Int]?
        let pathOf: (Int32) -> String? = { pid in
            if pidIndex == nil {
                var index: [Int32: Int] = [:]
                index.reserveCapacity(raws.count)
                for (position, raw) in raws.enumerated() { index[raw.pid] = position }
                pidIndex = index
            }
            return pidIndex?[pid].map { snapshot.path(raws[$0]) }
        }

        // Süreç bazında CPU farkı, sonra uygulama bazında toplam.
        var cpuByIndex = [Double](repeating: 0, count: raws.count)
        var groups: [String: Accumulator] = [:]
        for (index, raw) in raws.enumerated() {
            var cpu = 0.0
            // Yeni işlem ya da cputime geri gittiyse (pid yeniden kullanıldı) fark 0 sayılır.
            if let old = previous[raw.key], raw.cpuSeconds >= old {
                cpu = (raw.cpuSeconds - old) / elapsed * 100
            }
            cpuByIndex[index] = cpu
            let identity = resolver.identity(for: raw, in: snapshot, pathOf: pathOf)
            groups[identity.id, default: Accumulator(identity: identity)].cpu += cpu
            groups[identity.id]!.rss += raw.rssBytes
            groups[identity.id]!.indices.append(index)
        }

        // Bellek için pahalı olan proc_pid_rusage yalnız adaylara uygulanır; footprint'i büyük
        // süreçler (RSS'i küçük görünen sanal makineler) 10 örnekte bir tam taramayla bulunur.
        var footprints: [Int32: UInt64] = [:]
        let fullScan = needsFullScan || sampleCount % Self.fullScanInterval == 0
        if fullScan {
            needsFullScan = false
            heavyPIDs = []
            for raw in raws where !rusageFailed.contains(raw.key) {
                if let value = Self.footprint(pid: raw.pid) {
                    footprints[raw.pid] = value
                    if value >= Self.heavyThreshold { heavyPIDs.insert(raw.pid) }
                } else {
                    rusageFailed.insert(raw.key)
                }
            }
        }

        /// Bellek: önce rusage footprint'i; başarısızsa (root/başka kullanıcı) `top` değeri, o da yoksa RSS.
        func memoryValue(of raw: RawProcess) -> UInt64 {
            if let value = footprints[raw.pid] { return value }
            if !rusageFailed.contains(raw.key) {
                if let value = Self.footprint(pid: raw.pid) {
                    footprints[raw.pid] = value
                    return value
                }
                rusageFailed.insert(raw.key)
            }
            return resolvedTop[raw.key] ?? raw.rssBytes
        }

        var candidateIDs = Set<String>()
        let all = Array(groups)
        for item in all.sorted(by: { $0.value.cpu > $1.value.cpu }).prefix(listSize) { candidateIDs.insert(item.key) }
        for item in all.sorted(by: { $0.value.rss > $1.value.rss }).prefix(listSize * 2) { candidateIDs.insert(item.key) }
        if !heavyPIDs.isEmpty || !heavyFromTop.isEmpty {
            for item in all where item.value.indices.contains(where: { heavyPIDs.contains(raws[$0].pid) || heavyFromTop.contains(raws[$0].pid) }) {
                candidateIDs.insert(item.key)
            }
        }

        var entries: [ProcessEntry] = []
        entries.reserveCapacity(candidateIDs.count)
        for id in candidateIDs {
            guard let group = groups[id] else { continue }
            var members: [ProcessMember] = []
            members.reserveCapacity(group.indices.count)
            var memory: UInt64 = 0
            for index in group.indices {
                let raw = raws[index]
                let value = memoryValue(of: raw)
                memory += value
                members.append(ProcessMember(pid: raw.pid, name: snapshot.name(raw), cpu: cpuByIndex[index], memory: value))
            }
            members.sort { $0.cpu > $1.cpu }
            entries.append(ProcessEntry(
                id: id,
                name: group.identity.name,
                appPath: group.identity.appPath,
                cpu: group.cpu,
                memory: memory,
                processCount: group.indices.count,
                members: members
            ))
        }
        var largest: [ProcessMember] = []
        if fullScan, largestCount > 0 {
            let ranked = raws.indices
                .map { (index: $0, memory: memoryValue(of: raws[$0])) }
                .sorted { $0.memory > $1.memory }
                .prefix(largestCount)
            largest = ranked.map {
                ProcessMember(pid: raws[$0.index].pid, name: snapshot.name(raws[$0.index]), cpu: cpuByIndex[$0.index], memory: $0.memory)
            }
        }
        return ProcessReading(
            byCPU: Array(entries.sorted { $0.cpu > $1.cpu }.prefix(listSize)),
            byMemory: Array(entries.sorted { $0.memory > $1.memory }.prefix(listSize)),
            largest: largest
        )
    }

    /// Etkinlik Monitörü'nün "Bellek" sütununa yakın değer (ri_phys_footprint).
    private static func footprint(pid: Int32) -> UInt64? {
        var info = rusage_info_current()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0)
            }
        }
        guard result == 0, info.ri_phys_footprint > 0 else { return nil }
        return info.ri_phys_footprint
    }

    // MARK: top ile bellek (rusage'ın okuyamadığı süreçler için)

    /// `top -l 1 -stats pid,mem` çalıştırıp pid -> bellek tablosunu bir sonraki `sample()` için bırakır.
    /// Başka bir kuyruktan, seyrek çağrılır; çağıran bloklanır (ps örneklemesi ayrı kuyrukta sürer).
    /// Takılırsa `timeout` sonunda top sonlandırılır.
    func refreshTopMemory(timeout: TimeInterval = 10) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        process.arguments = ["-l", "1", "-stats", "pid,mem"]
        process.environment = ["LC_ALL": "C", "LANG": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return
        }
        lock.lock()
        ownTopPID = process.processIdentifier
        lock.unlock()

        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        // Boru, waitUntilExit'ten önce okunur.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        lock.lock()
        ownTopPID = 0
        if process.terminationStatus == 0 {
            let table = Self.parseTop(data)
            if !table.isEmpty { pendingTop = table }
        }
        lock.unlock()
    }

    /// Satır: `<pid><ek: * vb.>  <sayı><B|K|M|G|T><+|->`. Üst bilgi satırları pid olmadığı için atlanır.
    static func parseTop(_ data: Data) -> [Int32: UInt64] {
        var table: [Int32: UInt64] = [:]
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(separator: "\n") {
            let tokens = line.split(separator: " ", omittingEmptySubsequences: true)
            guard tokens.count >= 2 else { continue }
            let pidText = tokens[0].prefix { $0.isNumber }
            guard !pidText.isEmpty, let pid = Int32(pidText) else { continue }
            var memoryText = tokens[1]
            while let last = memoryText.last, last == "+" || last == "-" { memoryText.removeLast() }
            guard let unit = memoryText.last else { continue }
            let multiplier: Double
            switch unit {
            case "B": multiplier = 1
            case "K": multiplier = 1024
            case "M": multiplier = 1_048_576
            case "G": multiplier = 1_073_741_824
            case "T": multiplier = 1_099_511_627_776
            default: continue
            }
            guard let number = Double(memoryText.dropLast()) else { continue }
            table[pid] = UInt64(number * multiplier)
        }
        return table
    }

    /// Yeni top sonucunu pid + başlangıç anahtarına bağlar (pid yeniden kullanımına karşı).
    private func consumePendingTop(_ raws: [RawProcess]) {
        lock.lock()
        let pending = pendingTop
        pendingTop = nil
        lock.unlock()
        guard let pending else { return }
        var heavy = Set<Int32>()
        for raw in raws {
            guard let value = pending[raw.pid] else { continue }
            resolvedTop[raw.key] = value
            if value >= Self.heavyThreshold { heavy.insert(raw.pid) }
        }
        heavyFromTop = heavy
    }

    private func runPS() -> PSSnapshot? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,cputime=,rss=,lstart=,comm="]
        process.environment = ["LC_ALL": "C", "LANG": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        // Boru dolup ps'i kilitlemesin diye önce okunur, sonra beklenir.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        // Kendi başlattığımız ps ve top süreçleri listeden çıkarılır (kullanıcının kendi top'u kalır).
        let bytes = [UInt8](data)
        lock.lock()
        let excluded: Set<Int32> = [process.processIdentifier, ownTopPID]
        lock.unlock()
        let processes = Self.parse(bytes: bytes, excluding: excluded)
        return processes.isEmpty ? nil : PSSnapshot(bytes: bytes, processes: processes)
    }

    /// Bayt düzeyinde ayrıştırma (satır başına String üretmez).
    /// Satır: `pid cputime rss <lstart: 5 sözcük> comm` (comm boşluk içerebilir).
    private static func parse(bytes: [UInt8], excluding excluded: Set<Int32>) -> [RawProcess] {
        let space = UInt8(ascii: " ")
        let newline = UInt8(ascii: "\n")
        var result: [RawProcess] = []
        result.reserveCapacity(800)
        let count = bytes.count
        var position = 0

        func skipSpaces() { while position < count, bytes[position] == space { position += 1 } }
        func number() -> UInt64? {
            var value: UInt64 = 0
            var digits = 0
            while position < count, bytes[position] >= 48, bytes[position] <= 57 {
                value = value &* 10 &+ UInt64(bytes[position] &- 48)
                position += 1
                digits += 1
            }
            return digits > 0 ? value : nil
        }
        func skipToken() { while position < count, bytes[position] != space, bytes[position] != newline { position += 1 } }

        while position < count {
            skipSpaces()
            if position < count, bytes[position] == newline { position += 1; continue }
            guard position < count, let pid = number() else {
                while position < count, bytes[position] != newline { position += 1 }
                continue
            }
            // cputime: [d-][h:]m:s.cc
            skipSpaces()
            var total = 0.0, integer = 0.0, fraction = 0.0, scale = 0.1, inFraction = false, days = 0.0
            while position < count, bytes[position] != space, bytes[position] != newline {
                let byte = bytes[position]
                switch byte {
                case 48...57:
                    if inFraction { fraction += Double(byte - 48) * scale; scale /= 10 } else { integer = integer * 10 + Double(byte - 48) }
                case UInt8(ascii: ":"):
                    total = total * 60 + integer; integer = 0
                case UInt8(ascii: "-"):
                    days = integer; integer = 0
                case UInt8(ascii: "."):
                    inFraction = true
                default: break
                }
                position += 1
            }
            let cpuSeconds = days * 86_400 + total * 60 + integer + fraction
            skipSpaces()
            guard let rssKB = number() else { while position < count, bytes[position] != newline { position += 1 }; continue }
            // lstart: 5 sözcük; özeti FNV-1a ile alınır.
            skipSpaces()
            var hash: UInt64 = 0xcbf29ce484222325
            for token in 0..<5 {
                let from = position
                skipToken()
                for index in from..<position { hash = (hash ^ UInt64(bytes[index])) &* 0x100000001b3 }
                if token < 4 { skipSpaces() }
            }
            skipSpaces()
            let pathStart = position
            while position < count, bytes[position] != newline { position += 1 }
            var pathEnd = position
            while pathEnd > pathStart, bytes[pathEnd - 1] == space { pathEnd -= 1 }
            if pathEnd > pathStart, !excluded.contains(Int32(truncatingIfNeeded: pid)), pid != 0 {
                result.append(RawProcess(
                    key: ProcessKey(pid: Int32(truncatingIfNeeded: pid), startHash: hash),
                    cpuSeconds: cpuSeconds,
                    rssBytes: rssKB * 1024,
                    pathStart: pathStart,
                    pathEnd: pathEnd
                ))
            }
        }
        return result
    }
}
