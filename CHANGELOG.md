# Changelog

All notable changes are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). Each release's notes on GitHub come
from its section below.

## [Unreleased]

## [1.3.0] - 2026-12-08

### Added

- Rounded screen corners on the lock screen, matching the screen corners setting
  and fading out with the lock-screen strip on unlock.
- A "Screen corners" picker in Settings with **All four**, **Top only**, and
  **Off** options (existing "Round the screen corners" settings are migrated
  automatically).
- Option-clicking the menu bar icon toggles Blackout on or off, and the icon
  dims while paused.
- The app version now appears in the Settings footer, along with notes when
  private macOS display interfaces are unavailable or no notched display is
  connected.
- A unit test suite (`BlackoutTests`) covering settings migration, corner and
  menu bar geometry, backdrop keying, and lock-screen mode selection.

### Changed

- Screen corners now match macOS's standard window corner radius instead of a
  hardcoded curve (and can be overridden via the `CornerRadius` user default).
- Top screen corners now live per-Space and slide smoothly with the menu bar
  during full-screen reveals, auto-hide, and Space switches.

### Fixed

- Eliminated colored wallpaper bleeding around the battery and status icons on
  the lock screen by penalizing chroma in the lock-screen key and covering the
  right bezel edge solidly.
- Keyed cached menu bar heights by display resolution so changing display
  scaling does not reuse a stale height in full-screen Spaces.

## [1.2.1] - 2026-11-29

### Fixed

- Rounded screen corners now sit above app windows, the Dock, and
  full-screen apps with Apple's continuous corner curve, instead of hiding
  behind windows at desktop level. On displays without a notch, the top
  corners move to the top edge in full-screen Spaces, and all four corners
  hide during Mission Control.

### Changed

- Renamed "Round the desktop corners" to "Round the screen corners" in the
  settings window.

## [1.2.0] - 2026-10-16

### Added

- The notch stays hidden when macOS draws its own menu bar background, with
  "Show menu bar background" on (System Settings → Menu Bar) or Reduce
  transparency on in Dark Mode. Blackout turns that background black from
  above and keeps Apple's white menu bar text and icons. It follows the menu
  bar as it slides with Spaces, full-screen apps, and Mission Control, and
  hides with it in full screen. Colored menu bar icons show black, apart from
  the camera and microphone indicators. On a wallpaper light enough that macOS
  draws a light menu bar with dark text, the menu bar is left as is. This uses
  private macOS interfaces and turns itself off if they're missing.

- The notch is hidden on the lock screen, in one of two ways, chosen in a new
  "Lock screen" setting:
  - **Black behind the icons** (the default): while the screen is locked, the
    strip beside the notch turns black, and Apple's Wi-Fi, battery, and input
    source icons still show in it, as they do in the menu bar. Blackout draws
    only black, keyed around the icons, from a private window layer that sits
    above the lock screen. It uses private macOS interfaces and turns itself off
    if they're missing.
  - **Shrink below the camera**: Blackout switches each display with a notch to
    its mode that ends below the camera, so the strip is unlit, then restores the
    original mode on unlock. The mode is set for Blackout only, so macOS restores
    it if Blackout quits.

  Neither applies to the login window at boot or the FileVault unlock screen,
  since Blackout isn't running then. "Leave as is" turns both off.

### Changed

- In Mission Control on a display with a notch, the add-a-desktop button now
  shows on black instead of in a round gap in the bar.

## [1.1.1] - 2026-10-02

### Changed

- Signed with a Developer ID and notarized by Apple, so macOS opens Blackout
  without a warning, from Homebrew or the zip, and the cask no longer has to
  clear the download's quarantine flag.

## [1.1.0] - 2026-10-02

### Added

- The notch stays hidden in Mission Control and App Exposé. Both draw a strip
  of their own over the menu bar, so on a display with a notch Blackout now
  keeps a second black bar above it, with a gap for Mission Control's + button.
  Displays without a notch keep Mission Control's strip as it is, since it shows
  the Space names there.

## [1.0.2] - 2026-10-01

### Fixed

- Blackout's bar no longer covers the top of full-screen apps on displays
  without a notch, such as external monitors. A full-screen virtual machine's
  menu bar, for example, was hidden behind it.

## [1.0.1] - 2026-09-29

### Added

- A Quit button in the settings window, and ⌘W and ⌘Q, which matter when the
  menu bar icon is hidden.
- With Reduce transparency on, macOS draws an opaque menu bar over Blackout's
  bar. The settings window now says so instead of leaving the notch visible
  without explanation.

### Fixed

- Rounded corners fit native macOS windows with no sliver of wallpaper, and
  they appear on displays without a menu bar too.
- Open at login shows its real status and keeps its error messages.
- The app icon is clean at small sizes.

## [1.0.0] - 2026-09-29

### Added

- Hides the MacBook notch by blacking out the menu bar, on the MacBook display
  only or on all displays.
- Rounded desktop corners at the top and bottom, on by default.
- Open at login, and an option to hide the menu bar icon.
