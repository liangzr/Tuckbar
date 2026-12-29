import AppKit

@MainActor
final class Controller: NSObject {
    private let chevron: NSStatusItem
    private let divider: NSStatusItem
    private let alwaysDivider: NSStatusItem
    private let resolver = ItemResolver()
    private let images = IconImages()
    private let bar = BarPanel()

    private(set) var items: [MenuBarItem] = []
    private(set) var layout = Layout()
    var onChange: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    #if TESTING
    var testSettingsShot: ((String) -> Void)?
    #endif

    private static let collapsedLength: CGFloat = 5000
    private var knownWindows: [CGWindowID] = []
    private var checkTask: Task<Void, Never>?
    private var interaction: Task<Void, Never>?
    private var barTask: Task<Void, Never>?
    private var armTask: Task<Void, Never>?
    private var isArranging = false
    private var isInteracting = false
    /// The menu of a used icon has closed, but the icon has not been tucked away yet.
    private var isLingering = false
    private static let lingerTime: TimeInterval = 5
    private var orderBeforeArranging: [String] = []
    private var draggedKey: String?
    private var failures = 0
    private var retryAfter = Date.distantPast
    private var monitors: [Any] = []
    private var barMonitors: [Any] = []

    override init() {
        // First launch: seed positions so the divider starts out next to the arrow.
        let defaults = UserDefaults.standard
        let prefix = "NSStatusItem Preferred Position "
        if defaults.object(forKey: prefix + ControlItem.chevron.rawValue) == nil {
            defaults.set(460, forKey: prefix + ControlItem.chevron.rawValue)
            defaults.set(461, forKey: prefix + ControlItem.divider.rawValue)
            defaults.set(20000, forKey: prefix + ControlItem.alwaysDivider.rawValue)
        }
        func make(_ item: ControlItem) -> NSStatusItem {
            let status = NSStatusBar.system.statusItem(withLength: 0)
            status.autosaveName = item.rawValue
            return status
        }
        chevron = make(.chevron)
        divider = make(.divider)
        alwaysDivider = make(.alwaysDivider)
        super.init()
        chevron.length = 12
        chevron.button?.target = self
        chevron.button?.action = #selector(chevronPressed)
        chevron.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        chevron.button?.toolTip = "Show hidden icons"
        updateChevron()
        collapse()
        bar.barView.onClick = { [weak self] item, button, event in
            self?.activate(item, button: button, flags: event.cgEvent?.flags ?? [])
        }
    }

    func start() {
        if let saved = Preferences.layout { layout = saved }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification] {
            workspace.addObserver(self, selector: #selector(environmentChanged), name: name, object: nil)
        }
        workspace.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // One ~0.1 ms window server call; everything else only runs when its answer changes.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        installArrangeMonitors()
        scheduleCheck(after: 0.6)
    }

    /// Puts every icon back on screen before we go away.
    func stop() {
        divider.length = 0
        bar.orderOut(nil)
    }

    // MARK: Keeping the menu bar in the saved order

    @objc private func environmentChanged() {
        // Apps add their icon some time after launching.
        scheduleCheck(after: 0.8)
    }

    @objc private func spaceChanged() {
        closeBar()
        scheduleCheck(after: 0.6) // spaces can have different wallpapers
    }

    @objc private func screensChanged() {
        closeBar()
        scheduleCheck(after: 1)
    }

    private func poll() {
        guard !isArranging, !isInteracting, !Mover.isMoving else { return }
        if WindowServer.menuBarWindowIDs() != knownWindows { scheduleCheck(after: 0.3) }
    }

    func scheduleCheck(after delay: TimeInterval) {
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.check()
        }
    }

    private var isChecking = false
    private func check() async {
        guard !isArranging, !isInteracting else { return }
        guard !isChecking else { return scheduleCheck(after: 0.5) }
        isChecking = true
        defer { isChecking = false }
        let incomplete = await refreshItems()
        guard !isArranging, !isInteracting else { return }
        guard Date() >= retryAfter else { return }
        await enforceLayout()
        if NSEvent.pressedMouseButtons == 0, Self.isMenuBarVisible(),
           let screen = NSScreen.screens.first(where: { ($0.frame.minX..<$0.frame.maxX).contains(item(ControlItem.chevron.key)?.frame.midX ?? 0) }) {
            bar.captureBackdrop(of: screen, menuBarHeight: Self.menuBarHeight(on: screen))
        }
        if incomplete { scheduleCheck(after: 1.5) }
    }

    /// Re-reads the menu bar. Returns whether some icons could not be identified yet.
    private func refreshItems() async -> Bool {
        let windows = WindowServer.menuBarWindowIDs()
        let (found, incomplete) = await resolver.resolve()
        guard found.contains(where: { $0.key == ControlItem.chevron.key }) else { return true }
        if Set(windows) != Set(knownWindows) { allowRetry() }
        knownWindows = windows
        items = found
        images.forget(except: Set(found.map(\.window)))
        if layout == Layout() { layout = layout.adopting(observed: movableOrder, dragged: nil) }
        layout.ensurePlaceholders()
        for item in found where !item.isFixed && ControlItem.allCases.allSatisfy({ $0.key != item.key })
            && layout.section(of: item.key) == nil {
            if item.isSystemModule { layout.insertIndicator(item.key) } else { layout.insertNew(item.key) }
        }
        layout.keepUnhideableShown()
        if Preferences.layout != layout { Preferences.layout = layout }
        onChange?()
        let uncached = found.filter { $0.frame.width < 1000 && images[$0.window] == nil }
        if !uncached.isEmpty { await images.refresh(uncached.map(\.window)) }
        return incomplete
    }

    private var movableOrder: [String] { items.filter { !$0.isFixed }.map(\.key) }

    private func enforceLayout() async {
        var moves = layout.moves(from: movableOrder)
        guard !moves.isEmpty else { failures = 0; return }
        // Rearranging would wake the hidden pointer over a full screen video or game.
        guard Self.isMenuBarVisible() else { return scheduleCheck(after: 5) }
        // A synthetic mouse-down would close a menu the user has open.
        while Self.isMenuOpen() { try? await Task.sleep(for: .milliseconds(250)) }
        guard !isArranging, !isInteracting else { return }
        var succeeded = true
        for move in moves {
            guard !isArranging, !isInteracting else { return }
            guard let item = item(move.key) else { continue }
            let neighbour = move.next.flatMap(item(_:)) ?? items.first(where: \.isFixed)
            guard let neighbour else { continue }
            if await !Mover.move(item.window, to: .leftOf(neighbour.window)) { succeeded = false }
        }
        _ = await refreshItems()
        moves = layout.moves(from: movableOrder)
        if succeeded && moves.isEmpty {
            failures = 0
        } else {
            // Something refuses to move. Back off, then leave it be until the menu bar changes.
            failures += 1
            guard failures < 4 else { retryAfter = .distantFuture; return }
            retryAfter = Date().addingTimeInterval(pow(2, Double(failures)))
            scheduleCheck(after: retryAfter.timeIntervalSinceNow + 0.1)
        }
    }

    private func allowRetry() {
        failures = 0
        retryAfter = .distantPast
    }

    private func item(_ key: String) -> MenuBarItem? { items.first { $0.key == key } }

    private static func isMenuBarVisible() -> Bool {
        WindowServer.onScreenWindows().contains {
            ($0[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.mainMenuWindow))
                && $0[kCGWindowName as String] as? String == "Menubar"
        }
    }

    private static func isMenuOpen() -> Bool {
        WindowServer.onScreenWindows().contains { ($0[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.popUpMenuWindow))
            && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != getpid() }
    }

    /// Called by the settings window.
    func place(_ key: String, in section: Section, before next: String?) {
        layout.move(key, to: section, before: next)
        layout.keepUnhideableShown()
        Preferences.layout = layout
        allowRetry()
        onChange?()
        scheduleCheck(after: 0.05)
    }

    func currentItems(in section: Section) -> [MenuBarItem] {
        layout[section].compactMap { key in items.first { $0.key == key } }
    }

    func image(for item: MenuBarItem) -> CGImage? { images[item.window] }
    func refreshImages() async { await images.refresh(items.filter { $0.frame.width < 1000 }.map(\.window)) }

    // MARK: Hiding and arranging

    private func collapse() {
        divider.button?.image = nil
        alwaysDivider.length = 10 // already off screen; Control Center refuses to drag zero-width items
        divider.length = Self.collapsedLength
    }

    private func expand() {
        divider.button?.image = Self.symbol("line.diagonal", "Hidden icons start here")
        alwaysDivider.button?.image = Self.symbol("chevron.left.2", "Icons to the left are always hidden")
        divider.length = 8
        alwaysDivider.length = 10
    }

    /// Holding Command over the menu bar reveals everything for dragging.
    private func installArrangeMonitors() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Mover.eventTag else { return }
            self?.arrangeEvent(event)
        }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .leftMouseDown, .leftMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handler($0); return $0 }) { monitors.append(monitor) }
    }

    private func arrangeEvent(_ event: NSEvent) {
        let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .function]) == .command
        switch event.type {
        case .flagsChanged where command && Self.pointerIsInMenuBar:
            armTask?.cancel()
            armTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, Self.pointerIsInMenuBar else { return }
                self?.beginArranging()
            }
        case .leftMouseDown where command && Self.pointerIsInMenuBar:
            armTask?.cancel()
            let point = NSEvent.mouseLocation
            let grabbed = items.first {
                guard $0.key != ControlItem.divider.key || isArranging, let frame = WindowServer.frame(of: $0.window) else { return false }
                return (frame.minX..<frame.maxX).contains(point.x)
            }
            beginArranging()
            if isArranging { draggedKey = grabbed?.key }
        case .flagsChanged, .leftMouseUp:
            armTask?.cancel()
            if isArranging, NSEvent.pressedMouseButtons & 1 == 0, !NSEvent.modifierFlags.contains(.command) { endArranging() }
        default: break
        }
    }

    private static var pointerIsInMenuBar: Bool {
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }) else { return false }
        return point.y >= screen.frame.maxY - menuBarHeight(on: screen)
    }

    private static func menuBarHeight(on screen: NSScreen) -> CGFloat {
        let visible = screen.frame.maxY - screen.visibleFrame.maxY
        return visible > 10 ? visible : max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
    }

    private func beginArranging() {
        if isLingering {
            interaction?.cancel()
            isLingering = false
            isInteracting = false
        }
        guard !isArranging, !isInteracting, !Mover.isMoving, !items.isEmpty, Self.isMenuBarVisible() else { return }
        isArranging = true
        draggedKey = nil
        checkTask?.cancel()
        closeBar()
        orderBeforeArranging = movableOrder
        expand()
    }

    private func endArranging() {
        Task {
            try? await Task.sleep(for: .milliseconds(350)) // let the dropped icon settle
            guard isArranging, NSEvent.pressedMouseButtons & 1 == 0 else { return }
            let (found, _) = await resolver.resolve()
            if found.contains(where: { $0.key == ControlItem.chevron.key }) { items = found }
            // Without a drag, a different order is macOS shuffling icons, not a wish.
            if let draggedKey, movableOrder != orderBeforeArranging {
                let visiting = layout.visiting(in: orderBeforeArranging).subtracting([draggedKey])
                layout = layout.adopting(observed: movableOrder.filter { !visiting.contains($0) }, dragged: draggedKey)
                Preferences.layout = layout
                allowRetry()
                onChange?()
            }
            collapse()
            isArranging = false
            scheduleCheck(after: 0.2)
        }
    }

    // MARK: The bar

    @objc private func chevronPressed() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) { return showMenu() }
        guard !event.modifierFlags.contains(.command) else { return }
        if bar.isOpen { return closeBar() }
        let includingAlwaysHidden = event.modifierFlags.contains(.option)
        Task {
            // Some popovers never close by themselves; the arrow must work regardless.
            interaction?.cancel()
            await interaction?.value
            openBar(includingAlwaysHidden: includingAlwaysHidden)
        }
    }

    func openBar(includingAlwaysHidden: Bool) {
        guard !isInteracting, !isArranging else { return }
        let always = includingAlwaysHidden ? currentItems(in: .alwaysHidden) : []
        let hidden = currentItems(in: .hidden)
        let visible = always + hidden
        guard !visible.isEmpty, let frame = item(ControlItem.chevron.key).flatMap({ WindowServer.frame(of: $0.window) }),
              let primary = NSScreen.screens.first else { return }
        var anchor = frame
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) } ?? primary
        // `frame` describes the arrow on one display; on any other, open under the pointer.
        if !(screen.frame.minX...screen.frame.maxX).contains(frame.midX) { anchor.origin.x = point.x - frame.width / 2 }
        let origin = anchor
        barTask?.cancel()
        barTask = Task {
            // Open at once with the last known pictures and bring them up to date right after.
            #if TESTING
            let began = CFAbsoluteTimeGetCurrent()
            #endif
            if visible.contains(where: { images[$0.window] == nil }) { await images.refresh(visible.map(\.window)) }
            guard !Task.isCancelled else { return }
            let cells = visible.enumerated().map { index, item in
                BarView.Cell(item: item, image: images[item.window], startsSection: !always.isEmpty && index == always.count)
            }
            bar.open(cells: cells, anchor: origin, screen: screen, menuBarHeight: Self.menuBarHeight(on: screen),
                     appearance: chevron.button?.effectiveAppearance)
            updateChevron()
            installBarMonitors()
            #if TESTING
            let opened = CFAbsoluteTimeGetCurrent()
            #endif
            while !Task.isCancelled {
                await images.refresh(visible.map(\.window))
                guard !Task.isCancelled else { return }
                bar.barView.updateImages { images[$0] }
                #if TESTING
                if Mover.log.last?.hasPrefix("bar") != true || CFAbsoluteTimeGetCurrent() - opened < 0.5 {
                    Mover.log.append("bar open=\(Int((opened - began) * 1000))ms refresh=\(Int((CFAbsoluteTimeGetCurrent() - opened) * 1000))ms")
                }
                #endif
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                bar.refreshBackdrop()
            }
        }
    }

    @objc func closeBar() {
        barTask?.cancel()
        barMonitors.forEach(NSEvent.removeMonitor)
        barMonitors = []
        guard bar.isOpen else { return }
        bar.dismiss()
        updateChevron()
    }

    private func installBarMonitors() {
        let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Mover.eventTag else { return }
            // The arrow toggles the bar itself.
            if let frame = item(ControlItem.chevron.key).flatMap({ WindowServer.frame(of: $0.window) }),
               let location = event.cgEvent?.location, frame.contains(location) { return }
            closeBar()
        }
        let keys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.closeBar() }
        }
        barMonitors = [clicks, keys].compactMap { $0 }
    }

    private func updateChevron() {
        chevron.button?.image = Self.symbol(bar.isOpen ? "chevron.down" : "chevron.left", "Tuckbar")
    }

    private static func symbol(_ name: String, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
    }

    private func showMenu() {
        closeBar()
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Tuckbar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        chevron.menu = menu
        chevron.button?.performClick(nil)
        chevron.menu = nil
    }

    @objc private func openSettings() { onOpenSettings?() }

    // MARK: Using a hidden icon

    /// Brings the icon next to the arrow, clicks it there so that its menu opens
    /// in a sensible place, and tucks it away again a little after the user is done.
    private func activate(_ item: MenuBarItem, button: CGMouseButton, flags: CGEventFlags) {
        closeBar()
        guard !isInteracting, let arrow = self.item(ControlItem.chevron.key) else { return }
        isInteracting = true
        checkTask?.cancel()
        let flags = flags.intersection([.maskAlternate, .maskShift, .maskControl])
        interaction = Task {
            if await Mover.move(item.window, to: .leftOf(arrow.window)) {
                // Keep our order current: the user may start rearranging while the icon lingers.
                items.removeAll { $0.key == item.key }
                items.insert(item, at: items.firstIndex { $0.key == arrow.key } ?? items.endIndex)
                let before = Self.windowNumbers()
                let pressed = button == .left ? await resolver.press(item) : false
                if !pressed { await Mover.click(item.window, button: button, flags: flags) }
                await waitUntilFinished(with: item, before: before)
            }
            isLingering = false
            isInteracting = false
            scheduleCheck(after: 0)
        }
    }

    private static func windowNumbers() -> Set<CGWindowID> {
        Set(WindowServer.onScreenWindows().compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
    }

    /// Waits until the menu or popover that the click opened has been gone for a while.
    /// Opening it again in the meantime starts the wait over.
    private func waitUntilFinished(with item: MenuBarItem, before: Set<CGWindowID>) async {
        var lastUsed = Date()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(120))
            let frame = WindowServer.frame(of: item.window) ?? .zero
            let isOpen = WindowServer.onScreenWindows().contains { info in
                guard let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value, !before.contains(number),
                      (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == item.pid,
                      let layer = info[kCGWindowLayer as String] as? Int,
                      let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: dictionary) else { return false }
                // An ordinary app window is not attached to the icon, unless it hangs right below it.
                let isAttached = bounds.minY < frame.maxY + 40 && bounds.minX < frame.maxX + 20 && bounds.maxX > frame.minX - 20
                return bounds.width > 20 && bounds.height > 20 && (layer > 0 || isAttached)
            }
            if isOpen { lastUsed = Date() }
            isLingering = !isOpen
            if Date().timeIntervalSince(lastUsed) > Self.lingerTime { return }
        }
    }

    #if TESTING
    func testActivate(_ key: String, button: CGMouseButton) {
        guard let item = item(key) else { return }
        activate(item, button: button, flags: [])
    }
    func testDump(_ path: String) {
        var text = items.map { "\($0.window) \($0.key) x=\(WindowServer.frame(of: $0.window)?.minX ?? 0) w=\($0.frame.width)" }.joined(separator: "\n")
        text += "\nmoves=\(layout.moves(from: movableOrder)) failures=\(failures) checking=\(isChecking) interacting=\(isInteracting) arranging=\(isArranging) bar=\(bar.isOpen) \(bar.frame)\n"
        text += "missing=\(layout.sequence.filter { key in !items.contains { $0.key == key } })\n" + Mover.log.joined(separator: "\n") + "\n"
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }
    func testArrange(_ on: Bool) { on ? beginArranging() : endArranging() }
    #endif
}
