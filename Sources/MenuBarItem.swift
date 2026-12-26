import AppKit

struct MenuBarItem: Equatable {
    let window: CGWindowID
    /// Stable across launches: "<bundle id>:<status item autosave name>".
    let key: String
    let frame: CGRect
    let pid: pid_t
    let name: String

    /// macOS pins these to the right edge; they can be neither moved nor hidden.
    var isFixed: Bool { key == "com.apple.controlcenter:Clock" || key.hasPrefix("com.apple.controlcenter:BentoBox") }
    var isSystemModule: Bool { key.hasPrefix("com.apple.controlcenter:") }
}

/// Resolves which app owns each status item.
///
/// On macOS 26 every status item window belongs to Control Center, so the real
/// owner is found by matching window frames with each app's accessibility tree.
/// Results are cached per window: an unchanged menu bar costs no AX traffic.
/// All state is confined to `queue`.
final class ItemResolver: @unchecked Sendable {
    private struct Owner { let pid: pid_t; let bundleID: String; let name: String }
    private var owners: [CGWindowID: Owner] = [:]
    private var misses: [CGWindowID: Int] = [:]
    private let queue = DispatchQueue(label: "app.tuckbar.resolver", qos: .userInitiated)
    private static let maximumMisses = 5

    /// Returns items ordered left to right, and whether some owners are still unknown.
    func resolve() async -> (items: [MenuBarItem], incomplete: Bool) {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.resolveNow()) }
        }
    }

    private func resolveNow() -> ([MenuBarItem], Bool) {
        var raw: [(window: CGWindowID, title: String, frame: CGRect, owner: pid_t)] = []
        for info in WindowServer.info(for: WindowServer.menuBarWindowIDs()) {
            guard let window = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  (info[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.statusWindow)),
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let frame = WindowServer.frame(of: window) else { continue }
            raw.append((window, info[kCGWindowName as String] as? String ?? "", frame, pid))
        }
        // Each display carries its own copy of the menu bar. Keep the one that holds our chevron.
        if let row = raw.first(where: { $0.title == ControlItem.chevron.rawValue })?.frame.minY {
            raw.removeAll { $0.frame.minY != row }
        }
        raw.sort { $0.frame.minX < $1.frame.minX }

        let live = Set(raw.map(\.window))
        owners = owners.filter { live.contains($0.key) }
        misses = misses.filter { live.contains($0.key) }
        let own = Owner(pid: getpid(), bundleID: "tuckbar", name: "Tuckbar")
        for entry in raw where owners[entry.window] == nil {
            if ControlItem(rawValue: entry.title) != nil {
                owners[entry.window] = own
            } else if Self.isControlCenterModule(entry.title) {
                owners[entry.window] = Owner(pid: entry.owner, bundleID: "com.apple.controlcenter", name: entry.title)
            }
        }

        let unknown = raw.filter { owners[$0.window] == nil && misses[$0.window, default: 0] < Self.maximumMisses }
        if !unknown.isEmpty {
            let extras = Self.sweepAccessibility()
            for entry in unknown {
                let match = extras.min { abs($0.frame.midX - entry.frame.midX) < abs($1.frame.midX - entry.frame.midX) }
                if let match, abs(match.frame.midX - entry.frame.midX) < 6 {
                    owners[entry.window] = match.owner
                } else {
                    misses[entry.window, default: 0] += 1
                }
            }
        }

        var seen: [String: Int] = [:]
        var items: [MenuBarItem] = []
        for entry in raw {
            guard let owner = owners[entry.window] else { continue }
            var key = "\(owner.bundleID):\(entry.title)"
            seen[key, default: 0] += 1
            if let count = seen[key], count > 1 { key += "#\(count)" }
            items.append(MenuBarItem(window: entry.window, key: key, frame: entry.frame, pid: owner.pid, name: owner.name))
        }
        let incomplete = raw.contains { owners[$0.window] == nil && misses[$0.window, default: 0] < Self.maximumMisses }
        return (items, incomplete)
    }

    /// Control Center's own modules use bare CamelCase names, apps use reverse-DNS or "Item-N".
    private static func isControlCenterModule(_ title: String) -> Bool {
        let modules = ["Clock", "BentoBox", "WiFi", "Sound", "Battery", "Bluetooth", "AirDrop", "FocusModes", "AudioVideoModule",
                       "Display", "NowPlaying", "ScreenMirroring", "StageManager", "UserSwitcher", "KeyboardBrightness",
                       "AccessibilityShortcuts", "Hearing", "MusicRecognition", "FaceTime", "Weather"]
        return modules.contains { title == $0 || title.hasPrefix($0 + "-") }
    }

    private static func sweepAccessibility() -> [(frame: CGRect, owner: Owner)] {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier != "com.apple.controlcenter" && $0.processIdentifier != getpid()
        }
        let lock = NSLock()
        var result: [(CGRect, Owner)] = []
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let app = apps[index]
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.5)
            guard let bar = attribute(element, "AXExtrasMenuBar"),
                  let children = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return }
            let owner = Owner(pid: app.processIdentifier,
                              bundleID: app.bundleIdentifier ?? app.executableURL?.lastPathComponent ?? "unknown",
                              name: app.localizedName ?? "Unknown")
            for child in children {
                var frame = CGRect.zero
                guard let value = attribute(child, "AXFrame"), AXValueGetValue(value as! AXValue, .cgRect, &frame),
                      frame.width > 0 else { continue }
                lock.withLock { result.append((frame, owner)) }
            }
        }
        return result
    }

    /// Asks the owning app to activate its icon. Unlike a synthetic click this works even
    /// while Control Center is still settling a move. Returns false if the app has no such icon.
    func press(_ item: MenuBarItem, action: String = kAXPressAction) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                let app = AXUIElementCreateApplication(item.pid)
                AXUIElementSetMessagingTimeout(app, 0.5)
                guard let element = Self.settledElement(of: app, for: item.window) else { return continuation.resume(returning: false) }
                var names: CFArray?
                AXUIElementCopyActionNames(element, &names)
                guard (names as? [String])?.contains(action) == true else { return continuation.resume(returning: false) }
                // Apps answer only after the menu they opened has closed, so do not wait for it.
                continuation.resume(returning: true)
                AXUIElementPerformAction(element, action as CFString)
            }
        }
    }

    /// The app learns about a move slightly later than the window server. Pressing before
    /// that would open the menu at the icon's old, off-screen position.
    private static func settledElement(of app: AXUIElement, for window: CGWindowID) -> AXUIElement? {
        var nearest: AXUIElement?
        for _ in 0..<60 {
            guard let frame = WindowServer.frame(of: window), let bar = attribute(app, "AXExtrasMenuBar"),
                  let children = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
            var best = CGFloat.infinity
            for child in children {
                var other = CGRect.zero
                guard let value = attribute(child, "AXFrame"), AXValueGetValue(value as! AXValue, .cgRect, &other) else { continue }
                if abs(other.midX - frame.midX) < best { best = abs(other.midX - frame.midX); nearest = child }
            }
            if best < 6 { return nearest }
            usleep(5000)
        }
        return nearest
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
