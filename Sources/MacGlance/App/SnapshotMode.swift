import AppKit
import SwiftUI

/// `MacGlance --snapshot <dizin>`: gerçek ölçümlerle popover, masaüstü paneli ve menü çubuğu
/// görüntülerini açık ve koyu temada PNG olarak yazar.
/// Not: sistem malzemeleri (blur) ekran dışında çizilemediği için arka planlar düz renkle taklit edilir.
@MainActor
enum SnapshotMode {
    static func run(directory: String) {
        let outputURL = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)

        // Kullanıcının gerçek tercihlerine dokunmamak için ayrı bir UserDefaults alanı.
        let suiteName = "com.smtbcn.macglance.snapshot"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        let settings = Settings(defaults: defaults)
        settings.showDisk = true
        let store = MetricsStore()
        let loginItem = LoginItem()

        collect(into: store)

        let popover = PopoverView(
            store: store, settings: settings, loginItem: loginItem,
            openActivityMonitor: {}, quit: {}
        )
        let desktop = DesktopPanelView(store: store, settings: settings)

        for (suffix, name) in [("acik", NSAppearance.Name.aqua), ("koyu", NSAppearance.Name.darkAqua)] {
            let appearance = NSAppearance(named: name)!
            let dark = name == .darkAqua
            write(
                popover.background(Color(nsColor: .windowBackgroundColor)),
                appearance: appearance,
                to: outputURL.appendingPathComponent("popover-\(suffix).png")
            )
            // Masaüstü paneli: duvar kâğıdını ve malzemeyi taklit eden düz zemin.
            let wallpaper = dark ? Color(red: 0.16, green: 0.2, blue: 0.27) : Color(red: 0.62, green: 0.72, blue: 0.84)
            let panelFill = dark ? Color(white: 0.12, opacity: 0.82) : Color(white: 0.96, opacity: 0.82)
            write(
                desktop
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(panelFill))
                    .padding(24)
                    .background(wallpaper),
                appearance: appearance,
                to: outputURL.appendingPathComponent("masaustu-\(suffix).png")
            )
            writeMenuBar(
                settings: settings, store: store, appearance: appearance, dark: dark,
                to: outputURL.appendingPathComponent("menubar-\(suffix).png")
            )
        }

        verifyStatusItem(store: store, settings: settings)
        verifyDesktopPanelWindow(store: store, settings: settings)
        print("Anlık görüntüler yazıldı: \(outputURL.path)")
    }

    // MARK: Veri toplama

    private static func collect(into store: MetricsStore) {
        let cpu = CPUSampler(), memory = MemorySampler(), io = DiskIOSampler()
        let volumes = VolumeSampler(), processes = ProcessSampler()
        processes.refreshTopMemory()
        _ = cpu.sample(); _ = io.sample(); _ = processes.sample()
        store.apply(disks: volumes.sample())
        for _ in 0..<12 {
            Thread.sleep(forTimeInterval: 0.5)
            store.apply(SystemReading(cpu: cpu.sample(), memory: memory.read(), io: io.sample()))
        }
        if let reading = processes.sample() { store.apply(processes: reading) }
    }

    // MARK: Çizim

    private static func write<V: View>(_ view: V, appearance: NSAppearance, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        window.orderBack(nil)
        settle()
        hosting.layoutSubtreeIfNeeded()
        savePNG(of: hosting, to: url)
        window.orderOut(nil)
    }

    /// 2x (Retina) çözünürlükte PNG yazar.
    private static func savePNG(of view: NSView, to url: URL) {
        guard let rep = retinaRep(for: view.bounds.size) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }

    private static func retinaRep(for size: NSSize) -> NSBitmapImageRep? {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )
        rep?.size = size
        return rep
    }

    /// Menü çubuğu görselini (düğmeye verilenle aynı çizim işlevi, renkli kip) menü çubuğu zemini üzerine yazar.
    /// Canlı çubukta uyarı yokken görsel şablon olur ve rengi sistem seçer; burada karşılaştırma için renkli çizilir.
    private static func writeMenuBar(settings: Settings, store: MetricsStore, appearance: NSAppearance, dark: Bool, to url: URL) {
        let items = MenuBarFormatter.items(settings: settings, store: store)
        let image = MenuBarFormatter.renderImage(items, appearance: appearance, forceColored: true)
        let canvas = NSSize(width: image.size.width + 24, height: 24)
        guard let rep = retinaRep(for: canvas), let context = NSGraphicsContext(bitmapImageRep: rep) else { return }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.94, alpha: 1)).setFill()
        NSRect(origin: .zero, size: canvas).fill()
        image.draw(in: NSRect(x: 12, y: (canvas.height - image.size.height) / 2, width: image.size.width, height: image.size.height))
        NSGraphicsContext.restoreGraphicsState()

        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }

    private static func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    }

    // MARK: Gerçek pencere denetimi

    /// Durum çubuğu öğesini gerçekten oluşturup penceresinin konumunu yazar.
    private static func verifyStatusItem(store: MetricsStore, settings: Settings) {
        let controller = MenuBarController(store: store, settings: settings, loginItem: LoginItem())
        defer { controller.remove() }
        controller.refresh()
        settle()
        guard let window = controller.button?.window else {
            print("Durum çubuğu öğesi: pencere yok")
            return
        }
        print("Durum çubuğu öğesi: görünür=\(window.isVisible) seviye=\(window.level.rawValue) çerçeve=\(NSStringFromRect(window.frame)) ekran=\(window.screen.map { NSStringFromRect($0.frame) } ?? "yok") görsel=\(controller.button?.image.map { NSStringFromSize($0.size) } ?? "yok") şablon=\(controller.button?.image?.isTemplate ?? false)")

        // Popover'ı gerçekten aç/kapat.
        controller.showPopover()
        settle()
        let shown = controller.isPopoverShown
        let popoverWindow = NSApp.windows.first { String(describing: type(of: $0)).contains("Popover") }
        print("Popover: açık=\(shown) çerçeve=\(popoverWindow.map { NSStringFromRect($0.frame) } ?? "yok")")
        controller.closePopover()
        settle()
        print("Popover kapandıktan sonra: açık=\(controller.isPopoverShown)")
    }

    /// Masaüstü panelini gerçekten açıp pencere özelliklerini yazar (seviye, görünürlük, odak).
    private static func verifyDesktopPanelWindow(store: MetricsStore, settings: Settings) {
        let controller = DesktopPanelController(store: store, settings: settings)
        controller.setVisible(true)
        settle()
        defer { controller.setVisible(false) }
        guard let window = controller.window else {
            print("Masaüstü paneli: pencere oluşmadı")
            return
        }
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        print("Masaüstü paneli: seviye=\(window.level.rawValue) (masaüstü simgeleri=\(iconLevel), normal=0) "
              + "görünür=\(window.isVisible) anahtar=\(window.isKeyWindow) tümSpace=\(window.collectionBehavior.contains(.canJoinAllSpaces)) "
              + "çerçeve=\(NSStringFromRect(window.frame))")
    }
}
