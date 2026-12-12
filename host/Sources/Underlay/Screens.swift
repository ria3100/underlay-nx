// The Mac's displays as the guest's scanouts: 0 is the built-in panel, 1 the
// first external display. A scanout keeps its number while its display is
// away (lid closed, cable out) and is reported to the guest as disconnected.
import AppKit
import CoreGraphics

struct ScreenMode: Equatable {
    var width: Int
    var height: Int
    var hz: Int
    var widthMM: Int
    var heightMM: Int

    var arg: String { "\(width)x\(height)@\(hz)" }
}

enum Screens {
    static let count = 2
    static let builtIn = 0
    static let external = 1
    /// What the built-in panel is assumed to be when it is not online at
    /// launch (lid closed): the 14-inch panel. Corrected when it appears.
    static let builtInFallback = ScreenMode(width: 3024, height: 1964, hz: 120, widthMM: 0, heightMM: 0)
    static let externalFallback = ScreenMode(width: 2560, height: 1440, hz: 120, widthMM: 0, heightMM: 0)

    static func id(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static func mode(_ screen: NSScreen) -> ScreenMode {
        let scale = screen.backingScaleFactor
        let mm = CGDisplayScreenSize(id(screen))
        return ScreenMode(width: Int(screen.frame.width * scale), height: Int(screen.frame.height * scale),
                          hz: max(screen.maximumFramesPerSecond, 60),
                          widthMM: Int(mm.width.rounded()), heightMM: Int(mm.height.rounded()))
    }

    /// The camera housing at the top of a MacBook's panel, in the scanout's
    /// pixels, origin top left: the gap between the two unobscured top
    /// corners, as deep as the safe area's top inset. Nil for a screen
    /// without one.
    static func notch(_ screen: NSScreen) -> (x: Int, width: Int, height: Int)? {
        let top = screen.safeAreaInsets.top
        guard top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            return nil
        }
        // The left area starts at the screen's left edge, so its width is
        // where the notch starts, whatever coordinates the areas are in.
        let scale = screen.backingScaleFactor
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return (Int((left.width * scale).rounded()), Int((width * scale).rounded()), Int((top * scale).rounded()))
    }

    /// The one display Linux takes, by its UUID, the others left to the
    /// Mac; empty for the built-in display and the first external one.
    /// While that display is not attached, Linux takes those.
    static var chosen: String {
        get { UserDefaults.standard.string(forKey: "linuxDisplay") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "linuxDisplay") }
    }

    /// The name of the chosen display, for the settings while it is away.
    static var chosenName: String {
        get { UserDefaults.standard.string(forKey: "linuxDisplayName") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "linuxDisplayName") }
    }

    /// A display's UUID, which stays the same from one connection to the next.
    static func uuid(_ screen: NSScreen) -> String {
        guard let u = CGDisplayCreateUUIDFromDisplayID(id(screen))?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, u) as String
    }

    /// The screen on each scanout now, if any: the displays Linux takes.
    static func current() -> [Int: NSScreen] {
        if !chosen.isEmpty, let s = NSScreen.screens.first(where: { uuid($0) == chosen }) {
            return [CGDisplayIsBuiltin(id(s)) != 0 ? builtIn : external: s]
        }
        return attached()
    }

    /// The Mac's displays Linux does not take.
    static func mac() -> [NSScreen] {
        let linux = Set(current().values.map(id))
        return NSScreen.screens.filter { !linux.contains(id($0)) }
    }

    /// The built-in display and the first external one, if attached.
    private static func attached() -> [Int: NSScreen] {
        var out: [Int: NSScreen] = [:]
        for s in NSScreen.screens {
            let slot = CGDisplayIsBuiltin(id(s)) != 0 ? builtIn : external
            if out[slot] == nil { out[slot] = s }
        }
        return out
    }
}
