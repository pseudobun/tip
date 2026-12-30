import CoreGraphics
import Testing
@testable import TipCore

@Suite struct FullScreenTests {
    let left = FullScreen.Display(id: 1, uuid: "A", frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
    let right = FullScreen.Display(id: 2, uuid: "B", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))

    func space(_ uuid: String, _ type: Int) -> [String: Any] { ["Display Identifier": uuid, "Current Space": ["type": type]] }
    func window(_ id: UInt32, pid: Int32 = 10, layer: Int = 0, _ frame: CGRect) -> FullScreen.Window {
        .init(id: id, pid: pid, layer: layer, frame: frame)
    }
    func found(_ spaces: [[String: Any]] = [], _ windows: [FullScreen.Window] = [], frontmost: Int32? = nil,
               rounded: Set<UInt32> = []) -> Set<UInt32> {
        FullScreen.displays([left, right], spaces: spaces, windows: windows, frontmost: frontmost) { rounded.contains($0) }
    }

    @Test func nativeFullScreenIsPerDisplay() {
        #expect(found([space("A", 0), space("B", 0)]) == [])
        #expect(found([space("A", 0), space("B", 4)]) == [2])
        #expect(found([space("A", 4), space("B", 4)]) == [1, 2])
    }

    @Test func sharedSpacesGoByTheWindow() {
        #expect(found([space("Main", 4)], [window(1, right.frame)]) == [2])
        #expect(found([space("Main", 4)]) == [1, 2])
        #expect(found([space("Main", 0)]) == [])
    }

    @Test func aBorderlessWindowCoversItsDisplayOnly() {
        #expect(found([], [window(1, right.frame)]) == [2])
        #expect(found([], [window(1, right.frame.insetBy(dx: 1, dy: 1))]) == [2])
        // A tile, and a window under the menu bar.
        #expect(found([], [window(1, right.frame.insetBy(dx: 8, dy: 8))]) == [])
        #expect(found([], [window(1, CGRect(x: 0, y: 37, width: 1512, height: 945))]) == [])
    }

    @Test func aMaximizedWindowIsNotFullScreen() {
        #expect(found([], [window(1, left.frame)], rounded: [1]) == [])
    }

    @Test func anotherAppsWindowInFrontEndsIt() {
        let film = window(1, left.frame), small = CGRect(x: 100, y: 100, width: 600, height: 400)
        #expect(found([], [window(2, pid: 11, small), film]) == [])
        // The player's own controls, a floating panel, a window on the other display, a parked one.
        #expect(found([], [window(2, small), film]) == [1])
        #expect(found([], [window(2, pid: 11, layer: 3, small), film]) == [1])
        #expect(found([], [window(2, pid: 11, small.offsetBy(dx: 1600, dy: 0)), film]) == [1])
        #expect(found([], [window(2, pid: 11, CGRect(x: 1511, y: 981, width: 600, height: 400)), film]) == [1])
    }

    @Test func aRaisedWindowCountsOnlyForTheAppInUse() {
        let film = window(1, layer: 25, left.frame)
        #expect(found([], [film], frontmost: 10) == [1])
        #expect(found([], [film], frontmost: 11) == [])
        #expect(found([], [window(1, layer: -1, left.frame)], frontmost: 10) == [])
    }
}
