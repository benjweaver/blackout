---
name: verify
description: Build and unit-test Blackout, and list the window behavior that needs a real run. Use before committing a code change, and when asked to verify a change to this project.
---

# Verify Blackout

"Verified" means the Release build succeeds with no compiler warnings, the unit tests
pass, and every behavior the change touches has been seen in a running app. The first
two don't show what appears on screen.

## Build and test

Run from the repository root, one `xcodebuild` at a time.

1. `xcodegen generate`
   The `.xcodeproj` is generated from `project.yml` and ignored by git. Run this after
   adding, removing, or renaming a file, too.
2. `xcodebuild -project Blackout.xcodeproj -scheme Blackout -configuration Release -derivedDataPath build build`
   Proves the app compiles under Swift 6 complete concurrency checking with warnings as
   errors. It signs ad hoc, so no signing identity is needed. A one-line
   `appintentsmetadataprocessor` notice about skipped metadata is not a compiler warning.
3. `xcodebuild -project Blackout.xcodeproj -scheme Blackout -destination 'platform=macOS' -derivedDataPath build test`
   Proves settings and their migrations, bar and corner geometry, display mode
   selection, and the lock screen color key. The tests are hosted in the app, which
   returns early from launch under XCTest, so no bar or menu bar icon appears. Keep that
   early return in `AppDelegate` when changing launch code.

## Checks that need a real run

Do these for whatever the change touches. When the machine has a clean macOS VM, run
them there rather than on the developer's own desktop.

- Window levels: the bar stays behind the menu bar, and corners stay above windows,
  full-screen apps, and the lock screen.
- Full screen in and out, Spaces switches, Mission Control, App Exposé, Show Desktop,
  and Notification Center, with "Show menu bar background" both off and on.
  `Scripts/vm-transitions/run.sh` records these and reports anything but black at the top
  of the screen. Its header says what the VM and its SSH setup must provide.
- Reduce transparency, in Light Mode and Dark Mode.
- Lock and unlock with each lock screen setting. If the change touches display modes,
  check that the previous mode comes back.
- Multiple displays, sleep and wake, and open at login.
- The settings window with VoiceOver, with keyboard navigation alone (including
  Command-W and Command-Q), and in light and dark with text contrast of at least 4.5:1.

A VM display has no notch. Anything about the notch row, or the Mission Control strip
beside it, also needs a notched Mac.

Don't run `Scripts/release.sh` to verify a change: it publishes a release.

## Report

Say which commands ran and whether each passed, how many tests ran, whether the build
had compiler warnings, which real-run checks were done and where (VM or hardware), and
which were not run. A passing build and tests alone is "builds and unit tests pass",
not "verified on screen".
