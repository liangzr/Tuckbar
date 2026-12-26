import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: Controller?
    private var settings: SettingsWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if others.contains(where: { $0 != .current }) { return NSApp.terminate(nil) }
        Task {
            await waitForPermissions()
            let controller = Controller()
            let settings = SettingsWindow(controller: controller)
            controller.onOpenSettings = { settings.show() }
            controller.start()
            #if TESTING
            controller.installTestHooks()
            controller.testSettingsShot = { settings.testShot($0) }
            #endif
            self.controller = controller
            self.settings = settings
        }
    }

    private func waitForPermissions() async {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            while !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(1)) }
        }
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            while !CGPreflightScreenCaptureAccess() { try? await Task.sleep(for: .seconds(1)) }
        }
    }

    /// Opening the app again is the way in when the arrow is out of reach.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settings?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { controller?.stop() }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
