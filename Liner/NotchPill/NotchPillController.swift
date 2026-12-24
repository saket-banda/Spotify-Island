import AppKit
import SwiftUI
import Observation
import os

/// Shows the notch pill while Spotify has a track loaded (playing or paused),
/// hides it otherwise, and expands it on hover.
///
/// The window is always exactly the size of the pill's current state: it grows
/// before the expand animation and shrinks after the collapse animation, so the
/// invisible part of the panel never blocks clicks on the menu bar or windows below.
@MainActor
final class NotchPillController {
    private let spotify: SpotifyController
    private let settings: AppSettings
    private let model = NotchPillModel()
    private var panel = NotchPanel()     // replaced on every show, see showFreshPanel
    private let container: PassiveContainerView
    private var hoverTask: Task<Void, Never>?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var settleTask: Task<Void, Never>?

    init(spotify: SpotifyController, settings: AppSettings, openArtMode: @escaping @MainActor () -> Void) {
        self.spotify = spotify
        self.settings = settings

        // The root view needs `self` for its callbacks, so they go through a box filled in below.
        let callbacks = Callbacks()
        let root = NotchPillView(spotify: spotify, model: model) { callbacks.hover?($0) }
            .environment(\.openArtMode, ArtModeAction { callbacks.artMode?() })
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []          // we size the window; don't let SwiftUI resize it
        container = PassiveContainerView(hosting: host)   // see PassiveContainerView
        callbacks.hover = { [weak self] in self?.hoverChanged($0) }
        callbacks.artMode = { [weak self] in
            self?.collapse()             // fold the pill away before art mode covers the screen
            openArtMode()
        }

        layoutForScreen()
        let workspace = NSWorkspace.shared.notificationCenter
        recheck(on: NSApplication.didChangeScreenParametersNotification, from: .default, reason: "displays changed")
        recheck(on: NSWorkspace.activeSpaceDidChangeNotification, from: workspace, reason: "space changed")
        recheck(on: NSWorkspace.didWakeNotification, from: workspace, reason: "woke from sleep")
        recheck(on: NSWorkspace.screensDidWakeNotification, from: workspace, reason: "screens woke")
        recheck(on: NSWorkspace.sessionDidBecomeActiveNotification, from: workspace, reason: "session active")
        recheck(on: .init("com.apple.screenIsUnlocked"), from: DistributedNotificationCenter.default(), reason: "unlocked")
        observeVisibility()
        #if DEBUG
        installDebugHooks()
        #endif
    }

    @MainActor private final class Callbacks {
        var hover: ((Bool) -> Void)?
        var artMode: (() -> Void)?
    }

    // MARK: - Rechecks

    private func recheck(on name: Notification.Name, from center: NotificationCenter, reason: String) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheck(reason) }
        }
        observers.append((center, token))
    }

    /// Check now, and once more after the Space or display change has settled.
    private func recheck(_ reason: String) {
        verify(reason)
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.verify("\(reason), 1s later")
        }
    }

    /// Put the pill where it belongs: right visibility, right screen position, and on the active Space.
    private func verify(_ reason: String) {
        guard !SessionState.isScreenLocked else { return }   // the unlock notification rechecks
        layoutForScreen()
        updateVisibility(reason)
        if shouldShow, !panel.isOnActiveSpace {
            logState("\(reason): missing from the active Space, rebuilding")
            showFreshPanel()
        }
        logState(reason)
    }

    /// Show the pill in a brand-new window.
    ///
    /// When any app leaves full screen, the Dock takes *hidden* windows off every full-screen Space, and
    /// macOS never puts that window back: not with orderFront, not with orderOut + orderFront, not by
    /// setting collectionBehavior again. So a pill hidden while Spotify was closed came back on the desktop
    /// only. A new window joins every Space, so never re-show an old one.
    private func showFreshPanel() {
        hoverTask?.cancel()
        shrinkTask?.cancel()
        model.isExpanded = false
        let old = panel
        old.contentView = nil
        panel = NotchPanel()
        panel.contentView = container
        setFrame(expanded: false)
        panel.orderFrontRegardless()
        old.close()
    }

    /// One line with everything needed to tell "hidden on purpose", "on the wrong Space", "covered"
    /// and "off the screen" apart.
    private func logState(_ reason: String) {
        let f = panel.frame
        let frame = "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
        let screen = panel.screen?.localizedName ?? "none"
        let occluded = !panel.occlusionState.contains(.visible)
        Self.log.notice("pill [\(reason, privacy: .public)] want=\(self.wantReason, privacy: .public) isVisible=\(self.panel.isVisible, privacy: .public) onActiveSpace=\(self.panel.isOnActiveSpace, privacy: .public) occluded=\(occluded, privacy: .public) window=\(self.panel.windowNumber, privacy: .public) level=\(self.panel.level.rawValue, privacy: .public) frame=\(frame, privacy: .public) screen=\(screen, privacy: .public)")
    }

    #if DEBUG
    /// Debug builds only: expand or collapse the pill from Terminal, to test the resize
    /// path without a mouse. Example:
    ///   swift -e 'import Foundation; DistributedNotificationCenter.default().postNotificationName(.init("app.liner.debug.expand"), object: nil, deliverImmediately: true)'
    private var debugObservers: [NSObjectProtocol] = []

    private func installDebugHooks() {
        let dnc = DistributedNotificationCenter.default()
        debugObservers.append(dnc.addObserver(forName: .init("app.liner.debug.expand"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.expand() }
        })
        debugObservers.append(dnc.addObserver(forName: .init("app.liner.debug.collapse"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.collapse() }
        })
        // Hides / shows the pill like Spotify quitting and reopening would (for the full-screen Space test).
        debugObservers.append(dnc.addObserver(forName: .init("app.liner.debug.togglepill"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settings.showNotchPill.toggle() }
        })
    }
    #endif

    // MARK: - Visibility

    /// nil = show the pill; otherwise why it's hidden.
    private var hiddenBecause: String? {
        if !settings.showNotchPill { return "turned off in settings" }
        if model.geometry == nil { return "no screen" }
        guard let snap = spotify.snapshot else { return "Spotify not connected" }
        if snap.track == nil { return "no track" }
        if snap.state == .stopped { return "Spotify stopped" }
        return nil
    }

    private var shouldShow: Bool { hiddenBecause == nil }
    private var wantReason: String { hiddenBecause.map { "hidden (\($0))" } ?? "shown" }

    /// Re-arms itself after every change to whatever `shouldShow` reads.
    private func observeVisibility() {
        withObservationTracking {
            _ = shouldShow
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeVisibility() }
        }
        updateVisibility("state changed")
    }

    private func updateVisibility(_ reason: String) {
        if shouldShow {
            guard !panel.isVisible else { return }
            showFreshPanel()
            logState("\(reason) → shown")
        } else if panel.isVisible {
            hoverTask?.cancel()
            model.isExpanded = false
            panel.orderOut(nil)
            logState("\(reason) → hidden")
        }
    }

    // MARK: - Layout

    private func layoutForScreen() {
        guard let screen = NotchGeometry.preferredScreen() else { model.geometry = nil; return }
        let geo = NotchGeometry(screen: screen)
        if geo != model.geometry { model.geometry = geo }
        setFrame(expanded: model.isExpanded)
    }

    private func setFrame(expanded: Bool) {
        guard let geo = model.geometry else { return }
        let size = expanded ? geo.expandedSize : geo.collapsedSize
        let target = geo.frame(for: size)
        guard panel.frame != target else { return }
        panel.setFrame(target, display: true)
        Self.log.notice("setFrame expanded=\(expanded, privacy: .public) size=\(Int(size.width), privacy: .public)x\(Int(size.height), privacy: .public) actual=\(Int(self.panel.frame.width), privacy: .public)x\(Int(self.panel.frame.height), privacy: .public)")
    }

    private static let log = Logger(subsystem: "app.liner.Liner", category: "notch")

    // MARK: - Hover

    private func hoverChanged(_ hovering: Bool) {
        Self.log.notice("hover \(hovering, privacy: .public)")
        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            // Small delays: don't pop open when the cursor just passes by,
            // and don't snap shut when it briefly slips off the edge.
            try? await Task.sleep(for: hovering ? .milliseconds(120) : .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            hovering ? self.expand() : self.collapse()
        }
    }

    private func expand() {
        guard !model.isExpanded, panel.isVisible else { return }
        shrinkTask?.cancel()
        setFrame(expanded: true)
        withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
            model.isExpanded = true
        }
    }

    private func collapse() {
        guard model.isExpanded else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
            model.isExpanded = false
        }
        // Shrink the window once the animation has visibly finished. Don't use
        // withAnimation's completion: it never fires in this non-key panel, which
        // left the window stuck at the expanded size and blocking clicks under it.
        shrinkTask?.cancel()
        shrinkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled, let self, !self.model.isExpanded else { return }
            self.setFrame(expanded: false)
        }
    }

    private var shrinkTask: Task<Void, Never>?
}
