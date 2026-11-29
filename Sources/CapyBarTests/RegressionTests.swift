import CapyBarCore
import Foundation

/// The decisions `CubbyController` makes, wired the same way (`send()` and the reveal
/// flow), on top of the real `Allowlist` and `Restriction` with a fake MenuBarAgent. It
/// walks whole user journeys across modules, so a change in one piece that breaks
/// another shows up here.
@MainActor
private final class Session {
    let own = "app.capybar.CapyBar"
    let fake = FakeBackend()
    lazy var restriction = makeRestriction(fake)
    var running: Set<String>
    var known: Set<String>
    var hidden: Set<String> = []
    var revealed: Set<String> = []
    var roomFor: String?
    var isPaused = false
    var iconless: Set<String> = []
    var report: String?

    init(running: Set<String>) {
        self.running = running
        self.known = running
    }

    var allowlist: Set<String> {
        Allowlist.compute(
            running: running, known: known, hidden: hidden, revealed: revealed, roomFor: roomFor, ownBundleID: own)
    }

    /// `CubbyController.send`, answering every activation right away.
    func send(error: String? = nil) {
        guard !isPaused,
            Allowlist.needsRestriction(
                running: running, hidden: hidden, revealed: revealed, roomFor: roomFor, ownBundleID: own)
        else {
            restriction.clear()
            return
        }
        restriction.apply(allowing: allowlist, force: false) { _ in }
        for index in fake.unanswered { fake.reply(index, error: error) }
    }

    func hide(_ id: String) {
        hidden.insert(id)
        send()
    }

    /// `missedIcon`: the revealed app showed no status item.
    func missed(_ id: String, isDockApp: Bool, hasSlot: Bool) {
        let missing = Allowlist.missingIcon(isDockApp: isDockApp, hasSlot: hasSlot)
        if Allowlist.makesRoom(for: missing, madeRoom: roomFor != nil) {
            roomFor = id
            send()
            return
        }
        endReveal(id)
        switch missing {
        case .folded: report = "no room"
        case .none:
            iconless.insert(id)
            report = "no icon"
        case .notFound: report = "not found"
        }
    }

    /// `finishOpen` after a press.
    func pressed(_ id: String, _ outcome: PressOutcome, isResolvedCopy: Bool = true) {
        if Allowlist.makesRoom(
            after: outcome, isSameApp: running.contains(id), isResolvedCopy: isResolvedCopy,
            madeRoom: roomFor != nil)
        {
            roomFor = id
            send()
            return
        }
        endReveal(id)
    }

    func endReveal(_ id: String) {
        revealed.remove(id)
        roomFor = nil
        send()
    }

    var held: Set<String>? { restriction.allowed }
    var lastSent: Set<String> { Set(fake.ids(of: fake.activations - 1)) }
}

@MainActor
func regressionTests() {
    let own = "app.capybar.CapyBar"
    let input = "com.apple.TextInputMenuAgent"
    let alpha = "com.example.alpha"
    let bravo = "com.example.bravo"
    let charlie = "com.example.charlie"
    let browser = "com.example.browser"

    section("Regression: folded icon is found, hidden and opened with room made")
    do {
        // The bar is full: Bravo sits behind the overflow arrow and publishes no item.
        let apps: [(pid: pid_t, bundleID: String)] = [(10, alpha), (20, bravo), (30, charlie)]
        let swept = [
            MenuBarItem(bundleID: alpha, pid: 10, index: 0, label: nil),
            MenuBarItem(bundleID: charlie, pid: 30, index: 0, label: nil),
        ]
        let folded = MenuBarScanner.foldedOwners(slotPIDs: [10, 20, 30, 999], apps: apps, scanned: swept)
        check(folded == [bravo], "the scan reports Bravo as folded")
        let owners = Set(swept.map(\.bundleID)).union(folded)
        check(owners == [alpha, bravo, charlie], "Bravo is listed in the panel with the others")

        let session = Session(running: [alpha, bravo, charlie, input, own])
        check(session.held == nil, "nothing hidden: no assertion, the menu bar is untouched")
        session.hide(bravo)
        let base = session.lastSent
        check(session.fake.activations == 1, "hiding Bravo sends one allowlist")
        check(
            !base.contains(bravo) && base.isSuperset(of: [alpha, charlie, input, session.own]),
            "only Bravo is left out")

        // Click Bravo in the panel: revealed, but its icon still does not fit.
        session.revealed.insert(bravo)
        session.send()
        check(session.held == nil, "revealed and the only hidden app: the assertion goes, every icon shows")
        session.missed(bravo, isDockApp: true, hasSlot: true)
        check(session.roomFor == bravo, "a folded icon gets one try with room made")
        check(
            session.lastSent == [bravo, input, session.own],
            "with room made only Bravo, Apple's items and CapyBar keep icons")
        check(session.iconless.isEmpty, "Bravo is not marked as having no icon")

        // The icon fits now; the menu opens and closes.
        session.pressed(bravo, .finished(.accessibility))
        check(session.roomFor == nil && session.revealed.isEmpty, "after the menu closes the reveal ends")
        check(session.lastSent == base, "every icon gets its place back: the same list as before the click")
        check(session.fake.alive.count == 1, "exactly one assertion is held, none leaked")
    }

    section("Regression: still no room after room was made")
    do {
        let session = Session(running: [alpha, bravo, input])
        session.hide(bravo)
        let base = session.lastSent
        session.revealed.insert(bravo)
        session.send()
        session.missed(bravo, isDockApp: true, hasSlot: true)
        let sends = session.fake.activations
        session.missed(bravo, isDockApp: true, hasSlot: true)
        check(session.report == "no room", "the user is told the menu bar has no room")
        check(session.iconless.isEmpty, "the app keeps its place in the panel")
        check(session.fake.activations == sends + 1, "no endless retry: one more send that restores the list")
        check(session.lastSent == base && session.roomFor == nil, "and every icon is back")
    }

    section("Regression: press found the item not drawn")
    do {
        let session = Session(running: [alpha, bravo, input])
        session.hide(bravo)
        let base = session.lastSent
        session.revealed.insert(bravo)
        session.send()
        session.pressed(bravo, .notDrawn)
        check(session.roomFor == bravo, "an item not drawn gets one try with room made")
        session.pressed(bravo, .notDrawn)
        check(session.roomFor == nil && session.lastSent == base, "a second miss ends the reveal, list restored")

        let outside = Session(running: [alpha, bravo])
        outside.hide(bravo)
        outside.revealed.insert(bravo)
        outside.send()
        outside.pressed(bravo, .notDrawn, isResolvedCopy: false)
        check(outside.roomFor == nil, "an app outside /Applications never makes the others vanish")
    }

    section("Regression: an app without an icon")
    do {
        let session = Session(running: [browser, alpha])
        session.hide(browser)
        session.revealed.insert(browser)
        session.send()
        session.missed(browser, isDockApp: true, hasSlot: false)
        check(session.iconless == [browser] && session.report == "no icon", "a Dock app with no place has no icon")
        check(session.roomFor == nil, "no room is made for it")

        let menuApp = Session(running: [alpha, charlie])
        menuApp.hide(charlie)
        menuApp.revealed.insert(charlie)
        menuApp.send()
        menuApp.missed(charlie, isDockApp: false, hasSlot: false)
        check(menuApp.iconless.isEmpty && menuApp.report == "not found", "a slow menu bar app stays in the panel")
    }

    section("Regression: failing open while room is made")
    do {
        let session = Session(running: [alpha, bravo, charlie])
        session.hide(bravo)
        session.revealed.insert(bravo)
        session.send()
        session.roomFor = bravo
        session.send(error: "MenuBarAgent refused")
        check(session.held == nil, "a refused list releases everything: every icon shows")
        check(session.fake.alive.isEmpty, "no assertion is left behind")
    }

    section("Regression: pause and quit while room is made")
    do {
        let session = Session(running: [alpha, bravo, charlie])
        session.hide(bravo)
        session.revealed.insert(bravo)
        session.roomFor = bravo
        session.send()
        check(session.held == [bravo, session.own], "room made")
        session.isPaused = true
        session.send()
        check(session.held == nil && session.fake.alive.isEmpty, "pausing shows every icon at once")
        session.isPaused = false
        session.running.remove(bravo)
        session.pressed(bravo, .notDrawn)
        check(session.roomFor == nil, "an app that quit during the reveal gets no room")
        check(session.held == nil, "nothing hidden runs any more: no assertion")
        session.running.insert(bravo)
        session.send()
        check(session.held?.contains(bravo) == false, "Bravo relaunches: hidden again, by bundle ID")
        check(session.held?.contains(charlie) == true, "and the others are back")
    }

    section("Regression: quitting CapyBar")
    do {
        let session = Session(running: [alpha, bravo, charlie])
        session.hide(bravo)
        session.hide(charlie)
        session.restriction.clear()
        check(session.fake.alive.isEmpty, "clear on quit releases every assertion: fail open")
    }

    section("Regression: monotonic allowlist across many apps")
    do {
        let session = Session(running: [alpha, bravo, charlie, browser])
        session.hide(bravo)
        let sends = session.fake.activations
        for app in [alpha, charlie, browser] {
            session.running.remove(app)
            session.send()
            session.running.insert(app)
            session.send()
        }
        check(session.fake.activations == sends, "apps quitting and relaunching never re-lay out the menu bar")
        session.known.insert("com.example.new")
        session.running.insert("com.example.new")
        session.send()
        check(session.fake.activations == sends + 1, "a never-seen app is one more send")
        check(session.lastSent.contains("com.example.new"), "and it is allowed unless auto-hidden")
    }

    section("Regression: stored settings survive damage")
    do {
        let suite = "app.capybar.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            check(false, "test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        check(prefs.showsVPNStatus, "VPN status is on by default")
        check(prefs.hotkey == nil, "no global shortcut by default")
        check(!prefs.checksForUpdates, "no network by default")
        defaults.set((0..<6_000).map { "app.\($0)" }, forKey: Preferences.Key.hidden)
        check(prefs.hidden.count == 5_000, "a huge hidden list is capped")
        prefs.hidden = Set((0..<6_000).map { "app.\($0)" })
        check((defaults.array(forKey: Preferences.Key.hidden) ?? []).count == 5_000, "and never written over the cap")
        defaults.set("not a list", forKey: Preferences.Key.known)
        check(prefs.known.isEmpty, "a list of the wrong type reads as empty, no crash")
        defaults.set(["keyCode": 11], forKey: Preferences.Key.hotkey)
        check(prefs.hotkey == nil, "a damaged shortcut reads as none")
        let combo = KeyCombo(keyCode: 11, modifiers: [.command, .option], key: "B")
        prefs.hotkey = combo
        check(Preferences(defaults: defaults).hotkey == combo, "a recorded shortcut is remembered")
        prefs.hotkey = nil
        check(defaults.object(forKey: Preferences.Key.hotkey) == nil, "removing the shortcut removes it from disk")
        prefs.hideNewApps = false
        prefs.showsVPNStatus = false
        let reread = Preferences(defaults: defaults)
        check(!reread.hideNewApps && !reread.showsVPNStatus, "turning defaults off sticks")
    }

    section("Regression: update versions")
    check(ReleaseInfo(version: "1.2.3.4", build: 1) != nil, "four parts are a version")
    check(ReleaseInfo(version: "1.2.3.4.5", build: 1) == nil, "five parts are not")
    check(ReleaseInfo(version: "1.٢", build: 1) == nil, "non-ASCII digits are refused")
    check(
        ReleaseInfo(version: "1." + String(repeating: "1", count: 40), build: 1) == nil,
        "an overlong version is refused")
    check(ReleaseInfo(version: "1.0", build: 1_000_001) == nil, "an absurd build is refused")
    check(
        UpdateCheck.parse(Data(#"{"version":"0.9.0","build":"9"}"#.utf8)) == nil, "a build sent as text is refused")
    if let current = ReleaseInfo(version: "0.8.0", build: 80), let next = ReleaseInfo(version: "0.9.0", build: 81) {
        check(next.isNewer(than: current) && !current.isNewer(than: next), "the next minor is offered, never older")
    }
}
