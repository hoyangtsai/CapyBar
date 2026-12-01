import AppKit

/// Which copy of an app, and which process, a bundle ID stands for. MenuBarAgent matches
/// apps by bundle ID, so CapyBar keeps checking that a pid or a bundle on disk is still
/// the one it means.
package enum AppIdentity {
    /// The pid still belongs to `bundleID` (pids get reused).
    package static func isRunning(_ bundleID: String, pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleID
    }

    /// The bundle's path with `..`, `.` and symbolic links resolved, so two spellings of
    /// one copy compare equal.
    package static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// True when LaunchServices resolves `bundleID` to exactly the bundle at `url`, which
    /// is the copy MenuBarAgent matches by bundle ID.
    package static func isResolvedCopy(bundleID: String, at url: URL?) -> Bool {
        guard !bundleID.isEmpty, let url,
            let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return false }
        return canonicalPath(resolved) == canonicalPath(url)
    }
}
