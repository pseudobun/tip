import AppKit

/// Keeps top bars clickable over an auto-hidden system menu bar, and out of its way while it shows.
///
/// macOS keeps an invisible menu bar window (MenuBarAgent, layer 25) over the top strip of the
/// built-in display even while the menu bar is hidden, and it takes every click there. So a top bar
/// sits above the menu bar's level, and drops below it only while the menu bar actually shows on
/// that display. The check runs only while the pointer is near a top edge (and shortly after).
@MainActor
final class MenuBarWatcher {
    static let above = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
    static let below = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)

    private weak var manager: BarManager?
    private var monitors: [Any] = []
    private var timer: Timer?
    /// Ticks since the pointer left the top edge; polling stops after `linger`.
    private var away = 0
    private let linger = 30
    private let edge: CGFloat = 60

    init(manager: BarManager) { self.manager = manager }

    func start() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return e
        }) { monitors.append(l) }
        refresh()
    }

    private func pointerMoved() {
        guard nearTop(), timer == nil else { return }
        away = 0
        refresh()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        refresh()
        away = nearTop() ? 0 : away + 1
        if away > linger {
            timer?.invalidate()
            timer = nil
        }
    }

    private func nearTop() -> Bool {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.contains { $0.frame.contains(p) && p.y >= $0.frame.maxY - edge }
    }

    /// Puts every bar on the level that fits the menu bar's state on its display.
    func refresh() {
        guard let manager else { return }
        let top = manager.store.config.bar.position != "bottom"
        let shown = top ? menuBarShown() : []
        for (id, bar) in manager.bars {
            let level = top && !shown.contains(id) ? Self.above : Self.below
            if bar.panel.level != level { bar.panel.level = level }
        }
    }

    /// Displays whose system menu bar is on screen now (revealed, or not set to hide).
    private func menuBarShown() -> Set<CGDirectDisplayID> {
        guard let manager,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        var rects: [CGRect] = []
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == menuLevel,
                  let owner = w[kCGWindowOwnerName as String] as? String,
                  owner == "Window Server" || owner == "MenuBarAgent",
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary)
            else { continue }
            rects.append(r)
        }
        var out: Set<CGDirectDisplayID> = []
        for id in manager.bars.keys {
            let d = CGDisplayBounds(id)
            if rects.contains(where: { $0.intersection(d).height >= 2 }) { out.insert(id) }
        }
        return out
    }
}
