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
/// stay cleanly rounded everywhere. Top corners live in each Space so they follow the
/// menu bar as it slides (for example in full-screen or auto-hide on displays without a
/// notch) and hide automatically during Mission Control. Each corner matches macOS's
/// system window corner curve and radius.
///
/// Mission Control and App Exposé draw a strip of their own over the desktop, so a
/// display with a notch gets a second bar, just below the menu bar's level and above
/// theirs. Nothing else goes there on such a display: full-screen apps sit below the
/// notch, and windows stay out of the strip while the menu bar keeps it.
@MainActor
final class OverlayController {
    enum Corner: Hashable, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    private enum Kind: Hashable {
        case bar, corner(Corner), missionControlBar
    }

    private struct Key: Hashable {
        let display: CGDirectDisplayID
        let kind: Kind
    }

    private struct DisplaySizeKey: Hashable {
        let display: String
        let width: CGFloat
        let height: CGFloat
    }

    private struct SpaceCornerKey: Hashable {
        let display: CGDirectDisplayID
        let space: UInt64
        let corner: Corner
    }

    private struct SpaceCornerSpec {
        let frame: NSRect
        let travel: CGFloat
        let radius: CGFloat
        let extent: CGFloat
    }

    static let cornerRadiusOverrideKey = "CornerRadius"

    private let skyLight = SkyLight.shared
    private var windows: [Key: NSWindow] = [:]
    private var spaceTopCorners: [SpaceCornerKey: NSWindow] = [:]
    private var menuBarHeights: [DisplaySizeKey: CGFloat] = [:]
    private var menuBarReveal: [UInt64: Double] = [:]
    private var activeDisplays = Set<String>()
    private var lastEnabled = false
    private var lastScope: DisplayScope = .allDisplays
    private var lastCornerStyle: CornerStyle = .all
    private nonisolated(unsafe) var revealCenter: NotificationCenter?
    private nonisolated(unsafe) var revealObserver: NSObjectProtocol?

    init() {
        if let center = skyLight.coordinatedNotificationCenter, let name = skyLight.menuBarRevealNotification {
            revealCenter = center
            revealObserver = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let info = notification.userInfo,
                      let menuSpace = (info["space"] as? NSNumber)?.uint64Value,
                      let reveal = (info["reveal"] as? NSNumber)?.doubleValue else { return }
                MainActor.assumeIsolated { self?.menuBarRevealChanged(menuSpace: menuSpace, reveal: reveal) }
            }
        }
    }

    deinit {
        if let revealObserver {
            revealCenter?.removeObserver(revealObserver)
        }
    }

    func update(enabled: Bool, scope: DisplayScope, cornerStyle: CornerStyle) {
        lastEnabled = enabled
        lastScope = scope
        lastCornerStyle = cornerStyle

        let radius = Self.effectiveCornerRadius()
        let extent = Self.cornerExtent(for: radius)
        let wantsTop = cornerStyle != .off
        let wantsBottom = cornerStyle == .all
        let canManageSpaces = wantsTop && enabled && skyLight.canManageSpaces
        let userSpaces = canManageSpaces ? skyLight.userSpaces() : []
        let fullScreenDisplays = wantsTop && enabled && !canManageSpaces ? skyLight.fullScreenDisplays() : []

        var wanted: [Key: NSRect] = [:]
        var wantedSpaceTop: [SpaceCornerKey: SpaceCornerSpec] = [:]
        var coveredDisplays = Set<String>()

        if enabled {
            for screen in NSScreen.screens {
                guard let id = screen.displayID else { continue }
                if scope == .builtInOnly, CGDisplayIsBuiltin(id) == 0 { continue }
                let f = screen.frame
                let height = Self.barHeight(frame: f, visibleFrame: screen.visibleFrame,
                                            safeAreaTop: screen.safeAreaInsets.top)
                let uuid = SkyLight.uuid(of: id)
                if let uuid { coveredDisplays.insert(uuid) }

                let visibleHeight = f.maxY - screen.visibleFrame.maxY
                let menuBarHeight: CGFloat
                if let uuid {
                    let sizeKey = DisplaySizeKey(display: uuid, width: f.width, height: f.height)
                    if visibleHeight > 0 { menuBarHeights[sizeKey] = visibleHeight }
                    menuBarHeight = max(screen.safeAreaInsets.top,
                                        menuBarHeights[sizeKey] ?? NSApp.mainMenu?.menuBarHeight ?? 0)
                } else {
                    menuBarHeight = max(screen.safeAreaInsets.top, visibleHeight)
                }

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

                if wantsBottom {
                    wanted[Key(display: id, kind: .corner(.bottomLeft))] =
                        Self.bottomCornerFrame(screenFrame: f, corner: .bottomLeft, extent: extent)
                    wanted[Key(display: id, kind: .corner(.bottomRight))] =
                        Self.bottomCornerFrame(screenFrame: f, corner: .bottomRight, extent: extent)
                }

                // A display without a menu bar still gets corners, at its top edge.
                if wantsTop {
                    let spacesForScreen = uuid.map { id in userSpaces.filter { $0.display == id } } ?? []
                    if !spacesForScreen.isEmpty {
                        let travel = Self.topCornerTravel(safeAreaTop: screen.safeAreaInsets.top,
                                                          menuBarHeight: menuBarHeight)
                        for (_, userSpace, _) in spacesForScreen {
                            menuBarReveal[userSpace] = skyLight.menuBarReveal(of: userSpace)
                            for corner in [Corner.topLeft, .topRight] {
                                let frame = Self.topCornerContainerFrame(
                                    screenFrame: f, corner: corner,
                                    safeAreaTop: screen.safeAreaInsets.top,
                                    menuBarHeight: menuBarHeight, extent: extent)
                                wantedSpaceTop[SpaceCornerKey(display: id, space: userSpace, corner: corner)] =
                                    SpaceCornerSpec(frame: frame, travel: travel, radius: radius, extent: extent)
                            }
                        }
                    } else {
                        let isFullScreen = uuid.map(fullScreenDisplays.contains) ?? false
                        let topInset = isFullScreen ? screen.safeAreaInsets.top : height
                        wanted[Key(display: id, kind: .corner(.topLeft))] =
                            NSRect(x: f.minX, y: f.maxY - topInset - extent, width: extent, height: extent)
                        wanted[Key(display: id, kind: .corner(.topRight))] =
                            NSRect(x: f.maxX - extent, y: f.maxY - topInset - extent, width: extent, height: extent)
                    }
                }
            }
        }
        activeDisplays = coveredDisplays

        for key in windows.keys where wanted[key] == nil {
            windows.removeValue(forKey: key)?.orderOut(nil)
        }
        // Every Space switch lands here, so leave windows alone unless their frame or radius changed.
        for (key, frame) in wanted {
            if let window = windows[key] {
                if window.frame != frame { window.setFrame(frame, display: true) }
                if let cornerView = window.contentView as? CornerView, cornerView.radius != radius {
                    cornerView.radius = radius
                    cornerView.needsDisplay = true
                }
            } else {
                windows[key] = Self.makeWindow(frame: frame, kind: key.kind, radius: radius)
            }
        }

        let liveSpaces = Set(wantedSpaceTop.keys.map(\.space))
        menuBarReveal = menuBarReveal.filter { liveSpaces.contains($0.key) }
        for key in spaceTopCorners.keys where wantedSpaceTop[key] == nil {
            if let window = spaceTopCorners.removeValue(forKey: key) {
                window.orderOut(nil)
                window.close()
            }
        }
        for (key, spec) in wantedSpaceTop {
            if let window = spaceTopCorners[key] {
                if window.frame != spec.frame { window.setFrame(spec.frame, display: true) }
                if let slidingView = window.contentView as? SlidingCornerView {
                    slidingView.update(radius: spec.radius, extent: spec.extent, travel: spec.travel)
                }
                if skyLight.spaces(of: window) != [key.space] {
                    skyLight.add(window, to: key.space)
                }
            } else {
                let window = Self.makeSpaceCornerWindow(frame: spec.frame, corner: key.corner,
                                                        radius: spec.radius, extent: spec.extent,
                                                        travel: spec.travel)
                skyLight.add(window, to: key.space)
                spaceTopCorners[key] = window
            }
        }
        applyTopCornerReveal()
    }

    private func menuBarRevealChanged(menuSpace: UInt64, reveal: Double) {
        guard lastEnabled, lastCornerStyle != .off else { return }
        let space = skyLight.parentSpace(of: menuSpace) ?? menuSpace
        menuBarReveal[space] = reveal
        if spaceTopCorners.keys.contains(where: { $0.space == space }) {
            applyTopCornerReveal()
        } else if let display = skyLight.display(of: space), activeDisplays.contains(display) {
            update(enabled: lastEnabled, scope: lastScope, cornerStyle: lastCornerStyle)
        }
    }

    private func applyTopCornerReveal() {
        guard !spaceTopCorners.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (key, window) in spaceTopCorners {
            let reveal = menuBarReveal[key.space] ?? 1
            (window.contentView as? SlidingCornerView)?.setReveal(reveal)
        }
        CATransaction.commit()
        CATransaction.flush()
    }

    /// The full menu bar height (which can exceed the notch's by a point), or
    /// zero when the menu bar is set to auto-hide on a screen without a notch.
    static func barHeight(frame: NSRect, visibleFrame: NSRect, safeAreaTop: CGFloat) -> CGFloat {
        max(safeAreaTop, frame.maxY - visibleFrame.maxY)
    }

    static func topCornerInset(safeAreaTop: CGFloat, menuBarHeight: CGFloat, reveal: Double) -> CGFloat {
        max(safeAreaTop, CGFloat(max(0, min(1, reveal))) * menuBarHeight)
    }

    static func topCornerTravel(safeAreaTop: CGFloat, menuBarHeight: CGFloat) -> CGFloat {
        max(0, menuBarHeight - safeAreaTop)
    }

    static func topCornerContainerFrame(screenFrame: NSRect, corner: Corner,
                                        safeAreaTop: CGFloat, menuBarHeight: CGFloat,
                                        extent: CGFloat) -> NSRect {
        let topMax = max(safeAreaTop, menuBarHeight)
        let travel = topCornerTravel(safeAreaTop: safeAreaTop, menuBarHeight: menuBarHeight)
        let x = corner == .topLeft ? screenFrame.minX : screenFrame.maxX - extent
        return NSRect(x: x, y: screenFrame.maxY - topMax - extent, width: extent, height: travel + extent)
    }

    static func topCornerLayerOffsetY(travel: CGFloat, reveal: Double) -> CGFloat {
        CGFloat(1 - max(0, min(1, reveal))) * travel
    }

    static func bottomCornerFrame(screenFrame: NSRect, corner: Corner, extent: CGFloat) -> NSRect {
        let x = corner == .bottomLeft ? screenFrame.minX : screenFrame.maxX - extent
        return NSRect(x: x, y: screenFrame.minY, width: extent, height: extent)
    }

    /// Standard window corner radius on the running macOS (16 on macOS 26+, 10 on earlier
    /// releases), read from an offscreen titled window so screen corners match macOS windows,
    /// with a `CornerRadius` UserDefaults override for manual tuning.
    static func effectiveCornerRadius(defaults: UserDefaults = .standard) -> CGFloat {
        if defaults.object(forKey: cornerRadiusOverrideKey) != nil {
            let override = defaults.double(forKey: cornerRadiusOverrideKey)
            if override > 0 { return CGFloat(override) }
        }
        return systemWindowCornerRadius
    }

    private static let systemWindowCornerRadius: CGFloat = {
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
    static func cornerExtent(for radius: CGFloat) -> CGFloat {
        ceil(radius * 1.6)
    }

    /// Inverted `.continuous` corner wedge path for even-odd filling inside a `size` box.
    static func cornerPath(corner: Corner, size: CGSize, radius: CGFloat) -> CGPath {
        let box = max(size.width, size.height) * 4
        let rect: CGRect = switch corner {
        case .topLeft:     CGRect(x: 0, y: size.height - box, width: box, height: box)
        case .topRight:    CGRect(x: size.width - box, y: size.height - box, width: box, height: box)
        case .bottomLeft:  CGRect(x: 0, y: 0, width: box, height: box)
        case .bottomRight: CGRect(x: size.width - box, y: 0, width: box, height: box)
        }
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: size))
        path.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath)
        return path
    }

    private static func makeWindow(frame: NSRect, kind: Kind, radius: CGFloat) -> NSWindow {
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
            window.contentView = CornerView(corner: corner, radius: radius)
        case .missionControlBar:
            // Above Mission Control's strip and the Dock it shows, below the menu bar.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
            window.contentView = MissionControlBarView(frame: NSRect(origin: .zero, size: frame.size))
        }
        window.orderFrontRegardless()
        window.setFrame(frame, display: true)
        return window
    }

    private static func makeSpaceCornerWindow(frame: NSRect, corner: Corner,
                                              radius: CGFloat, extent: CGFloat,
                                              travel: CGFloat) -> NSWindow {
        let window = OverlayWindow(contentRect: frame, styleMask: .borderless,
                                   backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.contentView = SlidingCornerView(corner: corner, radius: radius, extent: extent, travel: travel)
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

/// Holds a top `CornerView` and translates its layer vertically as the Space's menu bar reveals.
private final class SlidingCornerView: NSView {
    private let cornerView: CornerView
    private(set) var radius: CGFloat
    private(set) var extent: CGFloat
    private(set) var travel: CGFloat

    init(corner: OverlayController.Corner, radius: CGFloat, extent: CGFloat, travel: CGFloat) {
        self.cornerView = CornerView(corner: corner, radius: radius)
        self.radius = radius
        self.extent = extent
        self.travel = travel
        super.init(frame: NSRect(x: 0, y: 0, width: extent, height: travel + extent))
        wantsLayer = true
        cornerView.wantsLayer = true
        cornerView.frame = NSRect(x: 0, y: 0, width: extent, height: extent)
        addSubview(cornerView)
    }

    required init?(coder: NSCoder) { nil }

    func update(radius: CGFloat, extent: CGFloat, travel: CGFloat) {
        guard self.radius != radius || self.extent != extent || self.travel != travel else { return }
        self.radius = radius
        self.extent = extent
        self.travel = travel
        cornerView.layer?.transform = CATransform3DIdentity
        cornerView.radius = radius
        cornerView.frame = NSRect(x: 0, y: 0, width: extent, height: extent)
        cornerView.needsDisplay = true
    }

    func setReveal(_ reveal: Double) {
        let offsetY = OverlayController.topCornerLayerOffsetY(travel: travel, reveal: reveal)
        cornerView.layer?.transform = CATransform3DMakeTranslation(0, offsetY, 0)
    }
}

/// An inverted continuous-curvature corner wedge at one corner of the screen.
private final class CornerView: NSView {
    let corner: OverlayController.Corner
    var radius: CGFloat

    init(corner: OverlayController.Corner, radius: CGFloat) {
        self.corner = corner
        self.radius = radius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        ctx.addPath(OverlayController.cornerPath(corner: corner, size: bounds.size, radius: radius))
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
