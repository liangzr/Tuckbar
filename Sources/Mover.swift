import AppKit

@_silgen_name("CGSMainConnectionID") private func CGSMainConnectionID() -> Int32
@_silgen_name("CGSSetConnectionProperty")
private func CGSSetConnectionProperty(_ cid: Int32, _ target: Int32, _ key: CFString, _ value: CFTypeRef) -> Int32

/// Rearranges and clicks status items with synthetic events that are routed by
/// window ID, so the pointer never has to travel to the icon.
@MainActor
enum Mover {
    enum Destination { case leftOf(CGWindowID), rightOf(CGWindowID) }

    /// Tags our own events so that global monitors can ignore them.
    static let eventTag: Int64 = 0x5475636B
    private(set) static var isMoving = false
    #if TESTING
    static var log: [String] = []
    #endif

    private static let controlCenter: () -> pid_t = {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first?.processIdentifier ?? 0
    }
    private static let allowBackgroundCursorHiding: Void = {
        let cid = CGSMainConnectionID()
        _ = CGSSetConnectionProperty(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()

    static func isPlaced(_ window: CGWindowID, _ destination: Destination) -> Bool {
        guard let frame = WindowServer.frame(of: window) else { return false }
        switch destination {
        case .leftOf(let target):
            guard let other = WindowServer.frame(of: target) else { return false }
            return abs(frame.maxX - other.minX) < 1
        case .rightOf(let target):
            guard let other = WindowServer.frame(of: target) else { return false }
            return abs(other.maxX - frame.minX) < 1
        }
    }

    @discardableResult
    static func move(_ window: CGWindowID, to destination: Destination) async -> Bool {
        isMoving = true
        defer { isMoving = false }
        #if TESTING
        let began = CFAbsoluteTimeGetCurrent()
        var tries = 0
        defer { log.append("move \(window) \(destination) tries=\(tries) placed=\(isPlaced(window, destination)) ms=\(Int((CFAbsoluteTimeGetCurrent() - began) * 1000))") }
        #endif
        for retry in 0..<6 {
            if isPlaced(window, destination) { return true }
            #if TESTING
            tries += 1
            #endif
            // Never interleave with a drag or click the user is in the middle of.
            while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(30)) }
            await attempt(window, to: destination, retry: retry)
            if await poll(for: 150, until: { isPlaced(window, destination) }) { return true }
        }
        return false
    }

    private static func attempt(_ window: CGWindowID, to destination: Destination, retry: Int) async {
        let target: CGWindowID
        switch destination { case .leftOf(let id), .rightOf(let id): target = id }
        guard let origin = WindowServer.frame(of: window), let frame = WindowServer.frame(of: target) else { return }
        // Measured behaviour of Control Center: on pickup the icon leaves its slot and is
        // slotted in at the pointer. On release its left edge is compared with the midpoint
        // of every other icon in that intermediate layout. The bar is anchored right, so
        // each of the two steps shifts the target by the icon's width or not at all.
        // Aiming at the gap itself leaves half an icon of tolerance on both sides.
        let grab = pointer()
        var shift: CGFloat = 0
        if origin.minX > frame.minX { shift += origin.width }
        // Too close to call when the pointer is right above the target: alternate on retries.
        let isAmbiguous = abs(grab.x - frame.midX) < frame.width / 2 + origin.width
        if (grab.x > frame.midX) != (isAmbiguous && !retry.isMultiple(of: 2)) { shift -= origin.width }
        var drop = CGPoint(x: frame.minX + shift, y: frame.midY)
        if case .rightOf = destination { drop.x = frame.maxX + shift }

        // Pressing at the pointer's own location leaves the pointer alone. Control Center
        // needs to have picked the icon up before the release means anything.
        post(.leftMouseDown, at: grab, window: window, flags: .maskCommand)
        _ = await poll(for: 120) { WindowServer.frame(of: window)?.minX != origin.minX }
        await withPointerPreserved { post(.leftMouseUp, at: drop, window: target, flags: []) }
        #if TESTING
        let held = WindowServer.frame(of: window)?.minX ?? 0
        try? await Task.sleep(for: .milliseconds(120))
        log.append("  \(window) origin=\(origin.minX) held=\(held) target=\(frame.minX)..\(frame.maxX) drop=\(drop.x) result=\(WindowServer.frame(of: window)?.minX ?? 0) targetNow=\(WindowServer.frame(of: target)?.minX ?? 0) pointer=\(pointer())")
        #endif
    }

    /// Used for right clicks only; left clicks go through accessibility, which is faster.
    static func click(_ window: CGWindowID, button: CGMouseButton, flags: CGEventFlags) async {
        guard let frame = WindowServer.frame(of: window) else { return }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let (down, up): (CGEventType, CGEventType) =
            button == .right ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        // Unlike moves, clicks are only forwarded to the app when they are not addressed to
        // a window and the (hidden) pointer stays on the icon until the button is up again.
        await withPointerPreserved(lingering: 40) {
            post(down, at: center, window: nil, flags: flags, button: button)
            try? await Task.sleep(for: .milliseconds(40))
            post(up, at: center, window: nil, flags: flags, button: button)
        }
    }

    private static func pointer() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Posting at a location drags the pointer there, so it is hidden and put back.
    private static func withPointerPreserved(lingering milliseconds: Int = 0, _ body: () async -> Void) async {
        _ = allowBackgroundCursorHiding
        let origin = pointer()
        CGDisplayHideCursor(CGMainDisplayID())
        defer { CGDisplayShowCursor(CGMainDisplayID()) }
        await body()
        // The window server applies the event asynchronously. Wait for the jump, or a
        // warp sent too early would be overridden and strand the pointer.
        _ = await poll(for: 12) { pointer() != origin }
        if milliseconds > 0 { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        CGWarpMouseCursorPosition(origin)
        // Cancels the quarter second of ignored mouse input that follows a warp.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    private static func post(_ type: CGEventType, at point: CGPoint, window: CGWindowID?,
                             flags: CGEventFlags, button: CGMouseButton = .left) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        else { return }
        source.localEventsSuppressionInterval = 0
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: eventTag)
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        if let window {
            event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(controlCenter()))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
            event.setIntegerValueField(CGEventField(rawValue: 0x33)!, value: Int64(window)) // undocumented: event window number
        }
        event.post(tap: .cgSessionEventTap)
    }

    private static func poll(for milliseconds: Double, until condition: () -> Bool) async -> Bool {
        let deadline = CFAbsoluteTimeGetCurrent() + milliseconds / 1000
        while CFAbsoluteTimeGetCurrent() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return condition()
    }
}
