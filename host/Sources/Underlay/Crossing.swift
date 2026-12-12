// Linux on one of the Mac's displays, the others left to macOS (Screens.chosen):
// the pointer goes across the edge they share, as between two displays of
// the Mac's own. The guest's cursor reaching that edge gives the pointer,
// and the keys, back to the app of the Mac's that had them; the Mac's
// cursor coming onto Linux's display takes them for the guest again.
import AppKit

extension App {
    /// After a crossing, one the other way waits this long: a cursor left
    /// at the edge does not go back and forth.
    static let crossingPause: TimeInterval = 0.3

    /// The guest moved its cursor on a scanout: across to the Mac when it
    /// is at an edge a display of the Mac's shares, and nothing is held
    /// down (a drag stays in Linux).
    func cursorMoved(_ slot: Int) {
        guard capture.on, !away, !options.windowed,
              Date().timeIntervalSince(crossed) > App.crossingPause,
              NSEvent.pressedMouseButtons == 0, capture.trackpad?.isPressed != true,
              let w = windows[slot], let screen = w.screen,
              let (p, size) = w.view.overlay.hotSpotPixels() else { return }
        let f = screen.frame
        // In AppKit's screen coordinates, origin bottom left.
        let x = f.minX + p.x / size.width * f.width
        let y = f.maxY - p.y / size.height * f.height
        func meet(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
        for m in Screens.mac().map(\.frame) {
            var to: CGPoint?
            if p.x <= 0, meet(m.maxX, f.minX), y >= m.minY, y < m.maxY {
                to = CGPoint(x: m.maxX - 2, y: y)
            } else if p.x >= size.width - 1, meet(m.minX, f.maxX), y >= m.minY, y < m.maxY {
                to = CGPoint(x: m.minX + 1, y: y)
            } else if p.y <= 0, meet(m.minY, f.maxY), x >= m.minX, x < m.maxX {
                to = CGPoint(x: x, y: m.minY + 1)
            } else if p.y >= size.height - 1, meet(m.maxY, f.minY), x >= m.minX, x < m.maxX {
                to = CGPoint(x: x, y: m.maxY - 2)
            }
            if let to {
                crossToMac(at: to)
                return
            }
        }
    }

    /// The pointer to the Mac, at `point` (AppKit's coordinates), and the
    /// keys to the app that was in front before Linux.
    func crossToMac(at point: CGPoint) {
        crossed = Date()
        NSLog("Underlay: the pointer goes across to the Mac")
        windows.values.forEach { $0.view.input.releaseAll() }
        capture.end(at: globalPoint(point))
        windows.values.forEach { $0.view.overlay.show(false); $0.view.refreshCursor() }
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        if let app = lastMacApp.flatMap({ $0.isTerminated ? nil : $0 }) ?? finder {
            app.activate()
        } else {
            NSApp.deactivate()
        }
    }

    /// The Mac's cursor moved over Linux's display while macOS has the
    /// pointer: coming across from the Mac's display, the guest takes it.
    func hovered(_ slot: Int) {
        guard !capture.on, !away, !options.windowed, !NSApp.isActive, !NSApp.isHidden,
              Date().timeIntervalSince(crossed) > App.crossingPause,
              NSEvent.pressedMouseButtons == 0, !Screens.mac().isEmpty,
              let w = windows[slot] else { return }
        crossed = Date()
        NSLog("Underlay: the pointer comes across to Linux")
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
