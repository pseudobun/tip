import AppKit
import TipCore

/// Hides a display's bar while a full-screen window is on it, native or an app's own borderless
/// one, and brings it back after.
///
/// Native full screen changes the Space, which macOS announces, and most apps hide the menu bar for
/// their own. For the rest, and for windows that just close, a slow timer looks too.
@MainActor
final class FullScreenWatcher {
    private weak var manager: BarManager?
    private var timer: Timer?
    private var presentation: NSKeyValueObservation?
    private var rechecks: [DispatchWorkItem] = []
    /// Displays whose bar is hidden.
    private(set) var displays: Set<CGDirectDisplayID> = []

    init(manager: BarManager) { self.manager = manager }

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            }
        }
        // Apps hide the menu bar and the Dock for their full screen.
        presentation = NSApp.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshSoon() } }
        }
        poll()
        refresh()
    }

    /// Rarely while no bar is hidden, every second while one is, so it comes back promptly.
    private func poll() {
        timer?.invalidate()
        let every: TimeInterval = displays.isEmpty ? 5 : 1
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        t.tolerance = every * 0.4
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Now, and again once a transition or an app's own resizing settles.
    private func refreshSoon() {
        refresh()
        for work in rechecks { work.cancel() }
        rechecks = [0.3, 0.8, 1.5].map { delay in
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    func refresh() {
        guard let manager else { return }
        let now = Self.current()
        guard now != displays else { return }
        displays = now
        poll()
        manager.fullScreenChanged()
    }

    private static func current() -> Set<CGDirectDisplayID> {
        let displays = NSScreen.screens.compactMap { s -> FullScreen.Display? in
            guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            let uuid = CGDisplayCreateUUIDFromDisplayID(id).flatMap { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String? }
            return .init(id: id, uuid: uuid ?? "", frame: CGDisplayBounds(id))
        }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let me = getpid()
        var windows = list.compactMap { w -> FullScreen.Window? in
            guard let layer = w[kCGWindowLayer as String] as? Int, layer >= 0,
                  let id = w[kCGWindowNumber as String] as? UInt32, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: b as CFDictionary)
            else { return nil }
            return .init(id: id, pid: pid, layer: layer, frame: frame)
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if windows.contains(where: { w in displays.contains { FullScreen.covers(w, $0.frame, frontmost: frontmost) } }) {
            // Only ordinary apps: launchers, screenshot tools and the system put overlays over whole displays.
            var regular: [pid_t: Bool] = [:]
            windows.removeAll { w in
                let ok = regular[w.pid] ?? (NSRunningApplication(processIdentifier: w.pid)?.activationPolicy == .regular)
                regular[w.pid] = ok
                return !ok
            }
        } else {
            windows = []
        }
        return FullScreen.displays(displays, spaces: WindowServer.spaces(), windows: windows, frontmost: frontmost) {
            (WindowServer.cornerRadius($0) ?? 0) > 0
        }
    }
}

/// The two things about Spaces and windows only the private SkyLight framework tells. A symbol
/// macOS drops reads as nothing known.
private enum WindowServer {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias QueryWindows = @convention(c) (Int32, CFArray, UInt32) -> Unmanaged<CFTypeRef>?
    private typealias CopyWindows = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private typealias Advance = @convention(c) (CFTypeRef) -> Bool
    private typealias CornerRadii = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?

    nonisolated(unsafe) private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let connection: Connection? = sym("SLSMainConnectionID")
    private static let copySpaces: CopySpaces? = sym("SLSCopyManagedDisplaySpaces")
    private static let queryWindows: QueryWindows? = sym("SLSWindowQueryWindows")
    private static let copyWindows: CopyWindows? = sym("SLSWindowQueryResultCopyWindows")
    private static let advance: Advance? = sym("SLSWindowIteratorAdvance")
    private static let cornerRadii: CornerRadii? = sym("SLSWindowIteratorGetCornerRadii")

    private static func sym<T>(_ name: String) -> T? {
        guard let handle, let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    /// Each display's Spaces and the one it shows.
    static func spaces() -> [[String: Any]] {
        guard let connection, let copySpaces else { return [] }
        return copySpaces(connection())?.takeRetainedValue() as? [[String: Any]] ?? []
    }

    static func cornerRadius(_ id: UInt32) -> Double? {
        guard let connection, let queryWindows, let copyWindows, let advance, let cornerRadii,
              let query = queryWindows(connection(), [id] as CFArray, 0)?.takeRetainedValue(),
              let iterator = copyWindows(query)?.takeRetainedValue(), advance(iterator),
              let radii = cornerRadii(iterator)?.takeRetainedValue() as? [NSNumber] else { return nil }
        return radii.first?.doubleValue
    }
}
