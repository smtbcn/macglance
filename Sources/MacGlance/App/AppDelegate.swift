import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings()
    private let store = MetricsStore()
    private let loginItem = LoginItem()
    private let engine = MetricsEngine()
    private var menuBar: MenuBarController?
    private var desktopPanel: DesktopPanelController?
    private var cancellables = Set<AnyCancellable>()
    private var popoverVisible = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Aynı anda tek örnek: ikincisi sessizce kapanır.
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0 != NSRunningApplication.current }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }
        NSApp.setActivationPolicy(.accessory)

        let menuBar = MenuBarController(store: store, settings: settings, loginItem: loginItem)
        menuBar.openActivityMonitor = { [weak self] in self?.openActivityMonitor() }
        menuBar.quit = { NSApp.terminate(nil) }
        menuBar.onVisibilityChange = { [weak self] visible in
            self?.popoverVisible = visible
            self?.updateProcessSampling()
        }
        self.menuBar = menuBar

        let desktopPanel = DesktopPanelController(store: store, settings: settings)
        self.desktopPanel = desktopPanel

        engine.onSystem = { [weak self] reading in
            guard let self else { return }
            store.apply(reading)
            menuBar.refresh()
        }
        engine.onDisks = { [weak self] disks in
            guard let self else { return }
            store.apply(disks: disks)
            menuBar.refresh()
            // Panel yüksekliği yalnız disk sayısı değişince değişir.
            DispatchQueue.main.async { desktopPanel.updateSize() }
        }
        engine.onProcesses = { [weak self] reading in
            guard let self else { return }
            let firstReading = store.processes == nil
            store.apply(processes: reading)
            if firstReading { DispatchQueue.main.async { desktopPanel.updateSize() } }
        }

        // Ayar değişince menü çubuğu ve masaüstü paneli güncellenir.
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.menuBar?.refresh() }
            .store(in: &cancellables)
        settings.$desktopPanel
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in
                self?.desktopPanel?.setVisible(visible)
                self?.updateProcessSampling()
            }
            .store(in: &cancellables)

        engine.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.stop()
        menuBar?.remove()
    }

    private func updateProcessSampling() {
        let wanted = popoverVisible || settings.desktopPanel
        engine.setProcessesWanted(wanted)
        if !wanted { store.clearProcesses() }
    }

    private func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
