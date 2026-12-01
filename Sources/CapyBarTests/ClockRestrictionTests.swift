import CapyBarCore
import Foundation

@MainActor
func clockRestrictionTests() {
    section("Restriction: lifting for the clock")
    do {
        let fake = FakeBackend()
        let restriction = makeRestriction(fake)
        check(!restriction.suspend(), "nothing held: nothing to lift")
        restriction.apply(allowing: ["a"])
        check(!restriction.suspend(), "not while MenuBarAgent hasn't answered")
        fake.reply(0)
        check(restriction.suspend(), "lifts a confirmed restriction")
        check(fake.alive.isEmpty, "every icon shows while lifted")
        check(restriction.isSuspended && restriction.allowed == nil, "reports the lift")
        check(!restriction.suspend(), "a second lift is refused")

        let resumed = Outcome()
        restriction.resume(completion: resumed.record)
        check(fake.activations == 2 && fake.ids(of: 1) == ["a"], "resume sends the list again")
        fake.reply(1)
        check(resumed.results == [nil] && !restriction.isSuspended, "and answers once MenuBarAgent has")
        check(fake.alive == [1], "hidden again")
    }
    do {
        let fake = FakeBackend()
        let restriction = makeRestriction(fake)
        restriction.apply(allowing: ["a"])
        fake.reply(0)
        _ = restriction.suspend()
        let meanwhile = Outcome()
        restriction.apply(allowing: ["a", "b"], force: true, completion: meanwhile.record)
        check(fake.activations == 1, "an apply while lifted (a resend after wake, say) waits")
        check(!meanwhile.called, "and its caller waits too")
        restriction.resume()
        check(fake.ids(of: 1) == ["a", "b"], "resume sends the newest list")
        fake.reply(1)
        check(meanwhile.results == [nil], "the waiting caller gets the real answer")
    }
    do {
        let fake = FakeBackend()
        let restriction = makeRestriction(fake)
        restriction.apply(allowing: ["a"])
        fake.reply(0)
        _ = restriction.suspend()
        let meanwhile = Outcome()
        restriction.apply(allowing: ["a"], completion: meanwhile.record)
        restriction.clear()
        check(meanwhile.results == [nil], "clear while lifted answers waiting callers")
        restriction.resume()
        check(fake.activations == 1 && fake.alive.isEmpty, "and resume after clear hides nothing")
    }
    do {
        let fake = FakeBackend()
        let restriction = makeRestriction(fake)
        restriction.apply(allowing: ["a"])
        fake.reply(0)
        _ = restriction.suspend()
        let resumed = Outcome()
        restriction.resume(completion: resumed.record)
        fake.reply(1, error: "refused")
        check(resumed.results == [.rejected("refused")], "a refused resume reports it (the keeper retries)")
        check(fake.alive.isEmpty, "and fails open")
    }
    do {
        let fake = FakeBackend()
        let restriction = makeRestriction(fake)
        restriction.apply(allowing: ["a"])
        fake.reply(0)
        _ = restriction.suspend()
        restriction.clear()
        restriction.apply(allowing: ["a", "b"])
        check(fake.activations == 2 && fake.ids(of: 1) == ["a", "b"], "after a clear, apply sends at once")
    }
    do {
        let fake = FakeBackend()
        let restriction = makeRestriction(fake)
        restriction.apply(allowing: ["a"])
        fake.reply(0)
        _ = restriction.suspend()
        fake.isAvailable = false
        let resumed = Outcome()
        restriction.resume(completion: resumed.record)
        check(
            resumed.results == [.unavailable] && !restriction.isSuspended,
            "resume without MenuBarAgent fails open")
    }
}
