import CapyBarCore
import Foundation

@MainActor
func updateTests() {
    section("Update check")
    func release(_ version: String, _ build: Int) -> ReleaseInfo {
        ReleaseInfo(version: version, build: build)!
    }

    check(release("0.3.0", 3).isNewer(than: release("0.2.0", 2)), "higher version is newer")
    check(release("0.10.0", 1).isNewer(than: release("0.9.9", 9)), "versions compare as numbers, not text")
    check(!release("0.2.0", 2).isNewer(than: release("0.2.0", 2)), "the same version is not newer")
    check(release("0.2.0", 3).isNewer(than: release("0.2.0", 2)), "same version, higher build is newer")
    check(!release("0.2", 2).isNewer(than: release("0.2.0", 2)), "0.2 equals 0.2.0")
    check(
        !release("0.2.0", 9).isNewer(than: release("0.3.0", 1)), "a higher build does not beat a higher version"
    )

    check(ReleaseInfo(version: "", build: 1) == nil, "empty version is rejected")
    check(ReleaseInfo(version: "1.2.beta", build: 1) == nil, "non-numeric version is rejected")
    check(ReleaseInfo(version: "1..2", build: 1) == nil, "empty version part is rejected")
    check(ReleaseInfo(version: "1.0", build: -1) == nil, "negative build is rejected")

    let plist: [String: Any] = ["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "2"]
    check(ReleaseInfo(infoDictionary: plist) == release("0.2.0", 2), "version is read from Info.plist")
    check(ReleaseInfo(infoDictionary: nil) == nil, "no Info.plist, no version")

    check(
        UpdateCheck.parse(Data(#"{"version":"0.3.0","build":3}"#.utf8)) == release("0.3.0", 3),
        "version.json is read")
    check(
        UpdateCheck.parse(Data(#"{"version":"0.3.0"}"#.utf8)) == nil, "version.json without a build is rejected"
    )
    check(UpdateCheck.parse(Data("<html>Not Found</html>".utf8)) == nil, "an HTML page is rejected")
    let huge = #"{"version":"1.0","build":1,"pad":""# + String(repeating: "x", count: 5_000) + #""}"#
    check(UpdateCheck.parse(Data(huge.utf8)) == nil, "an oversized response is rejected")

    withTestDefaults { defaults, prefs in
        check(!prefs.checksForUpdates, "automatic update checks are off by default")
        check(prefs.lastUpdateCheck == nil, "no update check has happened yet")
        let now = Date()
        prefs.checksForUpdates = true
        prefs.lastUpdateCheck = now
        let reread = Preferences(defaults: defaults)
        check(reread.checksForUpdates && reread.lastUpdateCheck == now, "update settings are remembered")
    }

    section("Update check: versions that are refused")
    check(ReleaseInfo(version: "1.2.3.4", build: 1) != nil, "four parts are a version")
    check(ReleaseInfo(version: "1.2.3.4.5", build: 1) == nil, "five parts are not")
    check(ReleaseInfo(version: "1.٢", build: 1) == nil, "non-ASCII digits are refused")
    check(
        ReleaseInfo(version: "1." + String(repeating: "1", count: 40), build: 1) == nil,
        "an overlong version is refused")
    check(ReleaseInfo(version: "1.0", build: 1_000_001) == nil, "an absurd build is refused")
    check(
        UpdateCheck.parse(Data(#"{"version":"0.9.0","build":"9"}"#.utf8)) == nil,
        "a build sent as text is refused")
    if let current = ReleaseInfo(version: "0.8.0", build: 80),
        let next = ReleaseInfo(version: "0.9.0", build: 81)
    {
        check(
            next.isNewer(than: current) && !current.isNewer(than: next),
            "the next minor is offered, never older")
    }

    section("Update check: what a release publishes")
    do {
        // version.json is written by scripts/bundle.sh with printf; read that format from
        // the script itself, so a change there that the app can't parse fails here.
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/bundle.sh")
        let text = (try? String(contentsOf: script, encoding: .utf8)) ?? ""
        let format = text.firstMatch(of: /printf '(\{[^']*\})\\n' "\$VERSION" "\$BUILD"/).map { String($0.1) }
        check(format != nil, "bundle.sh writes version.json with printf")
        if let format {
            let json = format.replacingOccurrences(
                of: "%s", with: "0.7.0", options: [], range: format.range(of: "%s")
            )
            .replacingOccurrences(of: "%s", with: "412")
            check(
                UpdateCheck.parse(Data(json.utf8)) == ReleaseInfo(version: "0.7.0", build: 412),
                "the app reads the version.json a release publishes")
        }
    }
    do {
        // Every release raises the version and the build (a commit count). What the
        // update check offers must also be what the downloaded copy installs over.
        let installed = ReleaseInfo(version: "0.6.4", build: 398)!
        for next in [ReleaseInfo(version: "0.6.5", build: 405)!, ReleaseInfo(version: "0.7.0", build: 412)!] {
            check(next.isNewer(than: installed), "\(next.version) is offered over \(installed.version)")
            check(
                InstallLocation.shouldReplace(
                    installedBuild: String(installed.build), ownBuild: String(next.build)),
                "and the download of \(next.version) replaces the installed copy")
        }
    }
}
