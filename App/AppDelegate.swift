import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings()
    private let overlay = OverlayController()
    private let lockScreen = LockScreenController()
    private let backdropStrip = BackdropStripController()
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var window: NSWindow?
    private var subscriptions = Set<AnyCancellable>()
    private var spaceSettleTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "menubar.rectangle",
                                     accessibilityDescription: "Blackout")
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusMenu = buildMenu()
        statusItem = item
        NSApp.mainMenu = Self.makeMainMenu()

        // Values arrive from the publishers before the properties change, so pass them through.
        settings.$isEnabled.combineLatest(settings.$scope, settings.$cornerStyle)
            .sink { [weak self] enabled, scope, cornerStyle in
                self?.statusItem?.button?.alphaValue = enabled ? 1.0 : 0.45
                self?.overlay.update(enabled: enabled, scope: scope, cornerStyle: cornerStyle)
            }
            .store(in: &subscriptions)
        settings.$isEnabled.combineLatest(settings.$lockScreenStyle, settings.$scope, settings.$cornerStyle)
            .sink { [weak self] enabled, style, scope, cornerStyle in
                self?.lockScreen.update(wanted: enabled && style == .shrinkBelowCamera)
                self?.backdropStrip.update(lockScreen: enabled && style == .blackBehindIcons, menuBar: enabled,
                                           allDisplays: scope == .allDisplays,
                                           lockScreenCorners: enabled ? cornerStyle : .off)
            }
            .store(in: &subscriptions)
        lockScreen.onRestore = { [weak self] in self?.refresh() }
        settings.$showMenuBarIcon
            .sink { [weak self] show in self?.statusItem?.isVisible = show }
            .store(in: &subscriptions)

        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh),
            name: NSWorkspace.screensDidWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)

        if !Self.launchedAtLogin { showSettings() }
    }

    /// The settings window appears when a person opens Blackout, never when macOS
    /// starts it at login (the launch event says which).
    private static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?
            .enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Blackout never shows a menu bar of its own, but the main menu's key equivalents
    /// still work, which gives the settings window the standard ⌘W and ⌘Q.
    private static func makeMainMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Blackout", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let mainMenu = NSMenu()
        mainMenu.addItem(appItem)
        return mainMenu
    }

    /// Opening the app again while it runs (Finder, Spotlight) brings the window back,
    /// which is how you reach settings with the menu bar icon hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    @objc private func refresh() {
        overlay.update(enabled: settings.isEnabled, scope: settings.scope, cornerStyle: settings.cornerStyle)
    }

    @objc private func spaceChanged() {
        refresh()
        spaceSettleTask?.cancel()
        spaceSettleTask = Task { @MainActor [weak self] in
            for delay in [0.15, 0.5] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    @objc private func showSettings() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(settings: settings))
            let w = NSWindow(contentViewController: hosting)
            w.title = "Blackout"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        let toggle = NSMenuItem(title: "Hide Notch", action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.tag = 1
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Blackout", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            toggleEnabled()
            return
        }
        statusItem?.menu = statusMenu
        statusItem?.button?.performClick(nil)
    }

    @objc private func toggleEnabled() {
        settings.isEnabled.toggle()
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.item(withTag: 1)?.state = settings.isEnabled ? .on : .off
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
    }
}
