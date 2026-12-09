import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    @State private var hasNotchedDisplay = Self.detectNotchedDisplay()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            Toggle("Hide the notch", isOn: $settings.isEnabled)
            // An opaque menu bar covers the bar. In Dark Mode Blackout keys it to black from
            // above; in Light Mode its text is dark, and black would hide it.
            if settings.isEnabled && reduceTransparency && colorScheme == .light {
                Label("Reduce transparency is on, so in Light Mode macOS draws a light menu bar over Blackout's bar and the notch stays visible. Use Dark Mode, or turn Reduce transparency off in System Settings → Accessibility → Display.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }

            Picker("Show black bar on", selection: $settings.scope) {
                ForEach(DisplayScope.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!settings.isEnabled)

            Picker("Screen corners", selection: $settings.cornerStyle) {
                ForEach(CornerStyle.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!settings.isEnabled)

            if settings.isEnabled && !BackdropStripController.isSupported
                && (settings.lockScreenStyle == .blackBehindIcons || BackdropStripController.menuBarHasBackground) {
                Label("Blackout's private macOS display interfaces aren't available on this version of macOS, so blacking behind lock-screen or menu-bar-background icons is off.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Lock screen", selection: $settings.lockScreenStyle) {
                    ForEach(LockScreenStyle.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!settings.isEnabled)
            } footer: {
                Text(lockScreenFooter)
                    .foregroundStyle(.secondary)
            }

            Section {
                // A custom binding rather than onChange, so correcting the toggle after a
                // failure doesn't register or unregister again.
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: { setLogin($0) }))
                Toggle("Show icon in menu bar", isOn: $settings.showMenuBarIcon)
            } footer: {
                Text(settings.showMenuBarIcon
                     ? "Blackout runs quietly in the background."
                     : "With the icon hidden, open Blackout from Applications to bring this window back.")
                    .foregroundStyle(.secondary)
            }
            if let loginError {
                Text(loginError).foregroundStyle(.red)
            }
            Section {
                Button("Quit Blackout") { NSApp.terminate(nil) }
            } footer: {
                if let versionText {
                    Text(versionText)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        // Login Items can change in System Settings while this window is closed or behind
        // it, so read them again whenever the window comes forward.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            launchAtLogin = SMAppService.mainApp.status == .enabled
            if launchAtLogin { loginError = nil }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)) { _ in
            reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification)) { _ in
            hasNotchedDisplay = Self.detectNotchedDisplay()
        }
    }

    private var versionText: String? {
        guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else { return nil }
        return "Blackout \(version)"
    }

    private static func detectNotchedDisplay() -> Bool {
        NSScreen.screens.contains { $0.safeAreaInsets.top > 0 }
            || UserDefaults.standard.double(forKey: ScreenLock.testInsetKey) > 0
    }

    private var lockScreenFooter: String {
        let base = switch settings.lockScreenStyle {
        case .blackBehindIcons:
            "Covers the strip beside the notch with black while the screen is locked. Apple's Wi-Fi, battery, and input source icons still show."
        case .shrinkBelowCamera:
            "While the screen is locked, the display switches to the size that ends below the camera. The icons move below the notch."
        case .off:
            "The lock screen looks the way macOS draws it."
        }
        if !hasNotchedDisplay && settings.lockScreenStyle != .off {
            return base + " Applies to displays with a notch (none currently connected)."
        }
        return base
    }

    private func setLogin(_ wanted: Bool) {
        do {
            if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = SMAppService.mainApp.status == .requiresApproval
                ? "Allow Blackout in System Settings → General → Login Items." : nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
