import AppKit
import SwiftUI
import Observation
import os

// EXPERIMENTAL — off by default (AppSettings.lockScreenArt). Everything for showing art on the
// real lock screen lives in this one file so it can be removed cleanly if it stops working.
//
// How: private SkyLight calls (loaded with dlopen/dlsym) create a window-server "space" at
// absolute level 400 ("notification center at screen lock", above the lock screen's 300) and
// move our window into it. Approach and signatures follow github.com/Lakr233/SkyLightWindow.
//
// HARD RULES (CLAUDE.md, owner's requirements). This experiment must never weaken the lock:
//  • Display only. The window ignores ALL mouse events and can never become key or main, so
//    keyboard focus stays with the system's password field and clicks pass straight through.
//    The app is never activated while locked. (Media keys still work through Spotify itself.)
//  • The system's password field must always stay visible. Our layer is above the whole lock
//    screen, so the art covers the full screen except a soft-edged hole around the login UI
//    (avatar, password field, "Touch ID or Enter Password") on the main display. On macOS 26 that
//    UI is drawn inside loginwindow's full-screen window, so its position comes from measured
//    geometry (`LoginUIGeometry`), anchored to the bottom edge. If a future macOS draws it in its
//    own smaller window, that window's bounds are used instead (re-checked every second).
//  • No notifications, no other windows, no text input.
//  • Torn down on the unlock notification, AND by a watchdog that checks the session every
//    second, so the window can't outlive the lock even if a notification is missed.

// MARK: - SkyLight bridge

/// Private SkyLight functions, resolved at runtime. `nil` if any symbol is missing on this macOS.
private final class SkyLight {
    typealias MainConnectionID = @convention(c) () -> Int32
    typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> Int32
    typealias SpaceSetAbsoluteLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    typealias AddWindowsAndRemoveFromSpaces = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    /// kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock (screen lock itself is 300).
    static let lockScreenLevel: Int32 = 400

    private let connection: Int32
    private let space: Int32
    private let addWindows: AddWindowsAndRemoveFromSpaces

    private static let log = Logger(subsystem: "app.liner.Liner", category: "lockscreen")

    /// Loaded lazily, only when the experiment is switched on and the Mac locks.
    @MainActor static let shared: SkyLight? = SkyLight()

    private init?() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW)
        else { Self.log.error("SkyLight: dlopen failed"); return nil }
        func load<T>(_ name: String, as: T.Type) -> T? {
            guard let sym = dlsym(handle, name) else { Self.log.error("SkyLight: missing \(name, privacy: .public)"); return nil }
            return unsafeBitCast(sym, to: T.self)
        }
        guard let mainConnection = load("SLSMainConnectionID", as: MainConnectionID.self),
              let spaceCreate = load("SLSSpaceCreate", as: SpaceCreate.self),
              let setLevel = load("SLSSpaceSetAbsoluteLevel", as: SpaceSetAbsoluteLevel.self),
              let showSpaces = load("SLSShowSpaces", as: ShowSpaces.self),
              let addWindows = load("SLSSpaceAddWindowsAndRemoveFromSpaces", as: AddWindowsAndRemoveFromSpaces.self)
        else { return nil }

        connection = mainConnection()
        space = spaceCreate(connection, 1, 0)
        guard space != 0 else { Self.log.error("SkyLight: SLSSpaceCreate returned 0"); return nil }
        let levelErr = setLevel(connection, space, Self.lockScreenLevel)
        let showErr = showSpaces(connection, [space] as CFArray)
        self.addWindows = addWindows
        Self.log.notice("SkyLight ready: connection=\(self.connection, privacy: .public) space=\(self.space, privacy: .public) setLevel=\(levelErr, privacy: .public) show=\(showErr, privacy: .public)")
    }

    /// Move a window into the lock-screen-level space. Returns the CGError (0 = success).
    func moveToLockScreenSpace(_ window: NSWindow) -> Int32 {
        addWindows(connection, space, [window.windowNumber] as CFArray, 7)
    }
}

// MARK: - Window

/// Display-only panel: never key/main, ignores the mouse, visible while logged out/locked.
private final class LockArtPanel: NSPanel {
    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false                          // the password cut-out must be truly transparent
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        ignoresMouseEvents = true                 // clicks pass through to the lock screen
        canBecomeVisibleWithoutLogin = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }     // never take keyboard focus from the password field
    override var canBecomeMain: Bool { false }
}

// MARK: - Password field detection

/// One soft-edged opening in the art, in a screen's view coordinates (top-left origin).
struct LockHole: Equatable {
    var rect: CGRect
    var cornerRadius: CGFloat
}

/// Where the system's login UI is on one screen. Empty = this screen shows no login UI → fully covered.
@MainActor
@Observable
private final class LockCutout {
    var holes: [LockHole] = []
}

/// Where macOS 26 draws the lock screen's login UI, measured from the owner's lock screen photos
/// (built-in 1710×1107 display, 2026-12-01). It's centered horizontally, at fixed point sizes
/// anchored to the bottom edge. Measured, in points above the bottom edge:
///   • avatar: a ~56pt circle spanning ≈121–177 (center ≈149)
///   • password field + "Touch ID or Enter Password": ≈160pt wide, spanning ≈58–107
/// The openings hug those two shapes (a circle and a rounded strip that overlap into one shape)
/// with ~12pt+ margins, instead of one square. That keeps the wallpaper showing through to a minimum.
/// Only the main display (the one with the menu bar) shows the login UI.
enum LoginUIGeometry {
    static let avatarCenterAboveBottom: CGFloat = 149
    static let avatarHoleDiameter: CGFloat = 84
    static let fieldHoleWidth: CGFloat = 230             // room for longer hints (e.g. after a wrong password)
    static let fieldHoleBottomAboveBottom: CGFloat = 50
    static let fieldHoleTopAboveBottom: CGFloat = 112

    static func holes(screenSize s: CGSize) -> [LockHole] {
        let d = avatarHoleDiameter
        let avatar = CGRect(x: (s.width - d) / 2, y: s.height - avatarCenterAboveBottom - d / 2, width: d, height: d)
        let fieldHeight = fieldHoleTopAboveBottom - fieldHoleBottomAboveBottom
        let field = CGRect(x: (s.width - fieldHoleWidth) / 2, y: s.height - fieldHoleTopAboveBottom,
                           width: fieldHoleWidth, height: fieldHeight)
        return [LockHole(rect: avatar, cornerRadius: d / 2),
                LockHole(rect: field, cornerRadius: fieldHeight / 2)]
    }

    static func showsLoginUI(_ screen: NSScreen) -> Bool {
        screen == NSScreen.screens.first      // the main display
    }
}

private enum LoginWindowScan {
    private static let log = Logger(subsystem: "app.liner.Liner", category: "lockscreen")

    /// Bounds of loginwindow's password UI on `screen`: the union of its on-screen windows that
    /// are smaller than the screen and sit in its lower half. (The full-screen loginwindow
    /// windows are the wallpaper/shield and are ignored.) Uses only window owner and bounds.
    static func passwordRect(on screen: NSScreen) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let screenCG = cgFrame(of: screen)
        var union: CGRect?
        for w in list where (w[kCGWindowOwnerName as String] as? String) == "loginwindow" {
            guard let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  screenCG.intersects(r),
                  r.width < screenCG.width * 0.8,
                  r.height < screenCG.height * 0.5,
                  r.midY > screenCG.midY                 // lower half (CG coordinates grow downward)
            else { continue }
            union = union.map { $0.union(r) } ?? r
        }
        return union?.offsetBy(dx: -screenCG.minX, dy: -screenCG.minY)
    }

    /// Diagnostics: every loginwindow window and anything above the normal window layers, with
    /// owner, layer and bounds only (no titles or contents). Logged once per lock, so a missed
    /// detection can be fixed from one lock/unlock.
    static func logWindows() {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { log.error("window scan: CGWindowListCopyWindowInfo returned nil"); return }
        for w in list {
            let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard owner == "loginwindow" || layer > 25 else { continue }
            let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
            log.notice("window scan: \(owner, privacy: .public) layer=\(layer, privacy: .public) alpha=\(alpha, privacy: .public) x=\(Int(b.minX), privacy: .public) y=\(Int(b.minY), privacy: .public) w=\(Int(b.width), privacy: .public) h=\(Int(b.height), privacy: .public)")
        }
    }

    /// The screen's frame in CoreGraphics global coordinates (origin top-left of the main display).
    static func cgFrame(of screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let f = screen.frame
        return CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
    }
}

// MARK: - Safeguards against macOS changes

/// The lock-screen feature depends on private macOS behavior that can change in any update.
/// These checks switch it off (with a reason shown in settings) whenever it may no longer be safe:
///  • After a major macOS update (e.g. 26 → 27), until the owner turns it back on, which records
///    the new version as checked.
///  • If Liner died while the lock art was showing (a crash in the private calls, for example), so a
///    broken change can't crash Liner at every lock. Detected with a marker in UserDefaults that's
///    set while the art is up and cleared whenever it comes down, including on a normal quit,
///    logout or shutdown.
///  • If the private SkyLight functions are missing (see `LockScreenArtController.didLock`).
enum LockScreenSafeguards {
    static let showingMarkerKey = "lockScreenArtShowing"
    private static let log = Logger(subsystem: "app.liner.Liner", category: "lockscreen")

    /// Call once at launch, before creating the controller.
    @MainActor
    static func applyAtLaunch(_ settings: AppSettings) {
        let defaults = UserDefaults.standard
        let diedWhileShowing = defaults.bool(forKey: showingMarkerKey)
        defaults.removeObject(forKey: showingMarkerKey)
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

        guard settings.lockScreenArt else { return }

        if diedWhileShowing {
            disable(settings, reason: "Turned off because Liner quit unexpectedly while it was showing on the lock screen. Turn it on to try again.")
        } else if let verified = settings.lockScreenVerifiedOSMajor, verified != major {
            disable(settings, reason: "Turned off after the update to macOS \(major). Turn it on and lock once to check it still looks right.")
        } else if settings.lockScreenVerifiedOSMajor == nil {
            // Turned on before this safeguard existed, and confirmed working on this version.
            settings.lockScreenVerifiedOSMajor = major
        }
    }

    @MainActor
    static func disable(_ settings: AppSettings, reason: String) {
        settings.lockScreenArt = false
        settings.lockScreenDisabledReason = reason
        log.notice("lock screen art switched off: \(reason, privacy: .public)")
    }
}

// MARK: - Controller

@MainActor
final class LockScreenArtController {
    private struct Entry {
        let panel: LockArtPanel
        let screen: NSScreen
        let cutout: LockCutout
    }

    private let spotify: SpotifyController
    private let settings: AppSettings
    private var entries: [Entry] = []
    private var watchdog: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private static let log = Logger(subsystem: "app.liner.Liner", category: "lockscreen")

    init(spotify: SpotifyController, settings: AppSettings) {
        self.spotify = spotify
        self.settings = settings
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didLock() }
        })
        observers.append(dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tearDown(reason: "unlock notification") }
        })
    }

    private func didLock() {
        guard settings.lockScreenArt, entries.isEmpty,
              let snap = spotify.snapshot, snap.track != nil, snap.state != .stopped
        else { return }
        // Mark "showing" BEFORE touching private API, so a crash anywhere from here on is noticed
        // at the next launch (LockScreenSafeguards). Cleared in tearDown.
        UserDefaults.standard.set(true, forKey: LockScreenSafeguards.showingMarkerKey)
        guard let skyLight = SkyLight.shared else {
            UserDefaults.standard.removeObject(forKey: LockScreenSafeguards.showingMarkerKey)
            LockScreenSafeguards.disable(settings, reason: "Turned off: this version of macOS doesn't have the private functions it needs.")
            return
        }

        for screen in NSScreen.screens {
            let cutout = LockCutout()
            cutout.holes = Self.loginUIHoles(on: screen)         // in place from the first frame
            let panel = LockArtPanel(frame: screen.frame)       // the whole screen
            let host = NSHostingView(rootView: LockArtView(spotify: spotify, screenSize: screen.frame.size, cutout: cutout))
            host.sizingOptions = []
            panel.contentView = PassiveContainerView(hosting: host)
            panel.setFrame(screen.frame, display: false)
            let err = skyLight.moveToLockScreenSpace(panel)
            panel.orderFrontRegardless()          // never makeKey: the password field keeps focus
            entries.append(Entry(panel: panel, screen: screen, cutout: cutout))
            Self.log.notice("lock screen panel on \(screen.localizedName, privacy: .public): addWindows=\(err, privacy: .public)")
        }

        // Watchdog: tear down if the session is unlocked (even if the notification was missed),
        // and keep the password cut-out on top of loginwindow's password UI as it appears or moves.
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.updateCutouts(logDiagnostics: true)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if !SessionState.isScreenLocked { self.tearDown(reason: "watchdog: session unlocked"); return }
                self.updateCutouts(logDiagnostics: false)
            }
        }
    }

    private func updateCutouts(logDiagnostics: Bool) {
        if logDiagnostics { LoginWindowScan.logWindows() }
        for e in entries {
            let holes = Self.loginUIHoles(on: e.screen)
            guard holes != e.cutout.holes || logDiagnostics else { continue }
            if holes != e.cutout.holes {
                withAnimation(.easeInOut(duration: 0.3)) { e.cutout.holes = holes }
            }
            if holes.isEmpty {
                Self.log.notice("no login UI on \(e.screen.localizedName, privacy: .public): fully covered")
            }
            for h in holes {
                Self.log.notice("login UI opening on \(e.screen.localizedName, privacy: .public): x=\(Int(h.rect.minX), privacy: .public) y=\(Int(h.rect.minY), privacy: .public) w=\(Int(h.rect.width), privacy: .public) h=\(Int(h.rect.height), privacy: .public)")
            }
        }
    }

    /// A separate loginwindow window if macOS draws one (none on macOS 26), else the measured
    /// avatar + field shapes on the main display, else none (this screen has no login UI).
    private static func loginUIHoles(on screen: NSScreen) -> [LockHole] {
        if let detected = LoginWindowScan.passwordRect(on: screen) {
            return [LockHole(rect: detected.insetBy(dx: -16, dy: -12), cornerRadius: 20)]
        }
        return LoginUIGeometry.showsLoginUI(screen) ? LoginUIGeometry.holes(screenSize: screen.frame.size) : []
    }

    private func tearDown(reason: String) {
        watchdog?.cancel()
        watchdog = nil
        UserDefaults.standard.removeObject(forKey: LockScreenSafeguards.showingMarkerKey)
        guard !entries.isEmpty else { return }
        entries.forEach { $0.panel.orderOut(nil) }
        entries = []
        Self.log.notice("lock screen art removed (\(reason, privacy: .public))")
    }

    /// Normal quit, logout or shutdown (even from the lock screen): not a crash, so clear the marker.
    func appWillTerminate() {
        tearDown(reason: "app terminating")
    }
}

// MARK: - View

/// Art mode for the lock screen, covering the whole screen like idle mode: blurred art backdrop,
/// glass clock, cover with now-playing text (nothing is clickable), and synced lyrics in a second
/// column when available. A soft-edged hole is cut around the system's password UI.
private struct LockArtView: View {
    let spotify: SpotifyController
    let screenSize: CGSize
    let cutout: LockCutout

    var body: some View {
        let palette = spotify.artwork.palette
        let image = spotify.artwork.image
        let h = screenSize.height
        let w = screenSize.width
        let coverSide = min(h * 0.3, 400)
        let lyrics = AppSettings.shared.showLyrics ? spotify.lyrics.lyrics : nil
        ZStack {
            ArtBackdrop(image: image, palette: palette)
            VStack(spacing: 0) {
                ClockHeader(palette: palette, height: h)
                Spacer().frame(height: h * 0.025)
                HStack(alignment: .center, spacing: lyrics == nil ? 0 : w * 0.05) {
                    VStack(spacing: 0) {
                        ArtworkView(image: image, cornerRadius: coverSide * 0.035)
                            .frame(width: coverSide, height: coverSide)
                            .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
                        Spacer().frame(height: h * 0.025)
                        if let track = spotify.snapshot?.track {
                            VStack(spacing: 3) {
                                Text(track.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                Text(track.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .glassEffect(.regular.tint(palette.background.opacity(0.35)),
                                         in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                    }
                    if let lyrics, let snap = spotify.snapshot {
                        LyricsView(lyrics: lyrics, snapshot: snap, palette: palette, fontSize: h * 0.03)
                            .frame(width: min(w * 0.38, 640), height: coverSide + h * 0.025 + 70)
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .animation(.spring(response: 0.6, dampingFraction: 0.9), value: lyrics != nil)
                Spacer(minLength: 0)
            }
            .padding(.top, h * 0.06)
        }
        .mask { CutoutMask(holes: cutout.holes) }   // keep the login UI visible
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
    }
}

/// Opaque everywhere except soft-edged openings over the login UI (none = fully covered).
/// The openings overlap, so the avatar circle and the field strip read as one smooth shape.
private struct CutoutMask: View {
    let holes: [LockHole]

    var body: some View {
        if holes.isEmpty {
            Color.black                      // no login UI on this screen: cover it completely
        } else {
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                ctx.blendMode = .destinationOut
                ctx.addFilter(.blur(radius: 10))
                for h in holes {
                    ctx.fill(Path(roundedRect: h.rect, cornerRadius: h.cornerRadius), with: .color(.black))
                }
            }
        }
    }
}
