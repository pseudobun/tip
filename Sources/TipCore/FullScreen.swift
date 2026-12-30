import CoreGraphics

/// Which displays show a full-screen window: a native one (its own Space) or an app's own
/// borderless one. Pure, from what the window server lists.
public enum FullScreen {
    public struct Display {
        public let id: UInt32
        /// Its identifier in the window server's Space list.
        public let uuid: String
        /// Top-left origin, as the window list has it.
        public let frame: CGRect
        public init(id: UInt32, uuid: String, frame: CGRect) { self.id = id; self.uuid = uuid; self.frame = frame }
    }

    public struct Window {
        public let id: UInt32
        public let pid: Int32
        public let layer: Int
        public let frame: CGRect
        public init(id: UInt32, pid: Int32, layer: Int, frame: CGRect) { self.id = id; self.pid = pid; self.layer = layer; self.frame = frame }
    }

    /// A full-screen Space's type (`SLSCopyManagedDisplaySpaces`); a normal desktop is 0.
    static let fullScreenSpace = 4

    /// `windows` front to back, ordinary apps' only. `rounded`: the window has rounded corners, so
    /// it's a maximized one with a title bar, not full screen. Asked only about covering windows.
    public static func displays(_ displays: [Display], spaces: [[String: Any]], windows: [Window], frontmost: Int32?,
                                rounded: (UInt32) -> Bool) -> Set<UInt32> {
        var out = Set<UInt32>()
        var shared = false
        for s in spaces where (s["Current Space"] as? [String: Any])?["type"] as? Int == fullScreenSpace {
            let uuid = s["Display Identifier"] as? String
            if let d = displays.first(where: { $0.uuid == uuid }) { out.insert(d.id) } else { shared = true }
        }
        for d in displays where !out.contains(d.id) && isCovered(d.frame, windows: windows, frontmost: frontmost, rounded: rounded) {
            out.insert(d.id)
        }
        // Displays that share their Spaces have one entry for all ("Main"): the window says which
        // display it's on; when it doesn't (it stops at the notch), they all count.
        return shared && out.isEmpty ? Set(displays.map(\.id)) : out
    }

    /// Above normal windows only the app in use counts: others float see-through overlays there.
    public static func covers(_ w: Window, _ display: CGRect, frontmost: Int32?) -> Bool {
        (w.layer == 0 || w.pid == frontmost) && w.frame.insetBy(dx: -1, dy: -1).contains(display)
    }

    static func isCovered(_ display: CGRect, windows: [Window], frontmost: Int32?, rounded: (UInt32) -> Bool) -> Bool {
        /// Apps with a normal window on the display, in front of what comes next.
        var above = Set<Int32>()
        for w in windows where w.layer >= 0 {
            if covers(w, display, frontmost: frontmost), above.subtracting([w.pid]).isEmpty, !rounded(w.id) { return true }
            // A sliver is a window a tiling manager parked at the display's corner.
            let on = w.frame.intersection(display)
            if w.layer == 0, !on.isNull, on.width >= 40, on.height >= 40 { above.insert(w.pid) }
        }
        return false
    }
}
