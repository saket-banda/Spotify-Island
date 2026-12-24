import AppKit
import SwiftUI

/// Borderless, non-activating panel that sits above the menu bar at the notch.
/// It never becomes key or main, so it never steals focus from the app you're using.
final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: true)
        isFloatingPanel = true
        // mainMenu + 3 (27): above the menu bar AND above the strip full-screen Chrome keeps at the
        // top of the screen (layer 26, which covered the pill at .statusBar = 25). Menus opened
        // from the menu bar (popUpMenu, 101) still draw above the pill.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false     // the controller replaces panels; ARC owns them
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets the first click on a control work even though the panel is never key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Plain container used as the panel's contentView. The SwiftUI host is a subview
/// that stretches with it.
///
/// Don't make the NSHostingView the contentView directly. Over the notch, every resize
/// changes the safe-area insets, SwiftUI re-lays out and resizes the window again, and
/// AppKit eventually throws NSGenericException (too many Update Constraints passes).
/// That was the phase (b) launch crash.
final class PassiveContainerView: NSView {
    init(hosting: NSView) {
        super.init(frame: .zero)
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = bounds
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Where the notch is on a given screen. Screens without a notch get a
/// notch-less pill centered in the menu bar.
struct NotchGeometry: Equatable {
    let screenFrame: CGRect
    let notchWidth: CGFloat
    let barHeight: CGFloat
    let hasNotch: Bool

    init(screen: NSScreen) {
        screenFrame = screen.frame
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            hasNotch = true
            notchWidth = screen.frame.width - left.width - right.width
            barHeight = top
        } else {
            hasNotch = false
            notchWidth = 0
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            barHeight = menuBar > 0 ? menuBar : 24
        }
    }

    /// Prefer the built-in display (the one with a notch); otherwise the main screen.
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    /// Width of each "ear" beside the notch in the collapsed pill.
    var earWidth: CGFloat { barHeight + 14 }

    var collapsedSize: CGSize {
        CGSize(width: notchWidth + 2 * earWidth, height: barHeight)
    }

    var expandedSize: CGSize {
        CGSize(width: max(notchWidth + 2 * earWidth, 400),
               height: barHeight + NotchPillView.cardHeight)
    }

    /// Top-centered frame of the given size, in AppKit screen coordinates.
    func frame(for size: CGSize) -> CGRect {
        CGRect(x: screenFrame.midX - size.width / 2,
               y: screenFrame.maxY - size.height,
               width: size.width,
               height: size.height)
    }
}
