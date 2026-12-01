import AppKit
import SwiftUI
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
//  • The bottom quarter of each screen is left uncovered so the system's password field and
//    Touch ID prompt stay visible.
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
        isOpaque = false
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

// MARK: - Controller

@MainActor
final class LockScreenArtController {
    private let spotify: SpotifyController
    private let settings: AppSettings
    private var panels: [LockArtPanel] = []
    private var watchdog: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private static let log = Logger(subsystem: "app.liner.Liner", category: "lockscreen")

    /// Fraction of each screen's height, from the bottom, that is never covered.
    static let uncoveredBottom: CGFloat = 0.25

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
        guard settings.lockScreenArt, panels.isEmpty,
              let snap = spotify.snapshot, snap.track != nil, snap.state != .stopped
        else { return }
        guard let skyLight = SkyLight.shared else {
            Self.log.error("lock screen art unavailable: SkyLight could not be loaded on this macOS")
            return
        }

        for screen in NSScreen.screens {
            let f = screen.frame
            let cut = (f.height * Self.uncoveredBottom).rounded()
            let frame = NSRect(x: f.minX, y: f.minY + cut, width: f.width, height: f.height - cut)
            let panel = LockArtPanel(frame: frame)
            let host = NSHostingView(rootView: LockArtView(spotify: spotify, screenHeight: f.height))
            host.sizingOptions = []
            panel.contentView = PassiveContainerView(hosting: host)
            panel.setFrame(frame, display: false)
            let err = skyLight.moveToLockScreenSpace(panel)
            panel.orderFrontRegardless()          // never makeKey: the password field keeps focus
            panels.append(panel)
            Self.log.notice("lock screen panel on \(screen.localizedName, privacy: .public): addWindows=\(err, privacy: .public)")
        }

        // Watchdog: if the session is unlocked and we somehow missed the notification, tear down.
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if !SessionState.isScreenLocked { self.tearDown(reason: "watchdog: session unlocked"); return }
            }
        }
    }

    private func tearDown(reason: String) {
        watchdog?.cancel()
        watchdog = nil
        guard !panels.isEmpty else { return }
        panels.forEach { $0.orderOut(nil) }
        panels = []
        Self.log.notice("lock screen art removed (\(reason, privacy: .public))")
    }
}

// MARK: - View

/// Art mode for the lock screen: same backdrop, glass clock and cover, with now-playing text
/// instead of buttons (nothing on the lock screen is clickable). The backdrop fades out at the
/// bottom edge into the uncovered strip where the system's password field is.
private struct LockArtView: View {
    let spotify: SpotifyController
    /// Full screen height, so sizes match art mode even though the panel is shorter.
    let screenHeight: CGFloat

    var body: some View {
        let palette = spotify.artwork.palette
        let image = spotify.artwork.image
        let h = screenHeight
        let coverSide = min(h * 0.3, 400)
        ZStack {
            ArtBackdrop(image: image, palette: palette)
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.82),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            VStack(spacing: 0) {
                ClockHeader(palette: palette, height: h)
                Spacer().frame(height: h * 0.025)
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
                Spacer(minLength: 0)
            }
            .padding(.top, h * 0.06)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
    }
}
