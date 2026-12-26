#if TESTING
import AppKit

/// Lets a script drive the app; compiled only with TESTING=1 scripts/build.sh.
/// Commands arrive as distributed notifications, state is written to $TMPDIR.
extension Controller {
    func installTestHooks() {
        DistributedNotificationCenter.default().addObserver(forName: .init("app.tuckbar.test"), object: nil, queue: .main) { note in
            MainActor.assumeIsolated { self.handleTest(note.object as? String ?? "") }
        }
    }

    private func commandDrag(_ key: String, leftOf: Bool, _ neighbour: String, shot: String) async {
        func frame(_ key: String) -> CGRect { items.first { $0.key == key }.flatMap { WindowServer.frame(of: $0.window) } ?? .zero }
        let origin = CGEvent(source: nil)!.location
        let source = CGEventSource(stateID: .hidSystemState)
        func command(_ down: Bool) {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: down)!
            event.flags = down ? .maskCommand : []
            event.post(tap: .cghidEventTap)
        }
        func mouse(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
            event.flags = .maskCommand
            event.post(tap: .cghidEventTap)
        }
        mouse(.mouseMoved, CGPoint(x: frame(ControlItem.chevron.key).midX, y: 15))
        try? await Task.sleep(for: .milliseconds(100))
        command(true)
        try? await Task.sleep(for: .milliseconds(700))
        handleTest("shot|\(shot)|1050|0|1100|60")
        let from = frame(key), to = frame(neighbour)
        let start = CGPoint(x: from.midX, y: 15), end = CGPoint(x: leftOf ? to.minX - 4 : to.maxX + 4, y: 15)
        mouse(.mouseMoved, start); mouse(.leftMouseDown, start)
        for step in 1...30 {
            mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * CGFloat(step) / 30, y: 15))
            try? await Task.sleep(for: .milliseconds(16))
        }
        try? await Task.sleep(for: .milliseconds(150))
        mouse(.leftMouseUp, end)
        try? await Task.sleep(for: .milliseconds(80))
        command(false)
        CGWarpMouseCursorPosition(origin)
    }

    private func handleTest(_ command: String) {
        let parts = command.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        switch parts[0] {
        case "open": openBar(includingAlwaysHidden: parts.count > 1)
        case "close": closeBar()
        case "settings": onOpenSettings?()
        case "place": place(parts[1], in: Section(rawValue: parts[2])!, before: parts.count > 3 ? parts[3] : nil)
        case "click": testActivate(parts[1], button: parts.count > 2 ? .right : .left)
        case "arrange": testArrange(parts[1] == "on")
        case "shot": // shot|path|x|y|w|h
            let v = parts[2...].map { Double($0)! }
            let ids = WindowServer.onScreenWindows().compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
            if let image = WindowServer.capture(ids, rect: CGRect(x: v[0], y: v[1], width: v[2], height: v[3])) {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
            }
        case "settingsshot": testSettingsShot?(parts[1])
        case "press": // press|modifier, a real click on the arrow
            let flags: CGEventFlags = parts.count > 1 && parts[1] == "option" ? .maskAlternate : []
            let button: CGMouseButton = parts.count > 1 && parts[1] == "right" ? .right : .left
            if let arrow = items.first(where: { $0.key == ControlItem.chevron.key }) {
                Task { await Mover.click(arrow.window, button: button, flags: flags) }
            }
        case "hand": // hand|x1|y1[|x2|y2], a plain click or drag with the real pointer
            let v = parts[1...].map { Double($0)! }
            Task {
                func mouse(_ type: CGEventType, _ x: Double, _ y: Double) {
                    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)!.post(tap: .cghidEventTap)
                }
                mouse(.mouseMoved, v[0], v[1])
                try? await Task.sleep(for: .milliseconds(150))
                mouse(.leftMouseDown, v[0], v[1])
                if v.count == 4 {
                    for step in 1...25 {
                        mouse(.leftMouseDragged, v[0] + (v[2] - v[0]) * Double(step) / 25, v[1] + (v[3] - v[1]) * Double(step) / 25)
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
                try? await Task.sleep(for: .milliseconds(60))
                mouse(.leftMouseUp, v.count == 4 ? v[2] : v[0], v.count == 4 ? v[3] : v[1])
            }
        case "hover":
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: Double(parts[1])!, y: Double(parts[2])!), mouseButton: .left)!.post(tap: .cghidEventTap)
        case "cmddrag": // cmddrag|item|left or right|neighbour|screenshot, the way a hand would do it
            Task { await commandDrag(parts[1], leftOf: parts[2] == "left", parts[3], shot: parts[4]) }
        case "film": // film|prefix|count|x|y|w|h, records timestamps of consecutive captures
            let v = parts[3...].map { Double($0)! }, rect = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
            let count = Int(parts[2])!, prefix = parts[1]
            DispatchQueue.global(qos: .userInteractive).async {
                var frames: [(Double, CGImage)] = []
                let start = CFAbsoluteTimeGetCurrent()
                for _ in 0..<count {
                    let ids = WindowServer.onScreenWindows().compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
                    if let image = WindowServer.capture(ids, rect: rect) { frames.append(((CFAbsoluteTimeGetCurrent() - start) * 1000, image)) }
                }
                for (index, frame) in frames.enumerated() {
                    try? NSBitmapImageRep(cgImage: frame.1).representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: String(format: "%@_%03d_%04d.png", prefix, index, Int(frame.0))))
                }
            }
        case "dump": testDump(parts[1])
        default: break
        }
    }
}
#endif
