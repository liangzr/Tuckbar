import AppKit

/// The strip that drops out of the menu bar and holds the hidden icons.
@MainActor
final class BarPanel: NSPanel {
    private static let margin: CGFloat = 24 // room for the shadow
    private static let gap: CGFloat = 5
    let barView = BarView()
    private(set) var isOpen = false
    private var generation = 0
    private var backdrop: (image: CGImage, screen: CGRect)?
    private var showsScreen: (NSScreen, CGFloat)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        contentView = NSView()
        contentView?.wantsLayer = true
        contentView?.addSubview(barView)
    }

    override var canBecomeKey: Bool { false }

    func open(cells: [BarView.Cell], anchor: CGRect, screen: NSScreen, menuBarHeight: CGFloat, appearance: NSAppearance?) {
        generation += 1
        self.appearance = appearance
        let limit = screen.frame.width - 16
        let size = barView.load(cells, rowHeight: menuBarHeight, maximumWidth: limit)
        var origin = CGPoint(x: anchor.maxX - size.width, y: screen.frame.maxY - menuBarHeight - Self.gap - size.height)
        origin.x = min(max(origin.x, screen.frame.minX + 8), screen.frame.maxX - 8 - size.width)
        setFrame(CGRect(origin: origin, size: size).insetBy(dx: -Self.margin, dy: -Self.margin), display: false)
        barView.frame = CGRect(x: Self.margin, y: Self.margin, width: size.width, height: size.height)

        showsScreen = (screen, menuBarHeight)
        if backdrop?.screen != screen.frame { captureBackdrop(of: screen, menuBarHeight: menuBarHeight) }
        applyBackdrop()
        isOpen = true
        orderFrontRegardless()
        barView.animateIn(anchorX: min(max(anchor.midX - origin.x, 0), size.width))
    }

    /// Taken ahead of time: while the arrow is held down the menu bar contains its pressed
    /// highlight, which must not end up in the strip.
    func captureBackdrop(of screen: NSScreen, menuBarHeight: CGFloat) {
        guard let primary = NSScreen.screens.first else { return }
        let strip = CGRect(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY, width: screen.frame.width, height: menuBarHeight)
        backdrop = IconImages.menuBarBackdrop(in: strip).map { ($0, screen.frame) }
    }

    /// Keeps up with a changing wallpaper while the strip is open.
    func refreshBackdrop() {
        guard isOpen, NSEvent.pressedMouseButtons == 0, let (screen, height) = showsScreen else { return }
        captureBackdrop(of: screen, menuBarHeight: height)
        applyBackdrop()
    }

    private func applyBackdrop() {
        guard Preferences.barStyle == .menuBar, let backdrop else { return barView.setBackdrop(nil, part: .zero) }
        let x = (frame.minX + Self.margin - backdrop.screen.minX) / backdrop.screen.width
        barView.setBackdrop(backdrop.image, part: CGRect(x: x, y: 0, width: barView.frame.width / backdrop.screen.width, height: 1))
    }

    func dismiss() {
        guard isOpen else { return }
        isOpen = false
        generation += 1
        let current = generation
        barView.animateOut { [weak self] in
            guard let self, self.generation == current else { return }
            self.orderOut(nil)
            self.barView.unload()
        }
    }
}

@MainActor
final class BarView: NSView {
    struct Cell {
        let item: MenuBarItem
        let image: CGImage?
        let startsSection: Bool
    }

    var onClick: ((MenuBarItem, CGMouseButton, NSEvent) -> Void)?
    private static let padding: CGFloat = 6
    private static let separator: CGFloat = 9

    private let stage = CALayer()      // animated as one unit
    private let clip = CALayer()       // rounded backdrop
    private let glass = NSGlassEffectView()
    private var cells: [(cell: Cell, frame: CGRect, highlight: CALayer, icon: CALayer)] = []
    private var hovered: Int?
    private var pressed: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        glass.cornerRadius = 11
        addSubview(glass)
        stage.shadowColor = NSColor.black.cgColor
        stage.shadowOpacity = 0.32
        stage.shadowRadius = 9
        stage.shadowOffset = CGSize(width: 0, height: -3)
        clip.cornerRadius = 11
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        clip.borderWidth = 0.5
        clip.contentsGravity = .resize
        stage.addSublayer(clip)
        layer?.addSublayer(stage)
        stage.zPosition = 1
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    /// Lays the icons out right aligned, wrapping upward rows when the screen is too narrow.
    func load(_ newCells: [Cell], rowHeight: CGFloat, maximumWidth: CGFloat) -> CGSize {
        unload()
        var rows: [[(Cell, CGFloat)]] = [[]]
        var widths: [CGFloat] = [0]
        for cell in newCells.reversed() {
            let lead = cell.startsSection ? Self.separator : 0
            let width = cell.item.frame.width + lead
            if widths[widths.count - 1] + width > maximumWidth - Self.padding * 2, !rows[rows.count - 1].isEmpty {
                rows.append([]); widths.append(0)
            }
            rows[rows.count - 1].append((cell, cell.item.frame.width))
            widths[widths.count - 1] += width
        }
        let size = CGSize(width: max((widths.max() ?? 0) + Self.padding * 2, 60), height: rowHeight * CGFloat(rows.count))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.frame = CGRect(origin: .zero, size: size)
        stage.shadowPath = CGPath(roundedRect: stage.bounds, cornerWidth: 11, cornerHeight: 11, transform: nil)
        clip.frame = stage.bounds
        glass.frame = stage.bounds
        let scale = window?.backingScaleFactor ?? 2
        for (rowIndex, row) in rows.enumerated() {
            var x = size.width - Self.padding
            let y = size.height - rowHeight * CGFloat(rowIndex + 1)
            for (cell, width) in row {
                x -= width
                let frame = CGRect(x: x, y: y, width: width, height: rowHeight)
                let highlight = CALayer()
                highlight.frame = frame.insetBy(dx: 1, dy: 3)
                highlight.cornerRadius = highlight.frame.height / 2
                highlight.cornerCurve = .continuous
                highlight.backgroundColor = tint(0.2)
                highlight.opacity = 0
                let icon = CALayer()
                icon.frame = CGRect(x: x, y: y + (rowHeight - cell.item.frame.height) / 2, width: width, height: cell.item.frame.height)
                icon.contentsScale = scale
                icon.contentsGravity = .resizeAspect
                icon.contents = cell.image ?? Self.fallback(for: cell.item)
                clip.addSublayer(highlight)
                clip.addSublayer(icon)
                cells.append((cell, frame, highlight, icon))
                if cell.startsSection {
                    let line = CALayer()
                    line.frame = CGRect(x: x - Self.separator / 2, y: y + 8, width: 1, height: rowHeight - 16)
                    line.backgroundColor = tint(0.28)
                    clip.addSublayer(line)
                    x -= Self.separator
                }
            }
        }
        CATransaction.commit()
        return size
    }

    func unload() {
        hovered = nil
        pressed = nil
        cells = []
        clip.sublayers = nil
        toolTip = nil
    }

    func updateImages(_ image: (CGWindowID) -> CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for entry in cells {
            if let image = image(entry.cell.item.window) { entry.icon.contents = image }
        }
        CATransaction.commit()
    }

    func setBackdrop(_ image: CGImage?, part: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass.isHidden = image != nil
        clip.contents = image
        clip.contentsRect = image == nil ? CGRect(x: 0, y: 0, width: 1, height: 1) : part
        clip.borderColor = tint(image == nil ? 0 : 0.18)
        CATransaction.commit()
    }

    private func tint(_ alpha: CGFloat) -> CGColor {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor(white: dark ? 1 : 0, alpha: alpha).cgColor
    }

    private static func fallback(for item: MenuBarItem) -> CGImage? {
        guard let icon = NSRunningApplication(processIdentifier: item.pid)?.icon else { return nil }
        var rect = CGRect(x: 0, y: 0, width: 18, height: 18)
        return icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    // MARK: Animation

    // Core Animation runs both transitions in the render server, so they stay
    // smooth even while the main thread is busy.
    func animateIn(anchorX: CGFloat) {
        guard let layer else { return }
        layer.removeAllAnimations()
        layer.opacity = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.12
        layer.add(fade, forKey: "fade")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let spring = CASpringAnimation(perceptualDuration: 0.26, bounce: 0.14)
        spring.keyPath = "transform"
        spring.fromValue = Self.tucked(anchorX: anchorX, height: bounds.height)
        spring.toValue = CATransform3DIdentity
        layer.add(spring, forKey: "drop")
        lastAnchorX = anchorX
    }
    private var lastAnchorX: CGFloat = 0

    func animateOut(completion: @escaping () -> Void) {
        guard let layer else { return completion() }
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = 0.1
        layer.opacity = 0
        layer.add(fade, forKey: "fade")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let lift = CABasicAnimation(keyPath: "transform")
            lift.fromValue = layer.presentation()?.transform ?? CATransform3DIdentity
            lift.toValue = Self.tucked(anchorX: lastAnchorX, height: bounds.height)
            lift.duration = 0.1
            lift.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(lift, forKey: "drop")
        }
        CATransaction.commit()
    }

    /// Slightly shrunk and raised, scaled around the point under the arrow.
    private static func tucked(anchorX: CGFloat, height: CGFloat) -> CATransform3D {
        var transform = CATransform3DMakeTranslation(anchorX, height + 8, 0)
        transform = CATransform3DScale(transform, 0.95, 0.9, 1)
        return CATransform3DTranslate(transform, -anchorX, -height, 0)
    }

    // MARK: Mouse

    private func index(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return cells.firstIndex { $0.frame.contains(point) }
    }

    private func setHovered(_ index: Int?) {
        guard index != hovered else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        if let hovered { cells[hovered].highlight.opacity = 0 }
        if let index { cells[index].highlight.opacity = 1 }
        CATransaction.commit()
        hovered = index
        toolTip = index.map { cells[$0].cell.item.name }
    }

    override func mouseMoved(with event: NSEvent) { setHovered(index(at: event)) }
    override func mouseEntered(with event: NSEvent) { setHovered(index(at: event)) }
    override func mouseExited(with event: NSEvent) { setHovered(nil) }
    override func mouseDown(with event: NSEvent) { press(event) }
    override func rightMouseDown(with event: NSEvent) { press(event) }
    override func mouseUp(with event: NSEvent) { release(event, .left) }
    override func rightMouseUp(with event: NSEvent) { release(event, .right) }

    private func press(_ event: NSEvent) {
        pressed = index(at: event)
        setHovered(pressed)
        if let pressed { cells[pressed].icon.opacity = 0.6 }
    }

    private func release(_ event: NSEvent, _ button: CGMouseButton) {
        guard let pressed, cells.indices.contains(pressed) else { return }
        self.pressed = nil
        cells[pressed].icon.opacity = 1
        if index(at: event) == pressed { onClick?(cells[pressed].cell.item, button, event) }
    }
}
