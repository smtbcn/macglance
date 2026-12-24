import AppKit
import SwiftUI

/// Menü çubuğunda gösterilen tek ölçü.
struct MenuBarItem: Equatable {
    var symbol: String
    var text: String
    var level: LoadLevel
    var name: String
    var spokenValue: String
}

enum MenuBarFormatter {
    @MainActor
    static func items(settings: Settings, store: MetricsStore) -> [MenuBarItem] {
        var items: [MenuBarItem] = []
        if settings.showCPU {
            let cpu = store.cpu?.total
            items.append(MenuBarItem(
                symbol: "cpu",
                text: cpu.map(Format.menuBarPercent) ?? "%\u{2007}–",
                level: cpu.map(LoadLevel.cpu) ?? .normal,
                name: "İşlemci",
                spokenValue: cpu.map(Format.percent) ?? "ölçülüyor"
            ))
        }
        if settings.showMemory {
            let memory = store.memory
            items.append(MenuBarItem(
                symbol: "memorychip",
                text: memory.map { Format.menuBarPercent($0.fraction * 100) } ?? "%\u{2007}–",
                // Bellek rengi kullanım yüzdesine değil, sistemin bellek baskısına bağlıdır.
                level: memory?.pressure.level ?? .normal,
                name: "Bellek",
                spokenValue: memory.map { "\(Format.percent($0.fraction * 100)), baskı \($0.pressure.label)" } ?? "ölçülüyor"
            ))
        }
        if settings.showDisk {
            let disk = store.systemDiskPercent
            items.append(MenuBarItem(
                symbol: "internaldrive",
                text: disk.map(Format.menuBarPercent) ?? "%\u{2007}–",
                level: disk.map(LoadLevel.disk) ?? .normal,
                name: "Disk",
                spokenValue: disk.map(Format.percent) ?? "ölçülüyor"
            ))
        }
        return items
    }

    /// Tüm öğeleri (simge + metin) tek bir küçük bitmap olarak çizer. Başlık metnine simge eklemek
    /// her güncellemede pahalı bir yeniden çizim yaptığından menü çubuğuna hazır görsel verilir.
    /// Uyarı yoksa görsel "şablon" olur: rengi (açık/koyu menü çubuğu) sistem seçer.
    /// Uyarı varsa renkli çizilir; normal öğeler verilen görünümdeki etiket rengiyle boyanır.
    @MainActor
    static func renderImage(_ items: [MenuBarItem], appearance: NSAppearance, forceColored: Bool = false) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let hasAlert = items.contains { $0.level != .normal }
        let colored = hasAlert || forceColored

        var normalColor = NSColor.black
        if colored {
            appearance.performAsCurrentDrawingAppearance {
                normalColor = NSColor(cgColor: NSColor.labelColor.cgColor) ?? .white
            }
        }
        func color(for level: LoadLevel) -> NSColor {
            guard colored else { return .black }
            switch level {
            case .normal: return normalColor
            case .warning: return .systemOrange
            case .high: return .systemRed
            }
        }

        struct Part {
            var symbol: NSImage?
            var text: NSAttributedString
            var width: CGFloat
        }
        let symbolGap: CGFloat = 3
        let itemGap: CGFloat = 7
        var parts: [Part] = []
        for item in items {
            let tint = color(for: item.level)
            let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
            let symbol = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
            let text = NSAttributedString(string: item.text, attributes: [.font: font, .foregroundColor: tint])
            parts.append(Part(
                symbol: symbol,
                text: text,
                width: (symbol?.size.width ?? 0) + symbolGap + ceil(text.size().width)
            ))
        }
        let height: CGFloat = 18
        let width = ceil(parts.reduce(0) { $0 + $1.width } + itemGap * CGFloat(max(parts.count - 1, 0))) + 2
        let size = NSSize(width: max(width, 1), height: height)

        let scale: CGFloat = 3
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(ceil(size.width * scale)), pixelsHigh: Int(ceil(size.height * scale)),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return NSImage(size: size) }
        // Boyut, grafik bağlamı oluşturulmadan önce atanmalı; yoksa çizim piksel birimine düşer.
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return NSImage(size: size) }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        var x: CGFloat = 1
        for part in parts {
            if let symbol = part.symbol {
                let symbolSize = symbol.size
                symbol.draw(in: NSRect(x: x, y: (height - symbolSize.height) / 2, width: symbolSize.width, height: symbolSize.height))
                x += symbolSize.width
            }
            x += symbolGap
            let textSize = part.text.size()
            part.text.draw(at: NSPoint(x: x, y: (height - textSize.height) / 2))
            x += ceil(textSize.width) + itemGap
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = !colored
        return image
    }

    static func accessibilityLabel(_ items: [MenuBarItem]) -> String {
        if items.isEmpty { return "MacGlance sistem izleyici" }
        return "MacGlance: " + items.map { "\($0.name) \($0.spokenValue)" }.joined(separator: ", ")
    }
}

/// Durum çubuğu öğesi ve tıklayınca açılan popover.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private let store: MetricsStore
    private let settings: Settings
    private let loginItem: LoginItem
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private static let minimumTextUpdateInterval: TimeInterval = 3.5
    private var lastUpdateTime: Double = 0
    private var lastItems: [MenuBarItem]?
    private var lastAppearanceKey: NSAppearance.Name?
    private var appearanceObservation: NSKeyValueObservation?

    /// Popover açılıp kapandığında çağrılır (işlem örneklemesini başlatıp durdurmak için).
    var onVisibilityChange: ((Bool) -> Void)?
    var openActivityMonitor: (() -> Void)?
    var quit: (() -> Void)?

    var button: NSStatusBarButton? { statusItem.button }
    var isPopoverShown: Bool { popover.isShown }

    init(store: MetricsStore, settings: Settings, loginItem: LoginItem) {
        self.store = store
        self.settings = settings
        self.loginItem = loginItem
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
            // Menü çubuğu açık/koyu değişince (ör. duvar kâğıdı) renkli görsel yenilenir.
            appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
            }
        }
        refresh()
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    /// Yeni ölçüm, ayar ya da görünüm değişince düğme görselini günceller; aynıysa dokunmaz.
    func refresh(force: Bool = false) {
        guard let button = statusItem.button else { return }
        let items = MenuBarFormatter.items(settings: settings, store: store)
        let appearanceName = button.effectiveAppearance.name
        let hasAlert = items.contains { $0.level != .normal }
        // Şablon görsel görünümden bağımsızdır; renkli görsel görünüm değişince yeniden çizilmelidir.
        let appearanceKey: NSAppearance.Name? = hasAlert ? appearanceName : nil
        guard force || items != lastItems || appearanceKey != lastAppearanceKey else { return }

        // Düğmeye her görsel atandığında sistem tarafında pahalı bir güncelleme çalışır (boşta CPU'nun
        // çoğu buradan gelir). Yalnız sayı değiştiyse ve yük düzeyi/öğe kümesi aynıysa en fazla ~4 sn'de bir güncellenir.
        let now = monotonicSeconds()
        if !force, let previous = lastItems, appearanceKey == lastAppearanceKey,
           previous.map({ [$0.symbol, "\($0.level.rawValue)"] }) == items.map({ [$0.symbol, "\($0.level.rawValue)"] }),
           now - lastUpdateTime < Self.minimumTextUpdateInterval {
            return
        }
        lastUpdateTime = now
        lastItems = items
        lastAppearanceKey = appearanceKey

        let label = MenuBarFormatter.accessibilityLabel(items)
        if items.isEmpty {
            // Hepsi kapalıysa sade simge.
            let image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: label)
            image?.isTemplate = true
            button.image = image
        } else {
            let image = MenuBarFormatter.renderImage(items, appearance: button.effectiveAppearance)
            image.accessibilityDescription = label
            button.image = image
        }
        button.imagePosition = .imageOnly
        button.title = ""
        button.setAccessibilityLabel(label)
        button.toolTip = label
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        loginItem.refresh()
        let view = PopoverView(
            store: store,
            settings: settings,
            loginItem: loginItem,
            openActivityMonitor: { [weak self] in
                self?.closePopover()
                self?.openActivityMonitor?()
            },
            quit: { [weak self] in self?.quit?() }
        )
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()
        onVisibilityChange?(true)
    }

    func closePopover() {
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        // İçerik atılır: kapalıyken SwiftUI görünümü güncellenmesin, bellek serbest kalsın.
        popover.contentViewController = nil
        onVisibilityChange?(false)
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let monitor = NSMenuItem(title: "Etkinlik Monitörü'nü aç", action: #selector(menuOpenActivityMonitor), keyEquivalent: "")
        monitor.target = self
        menu.addItem(monitor)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Çık", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenActivityMonitor() { openActivityMonitor?() }
    @objc private func menuQuit() { quit?() }
}
