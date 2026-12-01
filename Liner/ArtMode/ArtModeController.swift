import AppKit
import SwiftUI
import os

/// Borderless full-screen window above everything (including the menu bar and the notch pill).
final class ArtModeWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    // Borderless windows can't become key by default; art mode needs keys (Esc, space, arrows).
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Shows and hides art mode. Opened by the user (cover click, right-click menu).
/// Phase (e) will also open it when the Mac is idle.
///
/// Keys while showing: Esc closes, Space plays/pauses, ← / → skip, L toggles lyrics.
/// Clicking the background closes. Focus goes back to the app that was in front before.
@MainActor
final class ArtModeController {
    private let spotify: SpotifyController
    private var window: ArtModeWindow?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var hideTask: Task<Void, Never>?
    private(set) var isShowing = false

    private static let log = Logger(subsystem: "app.liner.Liner", category: "artmode")

    init(spotify: SpotifyController) {
        self.spotify = spotify
        #if DEBUG
        installDebugHooks()
        #endif
    }

    func toggle() { isShowing ? hide() : show() }

    func show() {
        guard !isShowing else { return }
        // The screen the mouse is on, so it opens where you're looking.
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }

        hideTask?.cancel()
        window?.orderOut(nil)

        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front

        let w = ArtModeWindow(screen: screen)
        let root = ArtModeView(spotify: spotify) { [weak self] in self?.hide() }
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []                              // the window is sized by us, never by SwiftUI
        w.contentView = PassiveContainerView(hosting: host)  // avoids the safe-area layout loop (see NotchPanel)
        w.setFrame(screen.frame, display: false)
        w.alphaValue = 0
        window = w
        isShowing = true

        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            w.animator().alphaValue = 1
        }
        NSCursor.setHiddenUntilMouseMoves(true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return handled ? nil : event
        }
        Self.log.notice("art mode shown on \(screen.localizedName, privacy: .public) \(Int(screen.frame.width), privacy: .public)x\(Int(screen.frame.height), privacy: .public)")
    }

    func hide() {
        guard isShowing, let w = window else { return }
        isShowing = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            w.animator().alphaValue = 0
        }
        // Remove the window after the fade (a Task rather than a completion handler, for the
        // same reliability reason as the notch pill).
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, let self, !self.isShowing else { return }
            w.orderOut(nil)
            if self.window === w { self.window = nil }
        }
        previousApp?.activate()
        previousApp = nil
        Self.log.notice("art mode hidden")
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: hide()                       // Esc
        case 49: spotify.playPause()          // Space
        case 123: spotify.previousTrack()     // ←
        case 124: spotify.nextTrack()         // →
        case 37: AppSettings.shared.showLyrics.toggle()   // L: lyrics on/off
        default: return false
        }
        return true
    }

    #if DEBUG
    /// Debug builds only: `app.liner.debug.artmode` toggles art mode from Terminal.
    private var debugObserver: NSObjectProtocol?

    private func installDebugHooks() {
        debugObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("app.liner.debug.artmode"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.toggle() }
        }
    }
    #endif
}
