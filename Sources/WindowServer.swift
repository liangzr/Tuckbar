import AppKit

// Private window server calls. These are the only way to see status items that
// are parked off screen, and each one costs well under 100 microseconds.
@_silgen_name("CGSMainConnectionID") private func CGSMainConnectionID() -> Int32
@_silgen_name("CGSGetProcessMenuBarWindowList")
private func CGSGetProcessMenuBarWindowList(_ cid: Int32, _ target: Int32, _ capacity: Int32,
                                            _ list: UnsafeMutablePointer<UInt32>, _ count: UnsafeMutablePointer<Int32>) -> Int32
@_silgen_name("CGSGetScreenRectForWindow")
private func CGSGetScreenRectForWindow(_ cid: Int32, _ wid: UInt32, _ rect: UnsafeMutablePointer<CGRect>) -> Int32

enum WindowServer {
    private static let connection = CGSMainConnectionID()

    /// Every menu bar window ID, including off-screen status items.
    static func menuBarWindowIDs() -> [CGWindowID] {
        var list = [UInt32](repeating: 0, count: 512)
        var count: Int32 = 0
        guard CGSGetProcessMenuBarWindowList(connection, 0, Int32(list.count), &list, &count) == 0 else { return [] }
        return Array(list.prefix(Int(count)))
    }

    static func frame(of window: CGWindowID) -> CGRect? {
        var rect = CGRect.zero
        guard CGSGetScreenRectForWindow(connection, window, &rect) == 0 else { return nil }
        return rect
    }

    private typealias CreateImage = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    // Marked unavailable in the SDK, but ScreenCaptureKit refuses to capture
    // off-screen status items, and this still returns live pixels for them.
    private static let createImage: CreateImage? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return nil }
        return unsafeBitCast(symbol, to: CreateImage.self)
    }()

    /// Captures windows composited in the given (front to back) order.
    static func capture(_ windows: [CGWindowID], rect: CGRect = .null) -> CGImage? {
        var pointers = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = CFArrayCreate(nil, &pointers, pointers.count, nil) else { return nil }
        let options: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
        return createImage?(rect, array, options.rawValue)?.takeRetainedValue()
    }

    static func onScreenWindows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    }

    static func info(for windows: [CGWindowID]) -> [[String: Any]] {
        var pointers = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = CFArrayCreate(nil, &pointers, pointers.count, nil) else { return [] }
        return CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] ?? []
    }
}
