import XCTest
@testable import Blackout

final class BlackoutTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "dev.benjweaver.BlackoutTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - Settings & Migration

    @MainActor
    func testSettingsDefaultsAndPersistence() {
        let settings = Settings(defaults: defaults)
        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(settings.scope, .allDisplays)
        XCTAssertEqual(settings.cornerStyle, .all)
        XCTAssertTrue(settings.showMenuBarIcon)
        XCTAssertEqual(settings.lockScreenStyle, .blackBehindIcons)

        settings.isEnabled = false
        settings.scope = .builtInOnly
        settings.cornerStyle = .topOnly
        settings.showMenuBarIcon = false
        settings.lockScreenStyle = .shrinkBelowCamera

        let reloaded = Settings(defaults: defaults)
        XCTAssertFalse(reloaded.isEnabled)
        XCTAssertEqual(reloaded.scope, .builtInOnly)
        XCTAssertEqual(reloaded.cornerStyle, .topOnly)
        XCTAssertFalse(reloaded.showMenuBarIcon)
        XCTAssertEqual(reloaded.lockScreenStyle, .shrinkBelowCamera)
    }

    @MainActor
    func testLegacyRoundCornersMigration() {
        defaults.set(false, forKey: "roundCorners")
        XCTAssertEqual(Settings(defaults: defaults).cornerStyle, .off)

        defaults.set(true, forKey: "roundCorners")
        XCTAssertEqual(Settings(defaults: defaults).cornerStyle, .all)

        defaults.set(false, forKey: "roundCorners")
        defaults.set(CornerStyle.topOnly.rawValue, forKey: "cornerStyle")
        XCTAssertEqual(Settings(defaults: defaults).cornerStyle, .topOnly)
    }

    @MainActor
    func testLegacyLockScreenMigration() {
        defaults.set(false, forKey: "hideNotchOnLockScreen")
        XCTAssertEqual(Settings(defaults: defaults).lockScreenStyle, .off)

        defaults.set(true, forKey: "hideNotchOnLockScreen")
        XCTAssertEqual(Settings(defaults: defaults).lockScreenStyle, .blackBehindIcons)

        defaults.set(false, forKey: "hideNotchOnLockScreen")
        defaults.set(LockScreenStyle.shrinkBelowCamera.rawValue, forKey: "lockScreenStyle")
        XCTAssertEqual(Settings(defaults: defaults).lockScreenStyle, .shrinkBelowCamera)
    }

    // MARK: - OverlayController Geometry

    @MainActor
    func testBarHeight() {
        let notchedScreen = NSRect(x: 0, y: 0, width: 1728, height: 1117)
        let notchedVisible = NSRect(x: 0, y: 0, width: 1728, height: 1080)
        XCTAssertEqual(
            OverlayController.barHeight(frame: notchedScreen, visibleFrame: notchedVisible, safeAreaTop: 37),
            37
        )

        let tallerMenuBarVisible = NSRect(x: 0, y: 0, width: 1728, height: 1079)
        XCTAssertEqual(
            OverlayController.barHeight(frame: notchedScreen, visibleFrame: tallerMenuBarVisible, safeAreaTop: 37),
            38
        )

        let externalScreen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        XCTAssertEqual(
            OverlayController.barHeight(frame: externalScreen, visibleFrame: externalScreen, safeAreaTop: 0),
            0
        )
    }

    @MainActor
    func testTopCornerInsetAndSlidingGeometry() {
        XCTAssertEqual(OverlayController.topCornerInset(safeAreaTop: 0, menuBarHeight: 30, reveal: 1), 30)
        XCTAssertEqual(OverlayController.topCornerInset(safeAreaTop: 0, menuBarHeight: 30, reveal: 0), 0)
        XCTAssertEqual(OverlayController.topCornerInset(safeAreaTop: 0, menuBarHeight: 30, reveal: 0.5), 15)
        XCTAssertEqual(OverlayController.topCornerInset(safeAreaTop: 0, menuBarHeight: 30, reveal: -0.5), 0)
        XCTAssertEqual(OverlayController.topCornerInset(safeAreaTop: 0, menuBarHeight: 30, reveal: 1.5), 30)
        XCTAssertEqual(OverlayController.topCornerInset(safeAreaTop: 38, menuBarHeight: 39, reveal: 0), 38)
        XCTAssertEqual(OverlayController.topCornerInset(safeAreaTop: 38, menuBarHeight: 39, reveal: 1), 39)

        let screenFrame = NSRect(x: 100, y: 50, width: 2056, height: 1329)
        let extent: CGFloat = 26
        let travel = OverlayController.topCornerTravel(safeAreaTop: 0, menuBarHeight: 30)
        XCTAssertEqual(travel, 30)

        let leftContainer = OverlayController.topCornerContainerFrame(
            screenFrame: screenFrame, corner: .topLeft, safeAreaTop: 0, menuBarHeight: 30, extent: extent)
        XCTAssertEqual(leftContainer, NSRect(x: 100, y: 1379 - 30 - 26, width: 26, height: 56))

        let rightContainer = OverlayController.topCornerContainerFrame(
            screenFrame: screenFrame, corner: .topRight, safeAreaTop: 0, menuBarHeight: 30, extent: extent)
        XCTAssertEqual(rightContainer, NSRect(x: 2156 - 26, y: 1379 - 30 - 26, width: 26, height: 56))

        // At reveal == 1, the corner view's top edge sits at screenFrame.maxY - menuBarHeight.
        let revealedTop = leftContainer.minY + OverlayController.topCornerLayerOffsetY(travel: travel, reveal: 1) + extent
        XCTAssertEqual(revealedTop, screenFrame.maxY - 30)

        // At reveal == 0, the corner view's top edge sits at screenFrame.maxY - safeAreaTop.
        let hiddenTop = leftContainer.minY + OverlayController.topCornerLayerOffsetY(travel: travel, reveal: 0) + extent
        XCTAssertEqual(hiddenTop, screenFrame.maxY)
    }

    @MainActor
    func testBottomCornerFrameAndRadiusOverride() {
        let screenFrame = NSRect(x: 100, y: 50, width: 2056, height: 1329)
        XCTAssertEqual(
            OverlayController.bottomCornerFrame(screenFrame: screenFrame, corner: .bottomLeft, extent: 26),
            NSRect(x: 100, y: 50, width: 26, height: 26)
        )
        XCTAssertEqual(
            OverlayController.bottomCornerFrame(screenFrame: screenFrame, corner: .bottomRight, extent: 26),
            NSRect(x: 2156 - 26, y: 50, width: 26, height: 26)
        )

        let systemRadius = OverlayController.effectiveCornerRadius(defaults: defaults)
        XCTAssertGreaterThan(systemRadius, 0)

        defaults.set(22.0, forKey: OverlayController.cornerRadiusOverrideKey)
        XCTAssertEqual(OverlayController.effectiveCornerRadius(defaults: defaults), 22)

        defaults.set(0.0, forKey: OverlayController.cornerRadiusOverrideKey)
        XCTAssertEqual(OverlayController.effectiveCornerRadius(defaults: defaults), systemRadius)
    }

    // MARK: - LockScreenController Mode Selection

    @MainActor
    func testSelectNoNotchModeIndex() {
        let current = LockScreenController.DisplayModeDescriptor(
            width: 1728, height: 1117, pixelWidth: 3456, refreshRate: 120, isUsableForDesktopGUI: true)
        let candidates = [
            // Wrong width
            LockScreenController.DisplayModeDescriptor(
                width: 1512, height: 1080, pixelWidth: 3024, refreshRate: 120, isUsableForDesktopGUI: true),
            // Wrong pixel width
            LockScreenController.DisplayModeDescriptor(
                width: 1728, height: 1080, pixelWidth: 1728, refreshRate: 120, isUsableForDesktopGUI: true),
            // Not usable for desktop GUI
            LockScreenController.DisplayModeDescriptor(
                width: 1728, height: 1080, pixelWidth: 3456, refreshRate: 120, isUsableForDesktopGUI: false),
            // Out of height difference range (too small difference)
            LockScreenController.DisplayModeDescriptor(
                width: 1728, height: 1110, pixelWidth: 3456, refreshRate: 120, isUsableForDesktopGUI: true),
            // Valid match, slower refresh rate (index 4)
            LockScreenController.DisplayModeDescriptor(
                width: 1728, height: 1080, pixelWidth: 3456, refreshRate: 60, isUsableForDesktopGUI: true),
            // Valid match, matching refresh rate (index 5)
            LockScreenController.DisplayModeDescriptor(
                width: 1728, height: 1080, pixelWidth: 3456, refreshRate: 120, isUsableForDesktopGUI: true),
            // Shorter valid match (index 6)
            LockScreenController.DisplayModeDescriptor(
                width: 1728, height: 1070, pixelWidth: 3456, refreshRate: 120, isUsableForDesktopGUI: true),
        ]

        XCTAssertEqual(
            LockScreenController.selectNoNotchModeIndex(current: current, candidates: candidates, inset: 37),
            5
        )
        XCTAssertNil(
            LockScreenController.selectNoNotchModeIndex(
                current: current, candidates: Array(candidates.prefix(4)), inset: 37)
        )
    }

    // MARK: - BackdropKey Chroma Rejection

    func testLockScreenBackdropKeyRejectsBlueWallpapersAndPassesWhiteGlyphs() {
        let key = BackdropKey(gain: 30, threshold: 0.48, anyChannel: false, chromaPenalty: 1.8)

        // Colored / sky-blue / dark / mid-tone backgrounds become solid black (alpha == 1).
        let rejectedBackgrounds: [(Double, Double, Double)] = [
            (0.05, 0.05, 0.05), // dark
            (0.25, 0.45, 0.78), // medium blue
            (0.35, 0.58, 0.85), // Tahoe sky blue
            (0.45, 0.68, 0.92), // bright sky blue
            (0.58, 0.76, 0.95), // pale sky blue
            (0.76, 0.87, 0.98), // icy blue
            (0.30, 0.85, 1.00), // cyan
            (0.90, 0.15, 0.10), // red
            (1.00, 0.85, 0.10), // yellow
            (0.46, 0.49, 0.53), // clouds
        ]
        for (r, g, b) in rejectedBackgrounds {
            XCTAssertEqual(key.evaluateAlpha(r: r, g: g, b: b), 1.0, accuracy: 0.001,
                           "Expected solid black for (\(r), \(g), \(b))")
        }

        // White glyphs (composited at 50%/85% over dark and 85% over blue skies) pass through (alpha == 0).
        func over(_ alpha: Double, _ bg: (Double, Double, Double)) -> (Double, Double, Double) {
            (alpha + (1 - alpha) * bg.0, alpha + (1 - alpha) * bg.1, alpha + (1 - alpha) * bg.2)
        }
        let passedGlyphs: [(Double, Double, Double)] = [
            over(0.50, (0.05, 0.05, 0.05)),
            over(0.85, (0.05, 0.05, 0.05)),
            over(0.85, (0.25, 0.45, 0.78)),
            over(0.85, (0.45, 0.68, 0.92)),
            over(0.85, (0.76, 0.87, 0.98)),
        ]
        for (r, g, b) in passedGlyphs {
            XCTAssertEqual(key.evaluateAlpha(r: r, g: g, b: b), 0.0, accuracy: 0.001,
                           "Expected glyph transparency for (\(r), \(g), \(b))")
        }

        // Zero chromaPenalty produces the exact diagonal matrix with zero off-diagonal entries.
        let plain = BackdropKey(gain: 40, threshold: 0.7, anyChannel: false)
        XCTAssertEqual(plain.thresholdMatrixValues(), [
            40, 0, 0, 0, -28,
            0, 40, 0, 0, -28,
            0, 0, 40, 0, -28,
            0, 0, 0, 1, 0,
        ])
    }

    @MainActor
    func testLockScreenCornerFrames() {
        let screen = CGRect(x: 100, y: 50, width: 2056, height: 1329)
        let extent: CGFloat = 26

        // Notched display with lock strip active: top corners sit below the notch strip.
        let notchedAll = BackdropStripController.lockScreenCornerFrames(
            screenFrame: screen, inset: 38, hasLockStrip: true, style: .all, extent: extent)
        XCTAssertEqual(notchedAll.count, 4)
        XCTAssertEqual(notchedAll[.topLeft], CGRect(x: 100, y: 1379 - 38 - 26, width: 26, height: 26))
        XCTAssertEqual(notchedAll[.topRight], CGRect(x: 2156 - 26, y: 1379 - 38 - 26, width: 26, height: 26))
        XCTAssertEqual(notchedAll[.bottomLeft], CGRect(x: 100, y: 50, width: 26, height: 26))
        XCTAssertEqual(notchedAll[.bottomRight], CGRect(x: 2156 - 26, y: 50, width: 26, height: 26))

        // Top-only omits bottom corners.
        let notchedTop = BackdropStripController.lockScreenCornerFrames(
            screenFrame: screen, inset: 38, hasLockStrip: true, style: .topOnly, extent: extent)
        XCTAssertEqual(notchedTop.count, 2)
        XCTAssertNotNil(notchedTop[.topLeft])
        XCTAssertNotNil(notchedTop[.topRight])
        XCTAssertNil(notchedTop[.bottomLeft])
        XCTAssertNil(notchedTop[.bottomRight])

        // Notched display without lock strip (e.g. shrinkBelowCamera or lock screen off): top at screen edge.
        let noStripAll = BackdropStripController.lockScreenCornerFrames(
            screenFrame: screen, inset: 38, hasLockStrip: false, style: .all, extent: extent)
        XCTAssertEqual(noStripAll[.topLeft], CGRect(x: 100, y: 1379 - 26, width: 26, height: 26))
        XCTAssertEqual(noStripAll[.topRight], CGRect(x: 2156 - 26, y: 1379 - 26, width: 26, height: 26))

        // Non-notched display: top at screen edge, bottom at minY.
        let externalAll = BackdropStripController.lockScreenCornerFrames(
            screenFrame: screen, inset: 0, hasLockStrip: false, style: .all, extent: extent)
        XCTAssertEqual(externalAll[.topLeft], CGRect(x: 100, y: 1379 - 26, width: 26, height: 26))
        XCTAssertEqual(externalAll[.bottomRight], CGRect(x: 2156 - 26, y: 50, width: 26, height: 26))

        // Off produces no corners.
        XCTAssertTrue(BackdropStripController.lockScreenCornerFrames(
            screenFrame: screen, inset: 38, hasLockStrip: true, style: .off, extent: extent).isEmpty)
    }
}
