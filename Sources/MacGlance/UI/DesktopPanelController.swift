import AppKit
import SwiftUI

/// Odak almayan, sürüklenebilir kenarlıksız panel.
final class DesktopPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // İçerikte düğme yok; sol tıklayıp sürüklemek paneli taşır.
        if event.type == .leftMouseDown {
            performDrag(with: event)
            return
        }
        super.sendEvent(event)
    }
}

/// Masaüstü simgelerinin hemen üstünde, normal pencerelerin altında duran panel.
@MainActor
final class DesktopPanelController {
    private let store: MetricsStore
    private let settings: Settings
    private var panel: DesktopPanel?
    private var hosting: NSHostingView<DesktopPanelView>?
    private var observers: [NSObjectProtocol] = []

    var isVisible: Bool { panel?.isVisible ?? false }
    var window: NSWindow? { panel }

    init(store: MetricsStore, settings: Settings) {
        self.store = store
        self.settings = settings
    }

    func setVisible(_ visible: Bool) {
        if visible { show() } else { hide() }
    }

    private func show() {
        if panel == nil { createPanel() }
        guard let panel else { return }
        updateSize()
        placeInitially()
        panel.orderFrontRegardless()
    }

    private func hide() {
        panel?.orderOut(nil)
        // Görünmezken SwiftUI görünümü ve gözlemciler bırakılır.
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        panel?.contentView = nil
        panel = nil
        hosting = nil
    }

    private func createPanel() {
        let hostingView = NSHostingView(rootView: DesktopPanelView(store: store, settings: settings))
        let size = hostingView.fittingSize

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        hostingView.frame = effect.bounds
        hostingView.autoresizingMask = [.width, .height]
        effect.addSubview(hostingView)

        let panel = DesktopPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = effect
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        // Masaüstü simgelerinin hemen üstü; normal pencereler (seviye 0) bunun üstünde kalır.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.setAccessibilityLabel("MacGlance masaüstü paneli")
        panel.setAccessibilityRole(.group)

        self.panel = panel
        self.hosting = hostingView

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.persistPosition() }
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOnScreen() }
        })
    }

    /// İçerik büyüklüğü değişince sol üst köşe sabit kalacak biçimde yeniden boyutlandırır.
    func updateSize() {
        guard let panel, let hosting else { return }
        let size = hosting.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        var frame = panel.frame
        guard abs(frame.height - size.height) > 0.5 || abs(frame.width - size.width) > 0.5 else { return }
        frame.origin.y += frame.height - size.height
        frame.size = size
        panel.setFrame(frame, display: true)
        // Büyüyen panel alt kenardan taşabilir; görünür alana geri alınır.
        keepOnScreen()
    }

    private func placeInitially() {
        guard let panel else { return }
        if let saved = settings.panelTopLeft {
            panel.setFrameTopLeftPoint(saved)
        } else if let screen = NSScreen.main {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.minX + 24, y: area.maxY - panel.frame.height - 24))
        }
        keepOnScreen()
    }

    private func persistPosition() {
        guard let panel, panel.isVisible else { return }
        settings.panelTopLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    }

    /// Ekran değişti ya da kayıtlı konum artık görünür alanda değilse paneli geri alır.
    func keepOnScreen() {
        guard let panel else { return }
        let frame = panel.frame
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        // En çok kesişen ekranı seç; hiçbiriyle kesişmiyorsa ana ekran.
        let target = screens.max { lhs, rhs in
            area(of: frame.intersection(lhs.visibleFrame)) < area(of: frame.intersection(rhs.visibleFrame))
        } ?? screens[0]
        let visible = target.visibleFrame
        let overlap = area(of: frame.intersection(visible))
        let needsFix = overlap < frame.width * frame.height * 0.999

        if needsFix {
            var origin = frame.origin
            origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
            origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
            panel.setFrameOrigin(origin)
        }
    }

    private func area(of rect: NSRect) -> CGFloat {
        rect.isNull || rect.isEmpty ? 0 : rect.width * rect.height
    }
}
