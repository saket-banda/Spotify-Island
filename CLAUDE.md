# Project: personal Spotify companion for macOS

A personal menu bar app for the owner's own MacBook: a now-playing pill at the notch,
a full-screen "art mode" with a Liquid Glass clock and word-by-word synced lyrics, and
an idle/lock-screen version of art mode.

It is **inspired by** an app called Canopy. Build everything from scratch: never copy
its assets, icons, wording or branding, and don't call this app Canopy.
App name: **Liner** (as in liner notes), confirmed by the owner. The folder is still called `Canopy/`, and that's fine.

## Visual reference
Screenshots live in `reference/`. Look at them before doing any UI work:
- `01-notch-pill-desktop.webp`: a black now-playing pill hanging from the notch, with art, title/artist, a waveform glyph, a scrubber with times, prev/pause/next and an output-device button.
- `02-art-mode-lockscreen-TARGET.webp`: **the target look for art mode and the lock screen.** Album art fills the screen as a blurred, enlarged backdrop, with the sharp cover centered, date + big clock above it and a translucent mini player below.
- `03-lockscreen-glass-clock-and-player.webp`: the Liquid Glass clock (a refractive serif numeral), a status row (weather, battery, headphones battery), and the glass player above the password field.
- `04-lockscreen-full-device.webp`: the same layout on a full device.

## Tech decisions (fixed unless the owner says otherwise)
- Swift + SwiftUI, deployment target **macOS 26 only** (the owner's Mac runs 26; no fallbacks for older macOS), Apple Silicon only (arm64). App entry uses `MenuBarExtra`. `LSUIElement = YES` (no Dock icon).
- **No third-party dependencies.** The Xcode project uses file-system-synchronized groups, so new files under `Liner/` get picked up without editing the pbxproj.
- **Spotify control goes through AppleScript** (`NSAppleScript`, run off the main thread) against the local Spotify desktop app. That means no API keys, and it works on free accounts.
  - Push: observe the `com.spotify.client.PlaybackStateChanged` distributed notification.
  - Pull: poll about every 1s while playing, to keep the scrubber and lyrics in sync. Poll slower while paused, and not at all when Spotify isn't running.
  - "Not installed" comes **only** from `NSWorkspace.urlForApplication(withBundleIdentifier: "com.spotify.client")`,
    never from an AppleScript error code. Compile errors mean a bug in Liner's script and are shown as such.
  - AppleScript gotcha: short variable names like `st` are reserved ("1st") and fail with -2741. Use long names.
    `scripts/check-applescript.sh` compiles the embedded scripts, and `build.sh` runs it first.
  - Wrap every `tell` in `with timeout of 3 seconds` so a Spotify that's still launching can't block the script queue.
  - Diagnose with `log show --last 5m --style compact --predicate 'subsystem == "app.liner.Liner"'`
    (status changes are logged at notice level, script errors at error level).
  - Never launch Spotify by accident. Check `NSRunningApplication` for `com.spotify.client` before sending any script. Show a "Spotify isn't running" state.
  - Info.plist has `NSAppleEventsUsageDescription`. The entitlements have `com.apple.security.automation.apple-events`. Hardened runtime is on and **App Sandbox is off**.
- The **Spotify Web API** is an optional later phase, only for things AppleScript can't do (queue, liked songs, search). **Ask the owner before adding it.**
- **Lyrics** come from LRCLIB (`https://lrclib.net/api/get` with track, artist, album and duration; there is no key). Send a User-Agent of `Liner/1.0`, and don't put personal info in it. Use word-level timing if the LRC has `<mm:ss.xx>` word tags. Otherwise, estimate each word's timing inside its line by character count. Cache results on disk per track ID.
- **Colors** are extracted from the album art (downsample, then pick dominant/vibrant colors) and drive the backgrounds and text tint.
- **Liquid Glass:** use `.glassEffect` directly. There's no fallback path, because the target is macOS 26.
- Info.plist and entitlements live in `Config/`, outside the synced `Liner/` folder, so they aren't copied as resources.

## Lock screen decision
macOS has no supported API for third-party UI on the real lock screen (loginwindow).
Decided with the owner (2026-11-28):
- **Primary: an in-app idle overlay.** When there's been no input for N minutes and music is playing, art mode
  goes full-screen on all displays and dismisses on any key or mouse event. Hold a display-sleep
  assertion while it's showing. Never block or delay the system's own auto-lock.
- **Experiment: the private SkyLight trick** (`SLSSpaceCreate` / `SLSSpaceSetAbsoluteLevel` /
  `SLSAddWindowsToSpaces`, loaded with `dlsym`) to show art mode on the real lock screen. Keep it behind
  an off-by-default setting, isolate it in one file, and drop it if it doesn't work on the current macOS.
- **Hard rules for anything shown over the real lock screen:** it's display-only plus play/pause/next/previous.
  It must never show notifications, open or focus other windows, take text input, or do anything
  that gets around or weakens the lock.
- **Rejected: `.saver`.** The legacyScreenSaver host is sandboxed and buggy (Sonoma through Tahoe), and it
  can't easily reach Spotify or the network.

## v1 scope defaults (from the first plan; the owner may override)
- Status row: show the Mac's battery only. No weather or headphone battery in v1.
- Output-device button: opens the system sound output settings, because AppleScript can't change Spotify's output.

## How to work
- Build in phases, run `xcodebuild` after each one, fix any errors, and tell the owner how to test it.
  Phases: (a) Spotify now-playing data + menu bar, (b) notch pill with hover controls,
  (c) full-screen art mode + clock, (d) lyrics, (e) lock-screen / idle piece, then extras.
- Keep it simple.
- **Build with `scripts/build.sh [Debug|Release]`, not bare `xcodebuild`.** The owner's shell runs Conda `base`,
  which exports `LD`/`CC`/`CXX`/`CFLAGS`/`LDFLAGS`. xcodebuild treats these as build settings and then links
  with Conda's `ld`, which fails with "unknown option: -Xlinker". The script unsets them for the build only.
  Output goes to `build/Build/Products/<Config>/Liner.app`, and the log to `build/last-build-<Config>.log`.
  Don't change the owner's Conda setup.
- Quick compile check without Xcode: `xcrun --sdk macosx swiftc -typecheck -target arm64-apple-macos26.0 -swift-version 5 $(find Liner -name '*.swift')`
- Release + install: see the README section added at the end of phase (e).

## Git
- `Canopy/` is its own git repo (branch `main`). Note that the owner's **home folder is also a git repo**, so always
  run git from inside `Canopy/` and check `git rev-parse --show-toplevel` if anything looks odd.
- **Commit once per phase, only after it builds AND the owner says it passed their testing.** Don't commit
  untested phases, and don't push. There's no remote.

## Phase status
- (a) Spotify data + menu bar: **done**, tested by the owner and committed (2026-12-01).
- (b) Notch pill with hover controls: next.
