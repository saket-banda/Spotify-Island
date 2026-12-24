# Project: personal Spotify companion for macOS

A personal menu bar app for the owner's own MacBook: a now-playing pill at the notch,
a full-screen "art mode" with a Liquid Glass clock and word-by-word synced lyrics, and
an idle/lock-screen version of art mode.

It is **inspired by** an app called Canopy. Build everything from scratch: never copy
its assets, icons, wording or branding, and don't call this app Canopy.
App name: **Liner** (as in liner notes), confirmed by the owner. The folder is still called `Canopy/`, and that's fine.

## Visual reference
Screenshots live in `reference/` (local only and git-ignored, because the repo is public; see Git). Look at them before doing any UI work:
- `01-notch-pill-desktop.webp`: a black now-playing pill hanging from the notch, with art, title/artist, a waveform glyph, a scrubber with times, prev/pause/next and an output-device button.
- `02-art-mode-lockscreen-TARGET.webp`: **the target look for art mode and the lock screen.** Album art fills the screen as a blurred, enlarged backdrop, with the sharp cover centered, date + big clock above it and a translucent mini player below.
- `03-lockscreen-glass-clock-and-player.webp`: the Liquid Glass clock (a refractive serif numeral), a status row (weather, battery, headphones battery), and the glass player above the password field.
- `04-lockscreen-full-device.webp`: the same layout on a full device.
- `05-liner-panel-before.png`: Liner's first menu panel (system gray, no art, a "Quit Liner" button). This is **not** the target.
- `06-player-card-TARGET.png`: **the target for the player card** (the menu panel, and later the notch pill). It's
  pure black with large rounded corners. The cover (~56pt, rounded) sits left, with a semibold white title and gray
  artist, and a waveform glyph on the right. Below: elapsed time | a thin gray scrubber | total time, then big
  centered prev/pause/next and a dim headphones (output) button on the far right. No Quit button.
  (Quit is in the gear settings view and ⌘Q.)
- Styling feedback workflow: the owner puts a screenshot of Liner next to a reference shot here and gives specific notes.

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
  - Diagnose with `/usr/bin/log show --last 5m --style compact --predicate 'subsystem == "app.liner.Liner"'`.
    **Use the full path `/usr/bin/log`**: in zsh, bare `log` is a shell builtin that silently prints nothing.
    Categories: `spotify` (status changes at notice level, script errors at error level) and `notch` (hover and window frames).
    Crash reports are in `~/Library/Logs/DiagnosticReports/Liner-*.ips`, with the reason in `lastExceptionBacktrace`.
  - Never launch Spotify by accident. Check `NSRunningApplication` for `com.spotify.client` before sending any script. Show a "Spotify isn't running" state.
  - Info.plist has `NSAppleEventsUsageDescription`. The entitlements have `com.apple.security.automation.apple-events`. Hardened runtime is on and **App Sandbox is off**.
- The **Spotify Web API** is an optional later phase, only for things AppleScript can't do (queue, liked songs, search). **Ask the owner before adding it.**
- **Lyrics** come from LRCLIB (`https://lrclib.net/api/get` with track, artist, album and duration; there is no key). Send a User-Agent of `Liner/1.0`, and don't put personal info in it. Use word-level timing if the LRC has `<mm:ss.xx>` word tags. Otherwise, estimate each word's timing inside its line by character count. Cache results on disk per track ID.
- **Colors** are extracted from the album art (downsample, then pick dominant/vibrant colors) and drive the backgrounds and text tint.
- **Liquid Glass:** use `.glassEffect` directly. There's no fallback path, because the target is macOS 26.
- Info.plist and entitlements live in `Config/`, outside the synced `Liner/` folder, so they aren't copied as resources.

## Menu bar panel settings
- **Context menus on a MenuBarExtra `.window` panel never open** (the owner tried a two-finger click and Control-click
  on both the icon and the panel). Never put features in `.contextMenu` there. All settings live in `SettingsPanel`
  inside `MenuBarView`, opened by the gear in the panel's top-right corner. It contains: Open Art Mode, Art Mode When
  Idle (segmented Off/1/2/5 min), Show on Lock Screen (Experimental), Open Liner at Login, Show Notch Pill,
  Show Lyrics in Art Mode, Room Lights (see below), and Quit Liner.
- **Open Liner at Login** (`App/LoginItem.swift`): the owner asked for Liner to be open whenever Spotify is. macOS
  can't launch an app when another app launches, so Liner starts at login and waits (SpotifyController already reacts
  to Spotify launching or quitting). Since 2026-12-23 it's a launchd agent, not `SMAppService.mainApp`, so it also
  **relaunches after a crash but stays closed after a normal quit**: `~/Library/LaunchAgents/app.liner.Liner.agent.plist`
  with `RunAtLoad` and `KeepAlive {SuccessfulExit: false}`. The plist's existence is the source of truth.
  - launchd only watches a copy it started, so a copy opened from Finder/Spotlight/`open` hands over in `LinerApp.init`
    (`kickstart`, else `bootstrap`) and exits. Only `/Applications/Liner.app` does this, never a build folder copy.
  - SIGTERM is handled as a normal quit (exit 0), so `install.sh`'s `pkill` doesn't trigger a relaunch. Force Quit
    (SIGKILL) looks like a crash to launchd, so Liner comes back. launchd waits up to 10 s between starts.
  - Turning it on restarts Liner under launchd; turning it off removes the plist and leaves the running copy alone.
  - Shows `.requiresApproval` (with a button to System Settings' Login Items) and errors inline.
  - Check: `launchctl print gui/$(id -u)/app.liner.Liner.agent` (state, runs, last exit code / signal).
  - "Liner isn't running" with no crash report is usually a quit: look for AppKit's `terminate:` in the system log.
    ⌘Q quits Liner whenever its menu panel is open.

## Room Lights (Liner/RoomLights/)
- An optional bridge to the owner's **separate** light-sync service (its own private project; not part of Liner).
  Liner never controls the light itself. It only shares two JSON files in `~/Library/Application Support/RoomLights/`:
  `toggles.json` (feature switches; Liner merges and atomically writes one key per change, the service re-reads it
  within ~1 s) and `status.json` (the service's heartbeat every 1–5 s: effective features, last color, link, errors).
- `RoomLights` polls status once a second only while the settings view is visible. Heartbeat older than 15 s =
  "Sync service isn't running", and the switches are disabled. A just-flipped switch shows its new value for 4 s
  so it doesn't flick back before the heartbeat catches up.
- `RoomLightsSection` sits in the gear settings view between "Show Lyrics in Art Mode" and "Quit Liner": Sync Lights
  to Album, Brightness Follows Song, Moving Patterns (+ an Effect menu while it's on), Speed Follows Song (needs
  Moving Patterns; the status line then says slow/medium/fast), and a status line (dots in the pattern's colors + the effect name while a pattern runs).
  Section passed the owner's check (2026-12-03); patterns + effect menu passed (2026-12-04).
- The effect menu's options come from the service (`status.json` `pattern_effects`, chosen one in `pattern_effect`);
  Liner writes the pick as the string key `pattern_effect` in `toggles.json`. Liner never hard-codes the list.
- **Stop / Start Sync Service** button under the status line (2026-12-07): the service puts its launchd job in
  `status.json` `service` {label, plist}; Liner remembers it (defaults), accepts only a plain label whose plist is
  `~/Library/LaunchAgents/<label>.plist`, and runs `/bin/launchctl disable`+`bootout` / `enable`+`bootstrap`.
- Liner uses no screen- or audio-capture API anywhere (checked 2026-12-07, incl. the lock screen). Keep it that way:
  a capture session shows the recording indicator and blanks DRM video in browsers.
- Keep this generic in the public repo: no device names, IPs, accounts or paths of the private project.

## Notch pill (Liner/NotchPill/): rules learned the hard way
- `NotchPanel` is a borderless, non-activating `NSPanel` at level **`mainMenu + 3` (27)**. It never becomes key or main and appears on all Spaces.
  It was `.statusBar` (25), but **full-screen Chrome keeps a window across the top of the screen at layer 26** (1710×34, growing
  to 156 when its toolbar shows), which covered the pill. Fixed 2026-12-04, and the owner confirmed it shows every time.
  **Second cause, found 2026-12-24: the pill was missing from the full-screen Space, not covered.** When any app leaves
  full screen, the Dock (`BatchReassociateWindowsToSpace`) takes windows that are *hidden* at that moment off every
  full-screen Space. macOS never puts that window back: orderFront, orderOut + orderFront and resetting
  `collectionBehavior` all fail; only a **new window** joins every Space. It happened when Spotify was closed (pill
  hidden) while an app left full screen. So `showFreshPanel()` makes a new `NotchPanel` on every hidden → shown change.
  **Never re-show an old panel.** `verify(_:)` runs on Space change, wake, screens wake, unlock, session active and display
  change (then again 1 s later), fixes the frame and visibility, and rebuilds the panel if it isn't on the active Space.
  Each check logs one `pill [reason] …` line. `occluded` is unreliable right after a change; read the "1s later" line.
  Menus from the menu bar (popUpMenu, 101) still draw above it.
- **Never make the NSHostingView the panel's contentView.** Over the notch, resizes change the safe-area insets and
  start an AppKit layout loop that crashes with NSGenericException. Host it inside `PassiveContainerView`,
  set `sizingOptions = []`, and put `.ignoresSafeArea()` on the root view.
- The window is always exactly the pill's current size, so the invisible area never blocks clicks. It grows
  *before* the expand animation and shrinks ~380ms *after* collapse via a Task. **Don't use `withAnimation`'s
  completion callback**: it never fires in this non-key panel.
- Expected frames on the built-in display: collapsed 279×33, expanded 400×211, centered at x = screen midX.
- Debug builds can expand or collapse it from Terminal by posting the distributed notifications
  `app.liner.debug.expand` / `app.liner.debug.collapse`, and hide or show it with `app.liner.debug.togglepill`
  (this writes the shared `showNotchPill` default). This shell can't take screenshots (no Screen Recording
  permission), so the owner does visual checks.
- The menu bar panel and the expanded pill share `Player/PlayerCard.swift`.

## Art mode (Liner/ArtMode/)
- `ArtModeController` shows a borderless full-screen `ArtModeWindow` (level `.screenSaver`) on the screen under
  the mouse. It fades in and out, uses the same `PassiveContainerView` + `.ignoresSafeArea()` pattern as the pill,
  and returns focus to the previously frontmost app on close. Keys (local monitor): Esc closes, Space plays/pauses,
  ←/→ skip. A click on the background closes it.
- Opened by clicking the cover in any PlayerCard (environment value `openArtMode`, an `ArtModeAction`, which is
  Equatable on purpose; a bare closure in `@Entry` makes every reader redraw), or "Open Art Mode" in the panel's
  gear settings view. Debug builds: post `app.liner.debug.artmode` to toggle it.
- Glass clock: `GlyphShape` turns the time string's glyphs (heavy serif, New York) into a Shape via CoreText,
  then `.glassEffect(.clear.tint(accent), in: GlyphShape)`, plus a faint fill and a rim stroke.
- Colors: `ArtPalette.from(image)` (24×24 downsample: average → background, top-10% vibrant → accent/text).
  It lives on `ArtworkLoader.palette` and recomputes when the cover changes.
- Art mode does **not** hold a display-sleep assertion, so the system's own sleep and auto-lock are unaffected.
- Measured: ~3–6% CPU while showing, on the built-in display.

## Lyrics (Liner/Lyrics/)
- **LRCLIB has real word timing.** Besides `syncedLyrics` (LRC, line-level), records carry `lyricsfile`, a YAML doc
  with per-line `start_ms`/`end_ms` and, when `hasWordSync` is true, per-word or per-syllable timings (pieces with no
  trailing space are syllables of the same word, e.g. "e" + "nough "). Priority: `lyricsfile` → LRC `syncedLyrics`
  → nothing (plain-only or instrumental tracks show no lyrics).
- `Lyrics.swift` is Foundation-only: the model, `LyricsfileParser` (a minimal YAML reader for exactly this shape)
  and `LRCParser` (multiple stamps, `[offset:]`, enhanced `<mm:ss.xx>` word tags).
- Word-timing estimate (line-only sources): spread over min(line span, 0.10s/letter + 0.3s), weighted by
  letters + 1. Tuned against real word timings: mean word-start error 0.45s (it was 0.51s; whole-gap spread is 0.60s).
- `LRCLIBClient` (actor): `/api/get` (title, artist, album, rounded duration), falling back to `/api/search` (cleaned
  title, first artist, duration ±3s, preferring word sync). User-Agent `Liner/1.0`, 10s timeout. Disk cache at
  `~/Library/Caches/app.liner.Liner/lyrics/<track id>.json`: found = kept, not found = retried after 3 days,
  errors are not cached.
- `LyricsStore` loads on track change (from `SpotifyController.apply`), skips ads/podcasts, and does nothing while
  `AppSettings.shared.showLyrics` is off (nothing is sent to LRCLIB then). Toggles: "Show Lyrics in Art Mode"
  in the gear settings view, or L in art mode.
- `LyricsView`: previous, current (karaoke fill per syllable via a gradient mask, wraps with `FlowLayout`), next 3.
  TimelineView at 30fps while playing, paused otherwise. `lead` = 0.15s. With lyrics, art mode is two columns
  (cover + player | lyrics) under the centered clock.
- Parser test harness (not in the repo): scratchpad `lyricstest/main.swift`, compiled with `Lyrics.swift` via swiftc
  against saved LRCLIB JSON. Rebuild it if the parsers change.

## Idle overlay and lock screen (phase e)
- `IdleWatcher` checks every 5s. It shows idle art mode (`ArtModeController.show(mode: .idle)`, on every screen) when
  `idleMinutes` > 0 (default 2), Spotify is playing, idle time ≥ the delay (`CGEventSource.secondsSinceLastEventType`),
  the screen isn't locked (`CGSSessionScreenIsLocked`), the display is awake, and no other process (not Spotify, not
  Liner) holds a PreventUserIdleDisplaySleep assertion (video, presentations). **No power assertions are ever held.**
- Idle mode closes on any key (local monitor; the app is activated so the key doesn't reach the app underneath),
  or on any input detected by polling idle time every 250ms (1s grace after showing). It also closes on `com.apple.screenIsLocked`.
- The owner's display sleep is 10 min on AC and never on battery, so the 2-min default works.
- Lock screen experiment: `Liner/LockScreen/LockScreenExperiment.swift`, the only file using private API.
  Signatures and level 400 come from Lakr233/SkyLightWindow. Unlike that library, our panel can't become
  key or main, ignores all mouse events, is never activated, and is torn down on `com.apple.screenIsUnlocked`
  and by a 1s watchdog.
  **Coverage (owner's request 2026-12-01): the art covers the WHOLE screen, like idle mode, but the password
  field must stay visible.** Our layer (400) is above the entire lock screen (300), so a soft-edged hole is cut
  over the login UI. **On macOS 26, loginwindow draws the avatar, field and hint INSIDE its full-screen window**
  (seen while locked: loginwindow layers 2004 on the main display, 2003 external, 2001 a 30000² shield; no small
  windows), so it can't be detected by window bounds. `LoginUIGeometry` uses measured, bottom-anchored geometry
  on the main display only (`NSScreen.screens.first`). It started as a 280×171 square, which the owner saw as "a
  little square" of wallpaper. Now two overlapping soft openings hug the UI: an 84pt circle for the avatar (center
  149pt above the bottom) and a 230×62 capsule for the field + hint (50–112pt above the bottom), blur 10.
  Measured from the owner's photo: avatar ≈121–177pt and field + hint ≈58–107pt above the bottom, ~160pt wide.
  If the openings ever clip the field, widen them in `LoginUIGeometry`. Other screens are fully covered. Window-bounds detection is still tried first, in case a future macOS uses a separate
  window. Each lock logs `window scan:` lines (owner/layer/bounds only) and the cut-out used.
  **External displays are covered too** (owner confirmed 2026-12-01). A panel goes on every screen, and only the
  main display gets the login UI openings. An earlier photo just made the external look uncovered. Symbols verified present on macOS 26.6.
  **Confirmed working on a real lock by the owner (2026-12-01).**
  Lock-screen lyrics: `LockArtView` reuses `LyricsView` (display-only) in a two-column layout
  (cover + title | lyrics) when synced lyrics exist and `showLyrics` is on. Font is 0.03 of screen height.
  It fits the 75%-height panel with ~150pt to spare on the built-in display.
- **Lock-screen safeguards against macOS changes** (`LockScreenSafeguards`, in the same file; added 2026-12-01). Each one
  switches `lockScreenArt` off and sets `lockScreenDisabledReason`, which settings shows in orange:
  1. Major macOS update: `lockScreenVerifiedOSMajor` (set whenever the user turns the feature on) ≠ the current major.
  2. Died while showing: the `lockScreenArtShowing` defaults marker is set before any private call in `didLock` and
     cleared in `tearDown` and in `applicationWillTerminate` (normal quit, logout or shutdown). If it's still set at launch,
     the feature turns off. A power loss while locked also trips it; harmless, the user just turns it back on.
  3. SkyLight symbols missing.
  Tested by faking defaults (`defaults write app.liner.Liner …`): no version → records 26 and stays on; version 25 →
  off with an update reason; leftover marker → off with a crash reason; feature off + marker → marker cleared, no reason.
  Not covered: a behavior change that doesn't crash (e.g. the login UI moving), so the owner re-checks once after major updates.
- Debug hooks: `app.liner.debug.idle` opens idle mode.

## Release / install
- `scripts/install.sh`: Release build → `/Applications/Liner.app` (only replaces an existing app whose bundle ID is
  `app.liner.Liner`), quits running copies, launches it. Release has hardened runtime on, and
  `CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO` so there's no get-task-allow. It's ad-hoc signed, so macOS asks again
  for Automation permission after each install.
- README.md (public) documents features, build/install, permissions, privacy and the lock screen caveats. It doesn't
  mention Canopy.

## Lock screen decision
macOS has no supported API for third-party UI on the real lock screen (loginwindow).
Decided with the owner (2026-11-28):
- **Primary: an in-app idle overlay.** When there's been no input for N minutes and music is playing, art mode
  goes full-screen on all displays and dismisses on any key or mouse event. **Never hold a display-sleep
  (or any power) assertion**: that would delay display sleep and so the auto-lock. Never block or delay
  the system's own auto-lock. (The original plan said to hold one; it was dropped for that reason.)
- **Experiment: the private SkyLight trick** (`SLSSpaceCreate` / `SLSSpaceSetAbsoluteLevel` /
  `SLSAddWindowsToSpaces`, loaded with `dlsym`) to show art mode on the real lock screen. Keep it behind
  an off-by-default setting, isolate it in one file, and drop it if it doesn't work on the current macOS.
- **Hard rules for anything shown over the real lock screen:** it's display-only plus play/pause/next/previous.
  It must never show notifications, open or focus other windows, take text input, or do anything
  that gets around or weakens the lock.
- **Rejected: `.saver`.** The legacyScreenSaver host is sandboxed and buggy (Sonoma through Tahoe), and it
  can't easily reach Spotify or the network.

## v1 scope defaults (from the first plan; the owner may override)
- Status row: show the Mac's battery only. No weather or headphone battery in v1. **Built 2026-12-04**
  (it had been missed): `Liner/Battery/`. `BatteryMonitor.shared` reads the internal battery via IOKit power sources,
  updated by `IOPSNotificationCreateRunLoopSource` plus a 60s backup refresh. It's created lazily, the first time a view
  reads it. `StatusRow` sits inside `ClockHeader` under the glass clock, so it appears in art mode, idle mode and on the
  lock screen. Icon: bolt.fill while charging, powerplug.fill when connected but not charging, battery level otherwise;
  orange at ≤20% on battery. Hidden on Macs without a battery. Reading checked against `pmset -g batt`. Category `battery`.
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
- Release + install: `scripts/install.sh` (see "Release / install" below).

## Git
- `Canopy/` is its own git repo (branch `main`). Note that the owner's **home folder is also a git repo**, so always
  run git from inside `Canopy/` and check `git rev-parse --show-toplevel` if anything looks odd.
- Remote: `origin` = `https://github.com/saket-banda/Spotify-Island.git` (HTTPS, credentials from the macOS keychain).
- **After each phase passes the owner's testing:** (1) commit with a clear message, e.g. `Phase (b): notch pill`,
  then (2) `git push origin main`. Never commit or push an untested phase.
- **Before every push:** make sure nothing secret is staged or tracked (API keys, tokens, `.env` files, certificates),
  and check `git check-ignore build/`.
- **The repo is PUBLIC** (owner confirmed 2026-12-01). `reference/` holds third-party screenshots, so it's
  git-ignored and kept **local only**. It was removed from the phase (a) commit before anything was pushed, so
  it was never published. Never `git add -f` anything under `reference/`, and never commit other third-party images.
  A fresh clone has no `reference/` folder; ask the owner for the screenshots if they're missing.
- **If a push fails with an auth error or "Repository not found", stop and tell the owner what to run.**
  Never try to log in, create tokens or change credentials for them. Disable prompts when testing access:
  `GIT_TERMINAL_PROMPT=0 git ls-remote origin`.
- `gh` (GitHub CLI) is not installed.

## Phase status
- (a) Spotify data + menu bar: **done**, tested, committed and pushed to origin/main (2026-12-01), on top of
  GitHub's initial README commit.
- (b) Notch pill with hover controls, plus the menu panel restyled to the black card: **done**, passed the owner's
  visual test (reference/07, 08), committed and pushed (2026-12-01).
- (c) Full-screen art mode + Liquid Glass clock + palette colors: **done**, passed the owner's visual test,
  committed and pushed (2026-12-01).
- (d) Synced lyrics from LRCLIB, highlighted word by word: **done**, passed the owner's test, committed and
  pushed (2026-12-01).
- (e) Idle overlay + SkyLight lock-screen experiment (off by default) + gear settings view + Release install
  script + README: **done**, passed, committed and pushed (2026-12-01). Lock screen confirmed working.
- Extra: lock screen lyrics + full-screen coverage with avatar/field openings: **done**; the owner said it "looks
  good enough", and it's committed and pushed (2026-12-01).
- Extra: Open Liner at Login: **done**; the owner said it works, and it's committed and pushed (2026-12-01).
- Extra: Room Lights section in settings: **done**, passed the owner's check, committed and pushed (2026-12-03).
- Extra: full-screen apps fix (pill layer 27): **done**, owner confirmed, committed and pushed (2026-12-04).
- Battery status row under the clock (the missed v1 item): **done**; the owner said it looks right, and it's committed and pushed (2026-12-04).
- Extra: Stop / Start Sync Service button, and the launchd login item with crash relaunch: committed and pushed
  2026-12-23 at the owner's request **before the owner's own check**. Crash, quit, reopen and SIGTERM were tested by
  script; the settings switch and a real logout/login were not.
- Fix: pill missing in full screen (fresh panel on every show): **done**, owner confirmed, committed and pushed (2026-12-24).
- All planned phases (a)–(e) are complete. Later: the optional Spotify Web API phase (queue/liked/search, and as a
  data source for the light sync; ask the owner first). A lyrics timing offset setting was dropped (owner, 2026-12-04).
