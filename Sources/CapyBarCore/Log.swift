import os

/// CapyBar's unified log: `log show --predicate 'subsystem == "app.capybar.CapyBar"'`.
package enum Log {
    package static let subsystem = "app.capybar.CapyBar"

    package static func logger(_ category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }
}

/// Markers that `scripts/check-reliability.sh` reads from the log on a real Mac. The
/// sentence around each marker is for people and may change; the marker may not, or the
/// script stops seeing what happened. A test checks that every marker the script looks
/// for is one of these.
package enum LogEvent: String, CaseIterable, Sendable {
    /// MenuBarAgent has a new pid.
    case agentRestarted = "agent.restarted"
    /// The keeper will send the restriction again (`trigger=`).
    case keeperScheduled = "keeper.scheduled"
    /// Nothing hidden is running, so there is nothing to send again (`trigger=`).
    case keeperSkipped = "keeper.skipped"
    /// The restriction holds again (`trigger=`, `attempt=`).
    case keeperRestored = "keeper.restored"
    /// Every resend was refused; the icons stay visible (`trigger=`, `attempts=`).
    case keeperGaveUp = "keeper.gave-up"
    case activationRequested = "activation.requested"
    /// MenuBarAgent accepted an activation (`id=`).
    case activationConfirmed = "activation.confirmed"
    /// MenuBarAgent refused an activation or did not answer (`id=`).
    case activationFailed = "activation.failed"
    case restrictionCleared = "restriction.cleared"

    /// `[event=keeper.restored trigger=woke attempt=2]`: the marker and its details.
    package func tag(_ details: String = "") -> String {
        details.isEmpty ? "[event=\(rawValue)]" : "[event=\(rawValue) \(details)]"
    }
}
