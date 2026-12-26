import AppKit

/// Live pictures of status items, captured off the main thread.
@MainActor
final class IconImages {
    private var cache: [CGWindowID: CGImage] = [:]
    private let queue = DispatchQueue(label: "app.tuckbar.capture", qos: .userInteractive)

    subscript(window: CGWindowID) -> CGImage? { cache[window] }

    func refresh(_ windows: [CGWindowID]) async {
        let images: [CGWindowID: CGImage] = await withCheckedContinuation { continuation in
            queue.async {
                let lock = NSLock()
                var result: [CGWindowID: CGImage] = [:]
                DispatchQueue.concurrentPerform(iterations: windows.count) { index in
                    guard let image = WindowServer.capture([windows[index]]) else { return }
                    lock.withLock { result[windows[index]] = image }
                }
                continuation.resume(returning: result)
            }
        }
        cache.merge(images) { $1 }
    }

    func forget(except windows: Set<CGWindowID>) { cache = cache.filter { windows.contains($0.key) } }

    /// The menu bar's own backdrop (wallpaper plus menu bar tint, no icons).
    static func menuBarBackdrop(in rect: CGRect) -> CGImage? {
        let windows = WindowServer.onScreenWindows().compactMap { info -> CGWindowID? in
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { return nil }
            let isWallpaper = layer <= Int(CGWindowLevelForKey(.desktopWindow))
            let isMenuBar = layer == Int(CGWindowLevelForKey(.mainMenuWindow)) && info[kCGWindowName as String] as? String == "Menubar"
            return isWallpaper || isMenuBar ? number : nil
        }
        return windows.isEmpty ? nil : WindowServer.capture(windows, rect: rect)
    }
}
