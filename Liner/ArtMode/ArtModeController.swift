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

/// Shows and hides art mode.
///
/// - `.manual` (cover click / "Open Art Mode" in settings): on the screen under the mouse.
///   Keys: Esc closes, Space plays/pauses, ← / → skip, L toggles lyrics. A background click closes it.
/// - `.idle` (IdleWatcher): on every screen. Any key, click or mouse movement closes it.
///
/// Focus goes back to the app that was in front before.
@MainActor
final class ArtModeController {
    enum Mode { case manual, idle }

    private let spotify: SpotifyController
    private var windows: [ArtModeWindow] = []
    private var mode: Mode = .manual
    private var keyMonitor: Any?
    private var inputWatch: Task<Void, Never>?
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

    func show(mode: Mode = .manual) {
        guard !isShowing else { return }
        let screens: [NSScreen]
        switch mode {
        case .manual:
            let mouse = NSEvent.mouseLocation
            guard let s = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
            else { return }
            screens = [s]
        case .idle:
            screens = NSScreen.screens
        }
        guard !screens.isEmpty else { return }

        hideTask?.cancel()
        windows.forEach { $0.orderOut(nil) }
        windows = []

        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front
        self.mode = mode
        isShowing = true

        for screen in screens {
            let w = ArtModeWindow(screen: screen)
            let root = ArtModeView(spotify: spotify) { [weak self] in self?.hide() }
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []                              // the window is sized by us, never by SwiftUI
            w.contentView = PassiveContainerView(hosting: host)  // avoids the safe-area layout loop (see NotchPanel)
            w.setFrame(screen.frame, display: false)
            w.alphaValue = 0
            windows.append(w)
        }

        // Activate so keys come to us, not the app underneath (a key press that dismisses the
        // idle overlay must not also type into someone's document).
        NSApp.activate()
        windows.first?.makeKeyAndOrderFront(nil)
        windows.dropFirst().forEach { $0.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = mode == .idle ? 0.8 : 0.35
            windows.forEach { $0.animator().alphaValue = 1 }
        }
        NSCursor.setHiddenUntilMouseMoves(true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return handled ? nil : event
        }
        if mode == .idle { watchForInput() }

        Self.log.notice("art mode shown (\(mode == .idle ? "idle" : "manual", privacy: .public)) on \(screens.count, privacy: .public) screen(s)")
    }

    func hide() {
        guard isShowing else { return }
        isShowing = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        inputWatch?.cancel()
        inputWatch = nil

        let closing = windows
        windows = []
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            closing.forEach { $0.animator().alphaValue = 0 }
        }
        // Remove the windows after the fade (a Task rather than a completion handler, for the
        // same reliability reason as the notch pill).
        hideTask = Task {
            try? await Task.sleep(for: .milliseconds(280))
            closing.forEach { $0.orderOut(nil) }
        }
        previousApp?.activate()
        previousApp = nil
        Self.log.notice("art mode hidden")
    }

    /// Close only if it was opened by the idle watcher (e.g. the Mac is locking).
    func hideIfIdle() {
        if isShowing && mode == .idle { hide() }
    }

    /// Idle mode: any input at all closes it. Keys are caught by the key monitor; mouse
    /// movement doesn't produce events for a non-tracking window, so poll the idle timer.
    private func watchForInput() {
        let shownAt = Date.now
        inputWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.isShowing else { return }
                // Ignore the first moment so the fade-in itself can't count as "input".
                if Date.now.timeIntervalSince(shownAt) > 1, SessionState.secondsSinceInput() < 0.5 {
                    self.hide()
                    return
                }
            }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if mode == .idle {             // any key just wakes it up
            hide()
            return true
        }
        switch event.keyCode {
        case 53: hide()                                    // Esc
        case 49: spotify.playPause()                       // Space
        case 123: spotify.previousTrack()                  // ←
        case 124: spotify.nextTrack()                      // →
        case 37: AppSettings.shared.showLyrics.toggle()    // L: lyrics on/off
        default: return false
        }
        return true
    }

    #if DEBUG
    /// Debug builds only: `app.liner.debug.artmode` toggles manual art mode;
    /// `app.liner.debug.idle` opens idle mode as if the idle delay had passed.
    private var debugObservers: [NSObjectProtocol] = []

    private func installDebugHooks() {
        let dnc = DistributedNotificationCenter.default()
        debugObservers.append(dnc.addObserver(forName: .init("app.liner.debug.artmode"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.toggle() }
        })
        debugObservers.append(dnc.addObserver(forName: .init("app.liner.debug.idle"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(mode: .idle) }
        })
    }
    #endif
}
