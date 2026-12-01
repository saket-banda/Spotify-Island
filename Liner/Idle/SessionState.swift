import AppKit
import CoreGraphics
import IOKit.pwr_mgt
import os

/// Read-only questions about the user session, used to decide whether showing the idle art
/// overlay is appropriate. Nothing here changes system state or holds power assertions.
enum SessionState {
    /// Seconds since the last keyboard, mouse or trackpad input from the user.
    static func secondsSinceInput() -> Double {
        // ~0 = "any input event type"
        CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                eventType: CGEventType(rawValue: ~0)!)
    }

    /// True while the lock screen is up.
    static var isScreenLocked: Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? ((dict["CGSSessionScreenIsLocked"] as? Int) == 1)
    }

    /// True when the main display is asleep.
    static var displayIsAsleep: Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    /// True when some other app (not Spotify, not Liner) is keeping the display awake, which
    /// usually means a video or a presentation is on screen, so the overlay shouldn't cover it.
    static func otherAppKeepsDisplayAwake() -> Bool {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let byPID = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        let ignored = Set([getpid()] + NSRunningApplication
            .runningApplications(withBundleIdentifier: SpotifyController.bundleID).map(\.processIdentifier))
        for (pid, assertions) in byPID where !ignored.contains(pid.int32Value) {
            for a in assertions {
                let type = a[kIOPMAssertionTypeKey] as? String
                if type == kIOPMAssertionTypePreventUserIdleDisplaySleep || type == "NoDisplaySleepAssertion" {
                    log.debug("display kept awake by pid \(pid.int32Value, privacy: .public)")
                    return true
                }
            }
        }
        return false
    }

    private static let log = Logger(subsystem: "app.liner.Liner", category: "idle")
}
