import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
// Launch Services already guards identical bundles. An instrumented build
// with a separate preference domain must not add another set of live panels.
if NSRunningApplication.runningApplications(withBundleIdentifier: "com.kirbybach.DockPing")
    .contains(where: { $0.processIdentifier != getpid() && !$0.isTerminated && $0.isFinishedLaunching }) {
    exit(0)
}
let controller = MainActor.assumeIsolated { PingController() }
app.delegate = controller
app.run()
