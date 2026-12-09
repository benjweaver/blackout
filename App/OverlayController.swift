import AppKit
import SwiftUI

/// Draws the black that hides the notch, as click-through windows on each targeted screen.
///
/// The bar sits at desktop level, just above the wallpaper and below every app window, as
/// if the wallpaper itself had been edited:
/// - It fills the menu bar's strip. On a normal desktop no app window goes there, so it
///   shows behind the menu bar and the notch disappears. A full-screen app's window covers
///   it, so the app's own top edge (a VM's menu bar, say) stays visible.
///
/// The optional rounded screen corners sit above app windows, the Dock, and full-screen
/// apps (just below the menu bar) like a display bezel, so windows at the screen edges
/// stay cleanly rounded everywhere. Top corners sit below the menu bar on desktops, move
/// to the top edge in full-screen on displays without a notch, and hide automatically
/// during Mission Control. Each corner matches macOS's system window corner curve and radius.
///
/// Mission Control and App Exposé draw a strip of their own over the desktop, so a
/// display with a notch gets a second bar, just below the menu bar's level and above
/// theirs. Nothing else goes there on such a display: full-screen apps sit below the
/// notch, and windows stay out of the strip while the menu bar keeps it.
@MainActor
final class OverlayController {
    fileprivate enum Corner: Hashable, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    private enum Kind: Hashable {
        case bar, corner(Corner), missionControlBar
    }

    private struct Key: Hashable {
        let display: CGDirectDisplayID
        let kind: Kind
    }

    private let skyLight = SkyLight.shared
    private var windows: [Key: NSWindow] = [:]

    func update(enabled: Bool, scope: DisplayScope, roundCorners: Bool) {
        let fullScreenDisplays = roundCorners && enabled ? skyLight.fullScreenDisplays() : []
        var wanted: [Key: NSRect] = [:]
        if enabled {
            let e = Self.cornerExtent
            for screen in NSScreen.screens {
                guard let id = screen.displayID else { continue }
                if scope == .builtInOnly, CGDisplayIsBuiltin(id) == 0 { continue }
                let height = Self.barHeight(for: screen)
                let f = screen.frame
                if height > 0 {
                    let bar = NSRect(x: f.minX, y: f.maxY - height, width: f.width, height: height)
                    wanted[Key(display: id, kind: .bar)] = bar
                    // Without a notch, Mission Control puts the Space names in the strip and
                    // there's nothing to hide. With the menu bar set to auto-hide, windows
                    // may move into the strip, and this bar would cover them.
                    let notch = screen.safeAreaInsets.top
                    if notch > 0, f.maxY - screen.visibleFrame.maxY >= notch {
                        wanted[Key(display: id, kind: .missionControlBar)] = bar
                    }
                }
                // A display without a menu bar still gets corners, at its top edge.
                if roundCorners {
                    let isFullScreen = SkyLight.uuid(of: id).map(fullScreenDisplays.contains) ?? false
                    let topInset = isFullScreen ? screen.safeAreaInsets.top : height
                    wanted[Key(display: id, kind: .corner(.topLeft))] =
                        NSRect(x: f.minX, y: f.maxY - topInset - e, width: e, height: e)
                    wanted[Key(display: id, kind: .corner(.topRight))] =
                        NSRect(x: f.maxX - e, y: f.maxY - topInset - e, width: e, height: e)
                    wanted[Key(display: id, kind: .corner(.bottomLeft))] =
                        NSRect(x: f.minX, y: f.minY, width: e, height: e)
                    wanted[Key(display: id, kind: .corner(.bottomRight))] =
                        NSRect(x: f.maxX - e, y: f.minY, width: e, height: e)
                }
            }
        }

        for key in windows.keys where wanted[key] == nil {
            windows.removeValue(forKey: key)?.orderOut(nil)
        }
        // Every Space switch lands here, so leave windows alone unless their frame changed.
        for (key, frame) in wanted {
            if let window = windows[key] {
                if window.frame != frame { window.setFrame(frame, display: true) }
            } else {
                windows[key] = Self.makeWindow(frame: frame, kind: key.kind)
            }
        }
    }

    /// The full menu bar height (which can exceed the notch's by a point), or
    /// zero when the menu bar is set to auto-hide on a screen without a notch.
    private static func barHeight(for screen: NSScreen) -> CGFloat {
        max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
    }

    /// Standard window corner radius on the running macOS (16 on macOS 26+, 10 on earlier
    /// releases), read from an offscreen titled window so screen corners match macOS windows.
    private static let cornerRadius: CGFloat = {
        let probe = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                             styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: true)
        let selector = NSSelectorFromString("_cornerRadius")
        for candidate in [probe.contentView?.superview, probe].compactMap({ $0 }) where candidate.responds(to: selector) {
            typealias CornerRadiusFn = @convention(c) (AnyObject, Selector) -> CGFloat
            let imp = candidate.method(for: selector)
            let radius = unsafeBitCast(imp, to: CornerRadiusFn.self)(candidate, selector)
            if radius > 0 { return radius }
        }
        return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? 16 : 10
    }()
    /// Apple's `.continuous` squircle starts curving at ~1.5287 * radius, so the window
    /// must extend past `cornerRadius` to include the full lead-in tail without clipping.
    private static let cornerExtent: CGFloat = ceil(cornerRadius * 1.6)

    private static func makeWindow(frame: NSRect, kind: Kind) -> NSWindow {
        let window = OverlayWindow(contentRect: frame, styleMask: .borderless,
                                   backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        // Windows that join all Spaces show in full-screen ones too, so anything above
        // desktop level would cover the top of a full-screen app.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        switch kind {
        case .bar:
            window.contentView = BarView()
        case .corner(let corner):
            // Above windows, Dock, and full-screen apps; below the menu bar and pop-up menus.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            window.contentView = CornerView(corner: corner, radius: cornerRadius)
        case .missionControlBar:
            // Above Mission Control's strip and the Dock it shows, below the menu bar.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
            window.contentView = MissionControlBarView(frame: NSRect(origin: .zero, size: frame.size))
        }
        window.orderFrontRegardless()
        window.setFrame(frame, display: true)
        return window
    }
}

private final class BarView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
    }
}

/// Black over Mission Control's strip, except for its bright glyphs: the + button (add a
/// desktop), which sits in the corner beside the notch and reaches up into the bar when the
/// Spaces are collapsed, and any Space names. A backdrop keyed on brightness passes those
/// and blacks out everything else, so the + floats on black with no ring around it. The
/// rest of the time the bar sits over the desktop-level bar and stays black.
private final class MissionControlBarView: NSView {
    // Glyphs are white. The strip's blur takes the wallpaper's color, which can pass half
    // brightness in one channel (0.86 red on a red wallpaper), so every channel has to be
    // bright, as with the menu bar's key.
    private static let key = BackdropKey(gain: 30, threshold: 0.7, anyChannel: false)
    private var keyLayer: CALayer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        if let layer = Self.key.makeLayer(frame: bounds, name: "BlackoutMissionControlBar") {
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            self.layer?.addSublayer(layer)
            keyLayer = layer
        }
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard keyLayer == nil else { return }
        // Without the private Core Animation classes: black with a round gap for the +.
        // As measured on macOS 27: Mission Control's strip is the notch's height plus
        // 40pt, and centres the button in it, 27pt from the screen's right edge.
        let notch = window?.screen?.safeAreaInsets.top ?? 0
        let centre = NSPoint(x: bounds.maxX - 27, y: bounds.maxY - (notch + 40) / 2)
        let r: CGFloat = 15
        let path = NSBezierPath(rect: bounds)
        path.append(NSBezierPath(ovalIn: NSRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)))
        path.windingRule = .evenOdd
        NSColor.black.setFill()
        path.fill()
    }
}

/// An inverted continuous-curvature corner wedge at one corner of the screen.
private final class CornerView: NSView {
    let corner: OverlayController.Corner
    let radius: CGFloat

    init(corner: OverlayController.Corner, radius: CGFloat) {
        self.corner = corner
        self.radius = radius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let box = max(bounds.width, bounds.height) * 4
        let rect: CGRect = switch corner {
        case .topLeft:     CGRect(x: 0, y: bounds.height - box, width: box, height: box)
        case .topRight:    CGRect(x: bounds.width - box, y: bounds.height - box, width: box, height: box)
        case .bottomLeft:  CGRect(x: 0, y: 0, width: box, height: box)
        case .bottomRight: CGRect(x: bounds.width - box, y: 0, width: box, height: box)
        }
        ctx.addRect(bounds)
        ctx.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath(using: .evenOdd)
    }
}

/// AppKit normally pushes windows out from under the menu bar; this one belongs there.
private final class OverlayWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
