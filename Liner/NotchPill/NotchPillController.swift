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
    private let panel = NotchPanel()
    private var hoverTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?

    init(spotify: SpotifyController, settings: AppSettings, openArtMode: @escaping @MainActor () -> Void) {
        self.spotify = spotify
        self.settings = settings

        let root = NotchPillView(spotify: spotify, model: model) { [weak self] hovering in
            self?.hoverChanged(hovering)
        }
        .environment(\.openArtMode, ArtModeAction { [weak self] in
            self?.collapse()          // fold the pill away before art mode covers the screen
            openArtMode()
        })
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []          // we size the window; don't let SwiftUI resize it
        panel.contentView = PassiveContainerView(hosting: host)   // see PassiveContainerView

        layoutForScreen()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.layoutForScreen()
                self?.updateVisibility()
            }
        }
        // Switching Spaces, especially into a full-screen app's Space: re-show the pill so it joins
        // that Space. canJoinAllSpaces + fullScreenAuxiliary alone left it off full-screen Chrome's
        // Space (window list showed onscreen=false there).
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rejoinActiveSpace() }
        }
        observeVisibility()
        #if DEBUG
        installDebugHooks()
        #endif
    }

    private var spaceObserver: NSObjectProtocol?

    private func rejoinActiveSpace() {
        guard panel.isVisible else { return }
        let before = panel.isOnActiveSpace
        if !before { panel.orderFrontRegardless() }
        Self.log.notice("space changed: pill on active space before=\(before, privacy: .public) after=\(self.panel.isOnActiveSpace, privacy: .public)")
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
    }
    #endif

    // MARK: - Visibility

    private var shouldShow: Bool {
        guard settings.showNotchPill, model.geometry != nil,
              let snap = spotify.snapshot, snap.track != nil, snap.state != .stopped
        else { return false }
        return true
    }

    /// Re-arms itself after every change to whatever `shouldShow` reads.
    private func observeVisibility() {
        withObservationTracking {
            _ = shouldShow
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeVisibility() }
        }
        updateVisibility()
    }

    private func updateVisibility() {
        if shouldShow {
            guard !panel.isVisible else { return }
            model.isExpanded = false
            setFrame(expanded: false)
            panel.orderFrontRegardless()
        } else if panel.isVisible {
            hoverTask?.cancel()
            model.isExpanded = false
            panel.orderOut(nil)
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
        panel.setFrame(geo.frame(for: size), display: true)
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
