import CapyBarCore
import Foundation

@MainActor
func menuBarAgentWatchTests() {
    section("MenuBarAgentWatch")
    do {
        var watch = MenuBarAgentWatch(currentPID: 100)
        check(!watch.observe(100), "same MenuBarAgent: nothing to resend")
        check(!watch.observe(nil), "MenuBarAgent gone for a moment: wait for the next one")
        check(watch.observe(200), "new MenuBarAgent: resend")
        check(!watch.observe(200), "only once per new MenuBarAgent")
        var late = MenuBarAgentWatch(currentPID: nil)
        check(late.observe(300), "first MenuBarAgent after none at launch: resend")
        check(!late.observe(300), "and only once")
    }
}
