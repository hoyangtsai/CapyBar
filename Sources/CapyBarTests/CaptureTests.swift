import CapyBarCore
import CoreGraphics
import Foundation

/// A scripted pill, restriction and window list. Time moves only by `pause`.
private final class FakeCaptureEnvironment: CaptureMenuEnvironment {
    struct Pill {}

    /// Whether the pill is drawn while the restriction is held (macOS 27.3) or only
    /// while lifted (27.2).
    var visibleWhileHidden = false
    /// Nothing is hidden: the pill is in the menu bar anyway.
    var nothingHidden = false
    /// Nothing uses a camera or microphone any more.
    var noPill = false
    /// Lifts refused because the restriction waits for MenuBarAgent, before one works.
    var busyLifts = 0
    /// The pill goes away after it was found this many times (the app stopped recording).
    var pillGoneAfterFinds: Int?
    private var finds = 0
    /// The pill shows up this long after a lift.
    var pillDelay: TimeInterval = 0.15
    /// Presses that are refused before one works.
    var refusedPresses = 0
    /// A press that works opens the menu this long after it, or never when nil.
    var menuDelay: TimeInterval? = 0.1
    /// The open menu closes this long after it appeared, or never when nil.
    var menuOpenFor: TimeInterval? = 5
    /// Windows MenuBarAgent shows while lifted that aren't the menu (re-laid-out items).
    var liftWindows = false
    /// An icon of the bar that the lift brings back only after the press.
    var lateBarWindow = false
    /// Whether the pill's frame can be read.
    var pillFrameKnown = true
    /// How long looking for the pill takes (an Accessibility round trip).
    var findCost: TimeInterval = 0
    /// A press closed the menu that was open.
    private(set) var closedByPress = false
    /// The pill in the bar, and where things are (global, top-left origin).
    static let pillFrame = CGRect(x: 1000, y: 0, width: 60, height: 24)
    static let barItem = CGRect(x: 800, y: 0, width: 30, height: 24)
    static let menu = CGRect(x: 880, y: 27, width: 300, height: 400)

    private(set) var clock: TimeInterval = 0
    private(set) var lifts = 0
    private(set) var restores = 0
    private(set) var presses = 0
    private(set) var liftedAt: TimeInterval?
    private(set) var restoredAt: TimeInterval?
    private var pressedAt: TimeInterval?
    /// When the engine first saw the menu.
    private(set) var menuSeenAt: TimeInterval?
    /// When the outcome was reported.
    private(set) var reportedAt: TimeInterval?
    private(set) var log: [String] = []

    func reported() {
        log.append("report")
        reportedAt = clock
    }

    var isLifted: Bool { liftedAt != nil && restoredAt == nil }

    func findPill() -> Pill? {
        clock += findCost
        if noPill { return nil }
        if let pillGoneAfterFinds, finds >= pillGoneAfterFinds { return nil }
        if !(visibleWhileHidden || nothingHidden) {
            guard let liftedAt, isLifted, clock >= liftedAt + pillDelay else { return nil }
        }
        finds += 1
        return Pill()
    }

    func press(_ pill: Pill) -> Bool {
        presses += 1
        log.append("press")
        if refusedPresses > 0 {
            refusedPresses -= 1
            return false
        }
        // Pressing the pill while its menu is open closes the menu, as in macOS.
        if menuIsOpen {
            closedByPress = true
            pressedAt = nil
            return true
        }
        pressedAt = clock
        return true
    }

    private var menuIsOpen: Bool {
        guard let pressedAt, let menuDelay, clock >= pressedAt + menuDelay else { return false }
        guard let menuOpenFor else { return true }
        return clock < pressedAt + menuDelay + menuOpenFor
    }

    func frame(of pill: Pill) -> CGRect? { pillFrameKnown ? Self.pillFrame : nil }

    func menuWindows() -> [CGWindowID: CGRect] {
        var windows: [CGWindowID: CGRect] = [7: Self.barItem]  // something already on screen
        if liftWindows, isLifted { windows[9] = Self.barItem }
        if lateBarWindow, isLifted, let pressedAt, clock >= pressedAt + 0.05 { windows[11] = Self.barItem }
        if let pressedAt, let menuDelay, clock >= pressedAt + menuDelay {
            let opened = pressedAt + menuDelay
            if let menuOpenFor, clock >= opened + menuOpenFor { return windows }
            windows[42] = Self.menu
            if menuSeenAt == nil { menuSeenAt = clock }
        }
        return windows
    }

    func lift() -> CaptureLift {
        lifts += 1
        log.append("lift")
        guard !nothingHidden else { return .nothingHeld }
        if busyLifts > 0 {
            busyLifts -= 1
            return .busy
        }
        liftedAt = clock
        return .lifted
    }

    func restore() {
        restores += 1
        log.append("restore")
        restoredAt = clock
    }

    func pause(_ seconds: TimeInterval) { clock += seconds }
    func now() -> TimeInterval { clock }
}

@MainActor
func captureTests() {
    func run(_ setup: (FakeCaptureEnvironment) -> Void = { _ in }) -> (CaptureMenuOutcome?, FakeCaptureEnvironment) {
        let env = FakeCaptureEnvironment()
        setup(env)
        var outcome: CaptureMenuOutcome?
        var reports = 0
        CaptureMenuEngine(env: env).run { result in
            outcome = result
            reports += 1
            env.reported()
        }
        check(reports == 1, "the outcome is reported exactly once")
        return (outcome, env)
    }

    section("Camera and microphone: the row")
    do {
        check(!CaptureStatus().isActive, "nothing in use: no row")
        check(CaptureStatus(microphone: true, camera: true).title == "Camera and Microphone", "both in use")
        check(CaptureStatus(microphone: true).title == "Microphone", "the microphone alone")
        check(CaptureStatus(camera: true).title == "Camera", "the camera alone")
        check(CaptureStatus(microphone: true, camera: true).symbol == "video.fill", "the camera wins, as on the pill")
        check(CaptureStatus(microphone: true).symbol == "mic.fill", "a microphone glyph for the microphone alone")
        check(CapturePill.matches("com.apple.menuextra.audiovideo"), "the 27.2 pill is recognised")
        check(CapturePill.matches("av-module-pill-1F2E"), "so is the 27.3 pill")
        check(!CapturePill.matches("com.apple.menuextra.controlcenter"), "Control Center is not the pill")
        check(!CapturePill.matches(nil), "an element without an identifier is not the pill")
    }

    section("Camera and microphone: opening the menu")
    do {
        let (outcome, env) = run()
        check(outcome == .opened, "hidden pill: lifted, pressed, the menu opens")
        check(env.log == ["lift", "press", "report", "restore"], "reported once open, icons hidden after that")
        check((env.reportedAt ?? 1) < 0.5, "the panel hears at once that it opened (\(env.reportedAt ?? -1) s)")
        // The engine sees the menu up to one poll after it appeared.
        let menuClosed = (env.menuSeenAt ?? 0) - 0.03 + 5
        let restoredAt = env.restoredAt ?? 0
        check(
            restoredAt >= menuClosed && restoredAt < menuClosed + 0.2,
            "icons stay shown while the menu is open and hide once it closes (\(restoredAt) s)")
        check(env.restores == 1 && !env.isLifted, "hidden again once")
    }
    do {
        let (outcome, env) = run { $0.menuOpenFor = nil }
        check(outcome == .opened, "a menu left open")
        let restoredAt = env.restoredAt ?? 0
        let limit = CaptureMenuEngine<FakeCaptureEnvironment>.closeTimeout
        check(
            !env.isLifted && restoredAt >= limit && restoredAt < limit + 1,
            "a menu left open still ends the lift after the limit (\(restoredAt) s)")
    }
    do {
        let (outcome, env) = run {
            $0.liftWindows = true
            $0.menuDelay = nil
        }
        check(outcome == .noResponse, "windows the lift brings up are not taken for the menu")
        check(!env.isLifted, "and icons hide again at once")
    }
    do {
        let (outcome, env) = run { $0.liftWindows = true }
        check(outcome == .opened && !env.isLifted, "with lift windows around, the menu's close is still seen")
        check((env.restoredAt ?? .infinity) < 6, "and ends the lift then (\(env.restoredAt ?? -1) s)")
    }
    do {
        let (outcome, env) = run {
            $0.lateBarWindow = true
            $0.menuDelay = nil
        }
        check(outcome == .noResponse, "an icon the lift brings back after the press is not taken for the menu")
        check(!env.isLifted && env.clock < 2, "so icons hide again at once, not after the close timeout")
    }
    do {
        let (outcome, env) = run {
            $0.lateBarWindow = true
            $0.menuDelay = 0.2
        }
        check(outcome == .opened, "with such an icon around, the menu under the pill is still found")
        check((env.restoredAt ?? .infinity) < 6, "and its close ends the lift (\(env.restoredAt ?? -1) s)")
    }
    do {
        let (outcome, env) = run { $0.pillFrameKnown = false }
        check(outcome == .opened, "without the pill's frame any new window counts, as before")
        check((env.restoredAt ?? .infinity) < 6, "and the menu's close still ends the lift")
    }
    do {
        typealias Engine = CaptureMenuEngine<FakeCaptureEnvironment>
        let pill = FakeCaptureEnvironment.pillFrame
        check(Engine.isMenu(FakeCaptureEnvironment.menu, under: pill), "a window hanging under the pill is its menu")
        check(!Engine.isMenu(FakeCaptureEnvironment.barItem, under: pill), "a window in the bar is not")
        check(
            !Engine.isMenu(CGRect(x: 100, y: 27, width: 200, height: 300), under: pill),
            "nor one under the bar far from the pill")
        check(
            !Engine.isMenu(CGRect(x: 900, y: 200, width: 200, height: 300), under: pill),
            "nor one further down the screen")
    }
    do {
        let (outcome, env) = run { $0.visibleWhileHidden = true }
        check(outcome == .opened && env.lifts == 0 && env.restores == 0, "pill shown despite hiding (27.3): no lift")
        check(env.clock - (env.menuSeenAt ?? 0) < 0.01, "and no wait for the menu to close: nothing to hide again")
    }
    do {
        let (outcome, env) = run { $0.nothingHidden = true }
        check(outcome == .opened && env.restores == 0, "nothing hidden: pressed as it is, nothing to restore")
    }
    do {
        // The end of a clock lift leaves an activation waiting for MenuBarAgent.
        let (outcome, env) = run { $0.busyLifts = 3 }
        check(outcome == .opened, "a busy restriction is asked again until it lifts")
        check(env.lifts == 4 && env.restores == 1 && !env.isLifted, "one lift in the end, ended once")
    }
    do {
        let (outcome, env) = run { $0.busyLifts = 1000 }
        check(outcome == .pillMissing, "busy for too long: given up")
        check(env.restores == 0 && env.presses == 0, "nothing was lifted, so nothing to restore")
        check(env.clock < 1.6, "giving up is bounded (\(env.clock) s)")
    }
    do {
        let (outcome, env) = run { $0.pillGoneAfterFinds = 1 }
        check(outcome == .pillMissing, "the pill went away between showing and the press: said so")
        check(env.presses == 0 && env.restores == 1 && !env.isLifted, "nothing pressed, icons hidden again")
    }
    do {
        let (outcome, env) = run { $0.noPill = true }
        check(outcome == .pillMissing, "the pill never shows: said so")
        check(env.restores == env.lifts && !env.isLifted, "and the lift ends anyway")
        check(env.presses == 0, "nothing is pressed")
    }
    do {
        let (outcome, env) = run { $0.pillDelay = 2 }
        check(outcome == .pillMissing && !env.isLifted, "a pill too slow to show: given up, icons hidden again")
        check(env.clock < 1.5, "giving up takes about a second")
    }
    do {
        let (outcome, env) = run { $0.refusedPresses = 1 }
        check(outcome == .opened && env.presses == 2, "a refused press gets one more try")
    }
    do {
        // The menu opens just after the wait for it ended, while the pill is looked up again.
        let (outcome, env) = run {
            $0.findCost = 0.05
            $0.menuDelay = 0.62
        }
        check(outcome == .opened, "a menu that opens late is still taken for the menu")
        check(env.presses == 1 && !env.closedByPress, "and isn't closed by a second press")
        check(env.restores == 1 && !env.isLifted, "its close ends the lift")
    }
    do {
        let (outcome, env) = run { $0.menuDelay = nil }
        check(outcome == .noResponse, "pressed but no menu: said so")
        check(env.presses == 2 && !env.isLifted, "after two presses, and icons hide again")
    }

    section("Camera and microphone: keyboard")
    do {
        let zones = PanelNavigator.zones(
            for: {
                var shown = PanelNavigator.Shown()
                shown.icons = true
                shown.capture = true
                shown.vpn = true
                return shown
            }())
        check(zones == [.icons, .settings, .capture, .vpn], "Tab reaches the row after the gear, before the VPN")
    }
}

/// Devices, processes and cameras by ID; `fire` plays Core Audio or Core Media IO
/// announcing a change.
@MainActor
private final class FakeCaptureHardware: CaptureHardware {
    var processes: [UInt32: AudioProcess] = [:]
    /// Audio devices by ID, and whether each hears a microphone (false: a tap).
    var devices: [UInt32: Bool] = [1: true, 2: true]
    var runningCameras: [UInt32: Bool] = [:]
    var virtualCameras: Set<UInt32> = []
    var listeners: [CaptureObject: @MainActor () -> Void] = [:]
    /// Listeners that can't be added right now.
    var failing: Set<CaptureObject> = []
    /// Processes listed but gone by the time they are read.
    var vanished: Set<UInt32> = []
    /// Reads and listens, in order.
    var calls: [String] = []

    func audioProcesses() -> [UInt32] {
        calls.append("read processes")
        return Set(processes.keys).union(vanished).sorted()
    }
    func audioProcess(_ id: UInt32) -> AudioProcess? { processes[id] }
    func audioDevices() -> [UInt32] {
        calls.append("read devices")
        return devices.keys.sorted()
    }
    func isMicrophone(_ device: UInt32) -> Bool { devices[device] ?? false }
    func cameras() -> [UInt32] {
        calls.append("read cameras")
        return runningCameras.keys.sorted()
    }
    func isVirtual(camera id: UInt32) -> Bool { virtualCameras.contains(id) }
    func isRunning(camera id: UInt32) -> Bool { runningCameras[id] ?? false }

    func listen(to object: CaptureObject, changed: @escaping @MainActor () -> Void) -> Bool {
        guard !failing.contains(object) else { return false }
        calls.append("listen \(object)")
        listeners[object] = changed
        return true
    }

    func stopListening(to object: CaptureObject) { listeners[object] = nil }

    func fire(_ object: CaptureObject) { listeners[object]?() }
}

@MainActor
func captureWatchTests() {
    section("Microphone and camera: the watch")

    check(CaptureStatus().dot == nil, "nothing in use: no dot")
    check(CaptureStatus(microphone: true).dot == .microphone, "the microphone alone: orange dot")
    check(CaptureStatus(camera: true).dot == .camera, "the camera alone: green dot")
    check(CaptureStatus(microphone: true, camera: true).dot == .camera, "both: the camera's green dot wins")
    check(CaptureStatus().statusLine == nil, "nothing in use: no tooltip line")
    check(CaptureStatus(microphone: true).statusLine == "Microphone in use", "tooltip: the microphone")
    check(CaptureStatus(camera: true).statusLine == "Camera in use", "tooltip: the camera")
    check(
        CaptureStatus(microphone: true, camera: true).statusLine == "Camera and microphone in use", "tooltip: both")

    let afterOff = CaptureWatch.offDelay + .milliseconds(1)
    let mic = AudioProcess(pid: 500, isRunningInput: true, inputDevices: [1])
    let idleMic = AudioProcess(pid: 500, isRunningInput: false, inputDevices: [])

    // Start, resync and order of listening.
    do {
        let hardware = FakeCaptureHardware()
        let clock = ManualClock()
        var reports = 0
        let watch = CaptureWatch(hardware: hardware, ownPID: 999, scheduler: clock) { _ in reports += 1 }
        watch.resync()
        check(hardware.calls.isEmpty && reports == 0, "resync before start does nothing")
        hardware.processes = [10: mic]
        watch.start()
        check(watch.status == CaptureStatus(microphone: true) && reports == 1, "start reports what is in use at once")
        let lists = [
            "listen audioService", "listen audioProcessList", "listen audioDeviceList",
            "listen defaultInputDevice", "listen cameraList",
        ]
        let firstRead = hardware.calls.firstIndex(where: { $0.hasPrefix("read") }) ?? 0
        check(
            Set(hardware.calls.prefix(firstRead)) == Set(lists),
            "the lists are listened to before they are read, so a recording that starts in between is seen")
        check(
            Set(hardware.listeners.keys)
                == Set([
                    .audioService, .audioProcessList, .audioDeviceList, .defaultInputDevice, .cameraList,
                    .audioDevice(1), .audioDevice(2), .audioProcess(10),
                ]),
            "listens to the lists, every audio device and every process")
        let listened = hardware.calls.count
        watch.start()
        check(hardware.calls.count == listened && reports == 1, "starting twice changes nothing")
        check(clock.waiting == 0, "starting waits for nothing")
    }

    // The signals: any of them reads everything.
    do {
        let hardware = FakeCaptureHardware()
        let clock = ManualClock()
        var reports: [CaptureStatus] = []
        let watch = CaptureWatch(hardware: hardware, ownPID: 999, scheduler: clock) { reports.append($0) }
        hardware.processes = [10: idleMic]
        watch.start()
        check(reports.isEmpty, "nothing in use at start: no report")

        // Seen on 27.2.1: Chrome's process never said it started or stopped; its microphone did.
        hardware.processes[10] = mic
        hardware.fire(.audioDevice(1))
        check(reports.last == CaptureStatus(microphone: true), "the microphone running turns the dot on")
        hardware.processes[10] = idleMic
        hardware.fire(.audioDevice(1))
        check(reports.last == CaptureStatus(microphone: true), "stopping keeps the dot for a moment")
        clock.advance(by: afterOff)
        check(reports.last == CaptureStatus(), "then it goes, with no word from the process")

        // A Bluetooth headset: its microphone may never say it runs, its output does.
        hardware.processes[10] = mic
        hardware.fire(.audioDevice(2))
        check(reports.last == CaptureStatus(microphone: true), "any audio device changing reads the processes")
        hardware.processes[10] = idleMic
        hardware.fire(.audioProcess(10))
        clock.advance(by: afterOff)
        check(reports.last == CaptureStatus(), "and so does the process saying it stopped")

        hardware.processes[10] = mic
        hardware.fire(.defaultInputDevice)
        check(reports.last == CaptureStatus(microphone: true), "and the default input changing")
    }

    // Blinks and late values.
    do {
        let hardware = FakeCaptureHardware()
        let clock = ManualClock()
        var reports: [CaptureStatus] = []
        let watch = CaptureWatch(hardware: hardware, ownPID: 999, scheduler: clock) { reports.append($0) }
        hardware.processes = [10: mic]
        watch.start()

        hardware.processes[10] = idleMic
        hardware.fire(.audioDevice(1))
        clock.advance(by: .milliseconds(300))
        hardware.processes[10] = mic
        hardware.fire(.audioDevice(1))
        clock.advance(by: afterOff)
        check(reports == [CaptureStatus(microphone: true)], "an app restarting its input doesn't make the dot blink")

        // The announcement comes before the value flips.
        hardware.processes[10] = idleMic
        clock.advance(by: afterOff)
        hardware.fire(.audioDevice(1))
        clock.advance(by: afterOff)
        check(reports.last == CaptureStatus(), "(dot off)")
        hardware.fire(.audioDevice(1))
        hardware.processes[10] = mic
        check(reports.last == CaptureStatus(), "a value not flipped yet reads as before")
        clock.advance(by: CaptureWatch.settleDelay)
        check(reports.last == CaptureStatus(microphone: true), "and is read again a moment later")
        check(clock.waiting == 0, "nothing keeps waiting afterwards: no repeating timer")

        let count = reports.count
        hardware.processes[10] = idleMic
        hardware.fire(.audioDevice(1))
        watch.stop()
        check(clock.waiting == 0, "stop cancels the waits")
        check(watch.status == CaptureStatus() && reports.count == count, "stop clears the status without a report")
        hardware.fire(.audioDevice(1))
        check(reports.count == count, "nothing is reported after stop")
    }

    // The microphone and the camera each wait to go off on their own.
    do {
        let hardware = FakeCaptureHardware()
        let clock = ManualClock()
        var reports: [CaptureStatus] = []
        let watch = CaptureWatch(hardware: hardware, ownPID: 999, scheduler: clock) { reports.append($0) }
        hardware.processes = [10: mic]
        hardware.runningCameras = [40: true]
        watch.start()
        check(reports == [CaptureStatus(microphone: true, camera: true)], "(both on)")

        hardware.processes[10] = idleMic
        hardware.fire(.audioDevice(1))
        clock.advance(by: .milliseconds(900))
        // The camera pauses just before the microphone's wait ends.
        hardware.runningCameras[40] = false
        hardware.fire(.camera(40))
        clock.advance(by: .milliseconds(150))
        check(reports.last == CaptureStatus(camera: true), "the microphone goes after its own wait")
        hardware.runningCameras[40] = true
        hardware.fire(.camera(40))
        clock.advance(by: afterOff)
        check(
            !reports.contains { !$0.camera }, "the microphone's wait doesn't cut the camera's short: no green blink")

        hardware.runningCameras[40] = false
        hardware.fire(.camera(40))
        clock.advance(by: .milliseconds(500))
        hardware.runningCameras[40] = true
        hardware.fire(.camera(40))
        clock.advance(by: .milliseconds(700))
        hardware.runningCameras[40] = false
        hardware.fire(.camera(40))
        clock.advance(by: .milliseconds(700))
        check(reports.last == CaptureStatus(camera: true), "coming back on starts the wait afresh")
        clock.advance(by: afterOff)
        check(reports.last == CaptureStatus(), "then the camera goes too")
        check(clock.waiting == 0, "and nothing keeps waiting")
    }

    // What counts as the microphone.
    do {
        let hardware = FakeCaptureHardware()
        let clock = ManualClock()
        let watch = CaptureWatch(hardware: hardware, ownPID: 999, scheduler: clock) { _ in }
        hardware.devices[3] = false
        hardware.processes = [12: AudioProcess(pid: 999, isRunningInput: true, inputDevices: [1])]
        watch.start()
        check(watch.status == CaptureStatus(), "CapyBar's own process doesn't count")

        hardware.processes = [13: AudioProcess(pid: 501, isRunningInput: true, inputDevices: [3])]
        hardware.fire(.audioDevice(3))
        check(watch.status == CaptureStatus(), "capturing what the Mac plays (a tap) isn't the microphone")

        hardware.processes = [13: AudioProcess(pid: 501, isRunningInput: true, inputDevices: [3, 1])]
        hardware.fire(.audioDevice(1))
        check(watch.status == CaptureStatus(microphone: true), "a tap together with a microphone is")

        hardware.processes = [14: AudioProcess(pid: 502, isRunningInput: true, inputDevices: [])]
        hardware.fire(.audioProcessList)
        clock.advance(by: afterOff)
        check(watch.status == CaptureStatus(), "input from devices Core Audio doesn't name doesn't count (maybe a tap)")

        hardware.processes = [:]
        hardware.vanished = [77]
        hardware.fire(.audioProcessList)
        clock.advance(by: afterOff)
        check(watch.status == CaptureStatus(), "a process that vanished mid-read doesn't count")
        hardware.vanished = []
        hardware.fire(.audioProcessList)
        check(hardware.listeners[.audioProcess(77)] == nil, "and its listener goes with it")

        hardware.devices[4] = true
        hardware.fire(.audioDeviceList)
        check(hardware.listeners[.audioDevice(4)] != nil, "a device plugged in is listened to")
        hardware.devices[4] = nil
        hardware.fire(.audioDeviceList)
        check(hardware.listeners[.audioDevice(4)] == nil, "and no longer once unplugged")
    }

    // Cameras.
    do {
        let hardware = FakeCaptureHardware()
        let clock = ManualClock()
        let watch = CaptureWatch(hardware: hardware, ownPID: 999, scheduler: clock) { _ in }
        hardware.runningCameras = [40: false, 50: true]
        hardware.virtualCameras = [50]
        watch.start()
        check(watch.status == CaptureStatus(), "a virtual camera that says it runs all the time doesn't count")
        check(hardware.listeners[.camera(50)] == nil, "and isn't listened to")

        hardware.runningCameras[40] = true
        hardware.fire(.camera(40))
        check(watch.status == CaptureStatus(camera: true), "a real camera in use is reported")
        hardware.runningCameras[40] = false
        hardware.fire(.camera(40))
        clock.advance(by: afterOff)
        check(watch.status == CaptureStatus(), "and goes once it stops")

        hardware.runningCameras[41] = true
        hardware.fire(.cameraList)
        check(watch.status == CaptureStatus(camera: true), "a camera plugged in while in use is reported")
        hardware.runningCameras[41] = nil
        hardware.fire(.cameraList)
        check(hardware.listeners[.camera(41)] == nil, "and no longer listened to once unplugged")
    }

    // Restarts, wake and failures.
    do {
        let hardware = FakeCaptureHardware()
        let clock = ManualClock()
        let watch = CaptureWatch(hardware: hardware, ownPID: 999, scheduler: clock) { _ in }
        watch.start()

        // Core Audio restarted mid-call: its listeners are gone and IDs may be reused.
        hardware.processes = [20: AudioProcess(pid: 600, isRunningInput: true, inputDevices: [1])]
        hardware.listeners = hardware.listeners.filter { key, _ in key == .audioService || key == .cameraList }
        hardware.fire(.audioService)
        check(watch.status == CaptureStatus(microphone: true), "a Core Audio restart reads everything again")
        check(
            hardware.listeners[.audioDeviceList] != nil && hardware.listeners[.audioDevice(1)] != nil
                && hardware.listeners[.audioProcess(20)] != nil,
            "and adds its listeners again")

        // The camera list can't be listened to at first, say while cameras come up at login.
        watch.stop()
        hardware.failing = [.cameraList]
        watch.start()
        check(hardware.listeners[.cameraList] == nil, "a listener that fails isn't kept")
        hardware.failing = []
        hardware.fire(.audioDevice(1))
        check(hardware.listeners[.cameraList] != nil, "and is tried again on the next change")

        hardware.runningCameras = [42: true]
        watch.resync()
        check(watch.status.camera, "resync after wake reports a change that went by unseen")
    }
}
