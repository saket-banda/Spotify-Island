# Spotify-Island

**Liner** is a personal macOS menu bar companion for the Spotify desktop app: a now-playing
pill at the notch, a full-screen art mode with a Liquid Glass clock, and synced lyrics that
light up word by word.

## Features

- **Notch pill.** A black pill around the notch that shows the cover and a live waveform.
  Hover it to get the full player: cover, title and artist, a draggable progress bar, and
  previous / play-pause / next.
- **Menu bar player.** The same card under the ♪ menu bar icon.
- **Art mode.** Click any cover to open it full screen:
  - the album art enlarged and blurred, tinted with colors taken from the art
  - the sharp cover in the middle
  - the date and a big clock whose digits are real Liquid Glass
  - your Mac's battery level under the clock (⚡ while charging)
  - a glass mini player
- **Synced lyrics** from [LRCLIB](https://lrclib.net). They use real per-word timing when
  LRCLIB has it and estimated timing otherwise, and they're cached on disk.
- **Idle art mode.** After a few minutes without input while music plays, art mode opens on
  every display. Any key or mouse movement closes it.
- **Lock screen (experimental, off by default).** Shows art mode on the real lock screen,
  with synced lyrics when available. See "Lock screen" below.

Liner controls Spotify through AppleScript, so it needs no API keys or Spotify developer
account and works with free accounts.

## Requirements

- macOS 26 or later, on Apple Silicon
- The Spotify desktop app
- Xcode 26 or later, from the Mac App Store, to build. There is no prebuilt download:
  Liner isn't signed with a developer certificate, so everyone builds their own copy.
- An administrator account, to copy the app into `/Applications`

## Install from source

1. **Install Xcode** from the Mac App Store and open it once. Then accept its license and
   finish its first-time setup (both ask for your password):

   ```bash
   sudo xcodebuild -license accept
   ```

   ```bash
   sudo xcodebuild -runFirstLaunch
   ```

   If `xcodebuild` reports that it can't find Xcode, point the command-line tools at it:

   ```bash
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   ```

2. **Get the code:**

   ```bash
   git clone https://github.com/saket-banda/Spotify-Island.git
   ```

   ```bash
   cd Spotify-Island
   ```

3. **Build and install:**

   ```bash
   scripts/install.sh
   ```

   This builds a Release version, copies it to `/Applications/Liner.app` and launches it.
   It only replaces an existing `/Applications/Liner.app` if that app is Liner.

4. **Allow Spotify control.** Start Spotify. When macOS asks whether Liner may control
   Spotify, click **Allow**. A ♪ appears in the menu bar.

To update later, run `git pull`, then `scripts/install.sh` again.

To uninstall, quit Liner (gear › Quit Liner), then:

```bash
rm -rf /Applications/Liner.app ~/Library/Caches/app.liner.Liner
```

```bash
defaults delete app.liner.Liner
```

The second command removes Liner's settings.

## Development builds

```bash
scripts/build.sh Debug     # → build/Build/Products/Debug/Liner.app
```

Use `scripts/build.sh` rather than bare `xcodebuild`. It removes compiler and linker
environment variables (from Conda, for example) that would otherwise break the link step.
It also checks that the embedded AppleScripts compile.

## Permissions

The first time Liner talks to Spotify, macOS asks whether Liner may control Spotify. Click
**Allow**. To change this later, go to System Settings › Privacy & Security › Automation ›
Liner. Liner is signed locally, so macOS asks again after you install a new build.

## Using it

- **Open art mode** by clicking the cover in the ♪ panel or the expanded pill, or with
  **Open Art Mode** in settings.
- **In art mode:** Esc closes it (so does a click on the background), Space plays or pauses,
  ← / → skip tracks, and L shows or hides lyrics.
- **Settings:** click the gear in the top-right corner of the ♪ panel:
  - Open Art Mode
  - Art Mode When Idle (Off, 1, 2 or 5 minutes)
  - Show on Lock Screen (Experimental)
  - Open Liner at Login. Liner then waits in the menu bar and wakes up whenever Spotify opens.
    It also comes back by itself after a crash (or a Force Quit), and stays closed when you quit it.
    This uses a launchd agent, `~/Library/LaunchAgents/app.liner.Liner.agent.plist`; turning
    the switch off removes it.
    (macOS can't start an app when another app starts, so this is how Liner is always there.)
  - Show Notch Pill
  - Show Lyrics in Art Mode
  - Quit Liner (⌘Q also works while the panel is open)

## Idle art mode and sleep

Liner never keeps your Mac or display awake, so the display still sleeps and the Mac still
locks on its usual schedule. Idle art mode can only appear between the idle delay you choose
and the moment the display sleeps (System Settings › Lock Screen). Choose a delay shorter
than your display-sleep time.

Idle art mode doesn't open while the screen is locked or asleep, or while another app keeps
the display awake, such as a video or a presentation.

## Lock screen (experimental)

macOS has no public API for showing third-party content on the lock screen. This option uses
private SkyLight window-server functions, an approach from
[SkyLightWindow](https://github.com/Lakr233/SkyLightWindow), and it may stop working with any
macOS update. It's off by default, and all its code is in
`Liner/LockScreen/LockScreenExperiment.swift`.

It's built so that it can't get in the way of unlocking:

- It's display-only: it ignores the mouse, never takes keyboard focus and never activates the app.
  Lyrics there are display-only too, and follow the **Show Lyrics in Art Mode** setting.
- The art covers the whole screen except a soft hole over the system's login UI (avatar,
  password field and Touch ID hint) at the bottom of the main display, so the password field
  is always visible.
- It's removed as soon as the Mac unlocks. A watchdog also checks every second, in case the
  unlock notification is missed.

Because it depends on macOS internals, it turns itself off when it may no longer be safe to
use, and settings explains why:

- **After a major macOS update** (for example 26 → 27). Turn it back on and lock once to check
  it still looks right.
- **If Liner quit unexpectedly while it was showing**, so a broken macOS change can't crash
  Liner at every lock.
- **If the private functions it needs no longer exist.** Then the rest of Liner keeps working
  without it.

## Privacy

- Liner talks only to the local Spotify app (AppleScript) and to two web services:
  - `i.scdn.co`, to download cover art
  - `lrclib.net`, to fetch lyrics. It sends the track title, artist, album and duration,
    with the User-Agent `Liner/1.0`.
- Turning off **Show Lyrics in Art Mode** stops all LRCLIB requests.
- Lyrics are cached in `~/Library/Caches/app.liner.Liner/lyrics/`.

## Project layout

```
Liner/App          app entry, settings
Liner/Spotify      AppleScript bridge and playback state
Liner/Player       shared player card and controls
Liner/NotchPill    notch panel and hover behavior
Liner/ArtMode      art mode window, view and glass clock
Liner/Art          cover loading and color palette
Liner/Lyrics       LRCLIB client, parsers and lyrics view
Liner/Idle         idle detection
Liner/LockScreen   experimental lock screen support
Config/            Info.plist and entitlements
scripts/           build, install and AppleScript check
```
