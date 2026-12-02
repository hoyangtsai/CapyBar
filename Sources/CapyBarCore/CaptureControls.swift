import AppKit
import ApplicationServices
import os

private let logger = Log.logger("capture")

/// How opening the camera and microphone menu ended.
public enum CaptureMenuOutcome: String, Sendable, Equatable {
    case opened
    /// The pill never showed up: nothing uses a camera or microphone any more, or
    /// MenuBarAgent didn't draw it.
    case pillMissing
    /// The pill was pressed but no menu appeared.
    case noResponse
}

/// What asking for a lift got.
public enum CaptureLift: Sendable, Equatable {
    case lifted
    /// Nothing is hidden: the pill is in the menu bar anyway.
    case nothingHeld
    /// The restriction waits for MenuBarAgent (a resend, the end of a clock lift): ask again.
    case busy
}

/// What opening the menu needs from the system. `SystemCaptureEnvironment` does the real
/// work; tests script the answers.
package protocol CaptureMenuEnvironment: AnyObject {
    associatedtype Pill
    /// The pill as drawn right now, nil while hidden or not shown at all.
    func findPill() -> Pill?
    func press(_ pill: Pill) -> Bool
    /// Where the pill is (global, top-left origin), nil when it can't be read.
    func frame(of pill: Pill) -> CGRect?
    /// Windows a menu of the pill could be, with their frames (global, top-left origin):
    /// Control Center's and MenuBarAgent's above the normal window layer.
    func menuWindows() -> [CGWindowID: CGRect]
    /// Lets every icon show for a moment.
    func lift() -> CaptureLift
    func restore()
    func pause(_ seconds: TimeInterval)
    func now() -> TimeInterval
}

/// Opens the menu of macOS's camera and microphone pill (preview, Portrait, Studio
/// Light, Mic Mode…) from the panel.
///
/// While any restriction is held MenuBarAgent hides the pill, so the restriction is
/// lifted until the menu closes. The menu would stay open if icons hid at once (measured
/// on macOS 27.2), but icons vanishing while the user looks at the menu reads as a bug.
/// Where the pill stays visible under a restriction (reported for 27.3) it is pressed
/// without a lift.
///
/// Polls only while it opens the menu and, when it lifted, while the menu is on screen.
package struct CaptureMenuEngine<Env: CaptureMenuEnvironment> {
    /// How long the pill may take to show up after a lift (measured ~0.15 s).
    static var pillTimeout: TimeInterval { 1.0 }
    /// How long the menu may take to appear after a press (measured ~0.1 s).
    static var openTimeout: TimeInterval { 0.6 }
    static var pollInterval: TimeInterval { 0.03 }
    /// While lifted, how often the open menu is looked for, and for how long at most.
    static var closePoll: TimeInterval { 0.1 }
    package static var closeTimeout: TimeInterval { CaptureControls.closeTimeout }
    static var maxPresses: Int { 2 }
    /// How long a busy restriction is waited for (MenuBarAgent answers in ~0.05 s).
    static var liftRetry: TimeInterval { 0.5 }
    /// How far below the pill the menu's top edge may be, and how far to its side the
    /// menu may start, as for other apps' menus (`ItemPresser`).
    static var menuVerticalSlack: CGFloat { 24 }
    static var menuHorizontalSlack: CGFloat { 200 }

    /// A new window is the pill's menu only if it hangs right under the pill. Icons the
    /// lift brings back are windows of the bar itself, and may show up after the press:
    /// taken for the menu, they would keep every icon shown until the close timeout.
    /// Without the pill's frame any new window counts.
    package static func isMenu(_ window: CGRect, under pill: CGRect?) -> Bool {
        guard let pill else { return true }
        let hangsUnder = window.minY >= pill.maxY - 2 && window.minY <= pill.maxY + menuVerticalSlack
        let near = window.insetBy(dx: -menuHorizontalSlack, dy: 0).contains(CGPoint(x: pill.midX, y: window.midY))
        return hangsUnder && near
    }

    let env: Env

    package init(env: Env) {
        self.env = env
    }

    /// Opens the menu and reports how that went as soon as it's known. When it lifted the
    /// restriction and the menu opened, icons stay shown until the menu closes, so they
    /// don't vanish under the pointer; then it hides them again and returns.
    package func run(report: (CaptureMenuOutcome) -> Void) {
        var lifted = false
        defer { if lifted { env.restore() } }
        let (outcome, menu) = open(lifted: &lifted)
        report(outcome)
        if lifted, let menu { waitUntilClosed(menu) }
    }

    /// The outcome, and the menu's windows once it opened.
    private func open(lifted: inout Bool) -> (CaptureMenuOutcome, Set<CGWindowID>?) {
        if env.findPill() == nil {
            lifted = lift()
            guard waitForPill() else { return (.pillMissing, nil) }
        }
        // Taken after the lift, so windows the lift itself brought up aren't the menu. One
        // snapshot for all presses, so a menu opened late by the first still counts as new.
        let before = Set(env.menuWindows().keys)
        var anchor: CGRect?
        for press in 0..<Self.maxPresses {
            // Looked up again before each press: a press during a re-layout is refused.
            let pill = env.findPill()
            // A menu opened late by the previous press, maybe during that lookup: never
            // press on top of it (a second press would close it). Looked for right before.
            if press > 0, let menu = newMenu(excluding: before, under: anchor) { return (.opened, menu) }
            guard let pill else { return (.pillMissing, nil) }
            anchor = env.frame(of: pill)
            guard env.press(pill) else { continue }
            if let menu = waitForMenu(excluding: before, under: anchor) { return (.opened, menu) }
        }
        return (.noResponse, nil)
    }

    /// Until none of the menu's windows is on screen, or `closeTimeout`.
    private func waitUntilClosed(_ menu: Set<CGWindowID>) {
        let deadline = env.now() + Self.closeTimeout
        while !menu.isDisjoint(with: env.menuWindows().keys) {
            guard env.now() < deadline else { return }
            env.pause(Self.closePoll)
        }
    }

    /// True once lifted; false when nothing is held, or still busy after `liftRetry`.
    private func lift() -> Bool {
        let deadline = env.now() + Self.liftRetry
        while true {
            switch env.lift() {
            case .lifted: return true
            case .nothingHeld: return false
            case .busy:
                guard env.now() < deadline else { return false }
                env.pause(Self.pollInterval)
            }
        }
    }

    private func waitForPill() -> Bool {
        let deadline = env.now() + Self.pillTimeout
        while env.findPill() == nil {
            guard env.now() < deadline else { return false }
            env.pause(Self.pollInterval)
        }
        return true
    }

    /// The windows that appeared under the pill since `before`, nil if none within
    /// `openTimeout`.
    private func waitForMenu(excluding before: Set<CGWindowID>, under pill: CGRect?) -> Set<CGWindowID>? {
        let deadline = env.now() + Self.openTimeout
        while true {
            if let menu = newMenu(excluding: before, under: pill) { return menu }
            guard env.now() < deadline else { return nil }
            env.pause(Self.pollInterval)
        }
    }

    /// The windows under the pill that weren't in `before`, nil if none right now.
    private func newMenu(excluding before: Set<CGWindowID>, under pill: CGRect?) -> Set<CGWindowID>? {
        let new = env.menuWindows().filter { !before.contains($0.key) && Self.isMenu($0.value, under: pill) }
        return new.isEmpty ? nil : Set(new.keys)
    }
}

/// How macOS's camera and microphone pill is found in MenuBarAgent's extras bar.
package enum CapturePill {
    static let id = "com.apple.menuextra.audiovideo"
    /// The pill's identifier from macOS 27.3 on (reported), with a per-pill suffix.
    static let prefix = "av-module-pill-"

    package static func matches(_ identifier: String?) -> Bool {
        guard let identifier else { return false }
        return identifier == id || identifier.hasPrefix(prefix)
    }
}

/// The real pill, restriction and windows.
final class SystemCaptureEnvironment: CaptureMenuEnvironment, @unchecked Sendable {

    static let controlCenterID = "com.apple.controlcenter"
    static let messagingTimeout: Float = 0.5

    private let liftOnMain: @MainActor @Sendable () -> CaptureLift
    private let restoreOnMain: @MainActor @Sendable () -> Void

    init(lift: @escaping @MainActor @Sendable () -> CaptureLift, restore: @escaping @MainActor @Sendable () -> Void) {
        liftOnMain = lift
        restoreOnMain = restore
    }

    /// bar > group > menu extra, in MenuBarAgent's extras bar: the copy that takes a press.
    func findPill() -> AXUIElement? {
        guard let pid = MenuBarAgentWatch.currentPID() else { return nil }
        let agent = MenuBarScanner.application(pid, timeout: Self.messagingTimeout)
        guard let bar = MenuBarScanner.elementAttribute(agent, MenuBarScanner.extrasMenuBar) else { return nil }
        // Every element answers within the timeout: a stalled MenuBarAgent must not keep
        // icons shown for the default of several seconds per read.
        AXUIElementSetMessagingTimeout(bar, Self.messagingTimeout)
        for group in MenuBarScanner.elementsAttribute(bar, kAXChildrenAttribute) {
            AXUIElementSetMessagingTimeout(group, Self.messagingTimeout)
            let items = MenuBarScanner.elementsAttribute(group, kAXChildrenAttribute)
            for item in items { AXUIElementSetMessagingTimeout(item, Self.messagingTimeout) }
            for element in [group] + items
            where CapturePill.matches(MenuBarScanner.stringAttribute(element, kAXIdentifierAttribute)) {
                // A pill still being laid out has no size yet.
                if let frame = MenuBarScanner.frame(of: element), frame.width > 0 { return element }
            }
        }
        return nil
    }

    func press(_ pill: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(pill, Self.messagingTimeout)
        return AXUIElementPerformAction(pill, kAXPressAction as CFString) == .success
    }

    func frame(of pill: AXUIElement) -> CGRect? {
        MenuBarScanner.frame(of: pill)
    }

    func menuWindows() -> [CGWindowID: CGRect] {
        let owners = Set(
            [Self.controlCenterID, MenuBarAgentWatch.bundleID].flatMap {
                NSRunningApplication.runningApplications(withBundleIdentifier: $0).map(\.processIdentifier)
            })
        let windows = ItemPresser.onScreenWindows().filter { owners.contains($0.pid) && $0.layer > 0 }
        return Dictionary(windows.map { ($0.id, $0.bounds) }, uniquingKeysWith: { first, _ in first })
    }

    /// Off the main thread, so waiting for the main actor here cannot deadlock.
    func lift() -> CaptureLift {
        let lift = liftOnMain
        return DispatchQueue.main.sync { MainActor.assumeIsolated { lift() } }
    }

    func restore() {
        let restore = restoreOnMain
        DispatchQueue.main.sync { MainActor.assumeIsolated { restore() } }
    }

    func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }
}

/// Opens the camera and microphone menu off the main thread and reports on the main
/// actor once it opened or failed. The caller keeps it busy until the completion runs;
/// a lift it made may outlast that, until the menu closes.
public enum CaptureControls {

    /// A lift for a menu still open after this long ends anyway.
    public static let closeTimeout: TimeInterval = 600

    /// `lift` lets every icon show and says how that went; `restore` hides them again,
    /// unless that lift already ended (the caller decides: another lift, maybe of a later
    /// opening, may be on now). Each opening gets its own pair, so it can tell its lift.
    public static func open(
        lift: @escaping @MainActor @Sendable () -> CaptureLift,
        restore: @escaping @MainActor @Sendable () -> Void,
        completion: @escaping @MainActor @Sendable (CaptureMenuOutcome) -> Void
    ) {
        let env = SystemCaptureEnvironment(lift: lift, restore: restore)
        // A queue per opening: the previous one may still wait for its menu to close.
        DispatchQueue(label: "app.capybar.capture", qos: .userInitiated).async {
            let start = env.now()
            CaptureMenuEngine(env: env).run { outcome in
                let ms = Int((env.now() - start) * 1000)
                logger.info(
                    "camera and microphone menu: \(outcome.rawValue, privacy: .public) in \(ms, privacy: .public) ms")
                DispatchQueue.main.async { MainActor.assumeIsolated { completion(outcome) } }
            }
        }
    }
}
