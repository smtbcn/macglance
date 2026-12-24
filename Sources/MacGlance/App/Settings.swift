import Combine
import Foundation
import ServiceManagement

enum ProcessSort: String, CaseIterable, Identifiable {
    case cpu
    case memory

    var id: String { rawValue }
    var title: String { self == .cpu ? "İşlemci" : "Bellek" }
}

/// Kullanıcı tercihleri; UserDefaults'a yazılır.
@MainActor
final class Settings: ObservableObject {
    private enum Key {
        static let showCPU = "macglance.menubar.cpu"
        static let showMemory = "macglance.menubar.memory"
        static let showDisk = "macglance.menubar.disk"
        static let desktopPanel = "macglance.desktop.enabled"
        static let processSort = "macglance.processes.sort"
        static let panelTopLeft = "macglance.desktop.topleft"
    }

    private let defaults: UserDefaults

    @Published var showCPU: Bool { didSet { defaults.set(showCPU, forKey: Key.showCPU) } }
    @Published var showMemory: Bool { didSet { defaults.set(showMemory, forKey: Key.showMemory) } }
    @Published var showDisk: Bool { didSet { defaults.set(showDisk, forKey: Key.showDisk) } }
    @Published var desktopPanel: Bool { didSet { defaults.set(desktopPanel, forKey: Key.desktopPanel) } }
    @Published var processSort: ProcessSort { didSet { defaults.set(processSort.rawValue, forKey: Key.processSort) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showCPU = defaults.object(forKey: Key.showCPU) as? Bool ?? true
        showMemory = defaults.object(forKey: Key.showMemory) as? Bool ?? true
        showDisk = defaults.object(forKey: Key.showDisk) as? Bool ?? false
        desktopPanel = defaults.object(forKey: Key.desktopPanel) as? Bool ?? false
        processSort = ProcessSort(rawValue: defaults.string(forKey: Key.processSort) ?? "") ?? .cpu
    }

    /// Masaüstü panelinin son konumu (sol üst köşe). Panel boyutu değişse de sol üst sabit kalır.
    var panelTopLeft: CGPoint? {
        get {
            guard let text = defaults.string(forKey: Key.panelTopLeft) else { return nil }
            return NSPointFromString(text)
        }
        set {
            if let newValue {
                defaults.set(NSStringFromPoint(newValue), forKey: Key.panelTopLeft)
            } else {
                defaults.removeObject(forKey: Key.panelTopLeft)
            }
        }
    }
}

/// "Oturum açılınca başlat" (SMAppService). Varsayılan kapalı; hata kullanıcıya gösterilir.
@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var errorMessage: String?

    init() {
        refresh()
    }

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled || status == .requiresApproval
        if status == .requiresApproval {
            errorMessage = "Onay bekliyor: Sistem Ayarları > Genel > Oturum Açma Öğeleri bölümünden izin verin."
        } else if status == .enabled {
            errorMessage = nil
        }
    }

    func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = "Oturum açılışı ayarlanamadı: \(error.localizedDescription)"
        }
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled || status == .requiresApproval
        if errorMessage == nil, status == .requiresApproval {
            errorMessage = "Onay bekliyor: Sistem Ayarları > Genel > Oturum Açma Öğeleri bölümünden izin verin."
        }
    }
}
