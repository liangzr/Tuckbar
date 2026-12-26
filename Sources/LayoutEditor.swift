import AppKit

/// Three lanes of live icons. Dragging one rearranges the real menu bar.
@MainActor
final class LayoutEditor: NSView {
    @MainActor
    private final class Tile {
        let key: String
        let name: String
        let size: CGSize
        let item: MenuBarItem?
        let layer = CALayer()

        init(item: MenuBarItem) {
            key = item.key
            name = item.name
            size = item.frame.size
            self.item = item
        }

        /// Our own arrow.
        init(arrow: MenuBarItem) {
            key = arrow.key
            name = "Tuckbar. Click it in the menu bar to show hidden icons."
            size = CGSize(width: 34, height: 26)
            item = nil
            layer.contents = LayoutEditor.badge("chevron.left", nil, size: size)
        }

        /// The spot where icons of new apps show up.
        init(newItems: Void) {
            key = newItemsKey
            name = "Icons of new apps appear here"
            size = CGSize(width: 92, height: 26)
            item = nil
            layer.contents = LayoutEditor.badge("plus", "New Items", size: size)
        }
    }

    var onHeightChange: (() -> Void)?
    private let controller: Controller
    private var lanes: [Section: [Tile]] = [:]
    private var laneLayers: [Section: CALayer] = [:]
    private var laneFrames: [Section: CGRect] = [:]
    private var labels: [Section: NSTextField] = [:]
    private var start: (Section, Int) = (.shown, 0)
    private var drag: (tile: Tile, offset: CGPoint, section: Section, index: Int)?

    private static let rowHeight: CGFloat = 34
    private static let inset: CGFloat = 8
    private static let labelHeight: CGFloat = 22
    private static let laneGap: CGFloat = 16
    private static let captions: [Section: String] = [
        .shown: "always in the menu bar",
        .hidden: "click the arrow to show",
        .alwaysHidden: "Option-click the arrow to show",
    ]

    init(controller: Controller, width: CGFloat) {
        self.controller = controller
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: 260))
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
        for section in Section.allCases {
            let lane = CALayer()
            lane.cornerRadius = 10
            lane.cornerCurve = .continuous
            lane.masksToBounds = true
            lane.contentsGravity = .resize
            lane.backgroundColor = NSColor(white: 0.25, alpha: 1).cgColor
            layer?.addSublayer(lane)
            laneLayers[section] = lane
            let label = NSTextField(labelWithAttributedString: Self.caption(for: section))
            addSubview(label)
            labels[section] = label
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: contentHeight) }
    override var mouseDownCanMoveWindow: Bool { false }
    private var contentHeight: CGFloat = 260

    private static func caption(for section: Section) -> NSAttributedString {
        let text = NSMutableAttributedString(string: section.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])
        text.append(NSAttributedString(string: "   " + captions[section]!, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
        return text
    }

    private static func badge(_ symbol: String, _ title: String?, size: CGSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 2.5, dy: 1), xRadius: 8, yRadius: 8)
            NSColor.controlAccentColor.withAlphaComponent(title == nil ? 0.9 : 0.28).setFill()
            pill.fill()
            if title != nil {
                NSColor.controlAccentColor.setStroke()
                pill.setLineDash([3, 2.5], count: 2, phase: 0)
                pill.stroke()
            }
            let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
                .withSymbolConfiguration(.init(pointSize: 10, weight: .bold).applying(.init(paletteColors: [.white])))!
            let text = NSAttributedString(string: title ?? "", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
            let gap: CGFloat = title == nil ? 0 : 4
            var x = rect.midX - (icon.size.width + gap + text.size().width) / 2
            icon.draw(in: CGRect(x: x, y: rect.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
            x += icon.size.width + gap
            text.draw(at: CGPoint(x: x, y: rect.midY - text.size().height / 2))
            return true
        }
    }

    func reload() {
        guard drag == nil else { return }
        var existing: [String: Tile] = [:]
        for tile in lanes.values.joined() { existing[tile.key] = tile }
        var next: [Section: [Tile]] = [:]
        for section in Section.allCases {
            let present = Dictionary(controller.items.map { ($0.key, $0) }) { first, _ in first }
            next[section] = controller.layout[section].compactMap { key in
                if key == newItemsKey { return existing[key] ?? Tile(newItems: ()) }
                guard let item = present[key] else { return nil }
                if key == ControlItem.chevron.key { return existing[key] ?? Tile(arrow: item) }
                if let tile = existing[key], tile.item?.window == item.window, tile.size == item.frame.size { return tile }
                return Tile(item: item)
            }
        }
        let kept = Set(next.values.joined().map { ObjectIdentifier($0) })
        for tile in lanes.values.joined() where !kept.contains(ObjectIdentifier(tile)) { tile.layer.removeFromSuperlayer() }
        lanes = next
        updateImages()
        arrange(animated: false)
    }

    func updateImages() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for tile in lanes.values.joined() {
            tile.layer.contentsScale = window?.backingScaleFactor ?? 2
            tile.layer.contentsGravity = .resizeAspect
            if let item = tile.item, let image = controller.image(for: item) { tile.layer.contents = image }
        }
        if let screen = window?.screen ?? NSScreen.main {
            let strip = CGRect(x: screen.frame.midX - bounds.width / 2, y: 0, width: bounds.width, height: 30)
            if let backdrop = IconImages.menuBarBackdrop(in: strip) { laneLayers.values.forEach { $0.contents = backdrop } }
        }
        CATransaction.commit()
    }

    /// Where every tile of a lane goes; lanes wrap when they run out of width.
    private func positions(of tiles: [Tile], top: CGFloat) -> (frames: [CGRect], bottom: CGFloat) {
        var frames: [CGRect] = []
        var x = Self.inset, y = top
        for tile in tiles {
            let width = tile.size.width
            if x + width > bounds.width - Self.inset, x > Self.inset { x = Self.inset; y += Self.rowHeight }
            frames.append(CGRect(x: x, y: y + (Self.rowHeight - tile.size.height) / 2, width: width, height: tile.size.height))
            x += width
        }
        return (frames, y + Self.rowHeight)
    }

    private func arrange(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        var y: CGFloat = 0
        for section in Section.allCases {
            labels[section]?.frame = CGRect(x: 2, y: y, width: bounds.width, height: 18)
            let top = y + Self.labelHeight
            let tiles = lanes[section] ?? []
            let (frames, bottom) = positions(of: tiles, top: top)
            let lane = CGRect(x: 0, y: top, width: bounds.width, height: bottom - top)
            laneFrames[section] = lane
            laneLayers[section]?.frame = lane
            laneLayers[section]?.borderWidth = drag?.section == section ? 2 : 0
            laneLayers[section]?.borderColor = NSColor.controlAccentColor.cgColor
            for (tile, frame) in zip(tiles, frames) {
                if tile.layer.superlayer == nil { layer?.addSublayer(tile.layer) }
                if tile !== drag?.tile { tile.layer.frame = frame }
            }
            y = bottom + Self.laneGap
        }
        CATransaction.commit()
        if contentHeight != y - Self.laneGap {
            contentHeight = y - Self.laneGap
            invalidateIntrinsicContentSize()
            onHeightChange?()
        }
    }

    private func tile(at point: CGPoint) -> (Tile, Section, Int)? {
        for section in Section.allCases {
            if let index = lanes[section]?.firstIndex(where: { $0.layer.frame.insetBy(dx: 0, dy: -2).contains(point) }) {
                return (lanes[section]![index], section, index)
            }
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        toolTip = tile(at: convert(event.locationInWindow, from: nil))?.0.name
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let (tile, section, index) = tile(at: point) else { return }
        drag = (tile, CGPoint(x: point.x - tile.layer.frame.midX, y: point.y - tile.layer.frame.midY), section, index)
        start = (section, index)
        tile.layer.zPosition = 10
        tile.layer.shadowOpacity = 0.5
        tile.layer.shadowRadius = 4
        tile.layer.shadowOffset = .zero
        tile.layer.transform = CATransform3DMakeScale(1.15, 1.15, 1)
        NSCursor.closedHand.push()
        arrange(animated: true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var current = drag else { return }
        let point = convert(event.locationInWindow, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        current.tile.layer.position = CGPoint(x: point.x - current.offset.x, y: point.y - current.offset.y)
        CATransaction.commit()
        let section = Section.allCases.min { distance(point.y, laneFrames[$0]!) < distance(point.y, laneFrames[$1]!) }!
        let others = (lanes[section] ?? []).filter { $0 !== current.tile }
        let (frames, _) = positions(of: others, top: laneFrames[section]!.minY)
        // Reading order: rows first, then horizontal midpoints.
        let index = frames.firstIndex { point.y < $0.minY - 2 || (point.y < $0.maxY + 2 && current.tile.layer.position.x < $0.midX) }
            ?? others.count
        guard section != current.section || index != current.index else { return }
        lanes[current.section]?.removeAll { $0 === current.tile }
        lanes[section]?.insert(current.tile, at: index)
        current.section = section
        current.index = index
        drag = current
        arrange(animated: true)
    }

    private func distance(_ y: CGFloat, _ rect: CGRect) -> CGFloat { y < rect.minY ? rect.minY - y : max(0, y - rect.maxY) }

    override func mouseUp(with event: NSEvent) {
        guard let current = drag else { return }
        drag = nil
        NSCursor.pop()
        current.tile.layer.zPosition = 0
        current.tile.layer.shadowOpacity = 0
        current.tile.layer.transform = CATransform3DIdentity
        arrange(animated: true)
        let lane = (lanes[current.section] ?? []).map(\.key)
        let next = current.index + 1 < lane.count ? lane[current.index + 1] : nil
        guard (current.section, current.index) != start else { return }
        controller.place(current.tile.key, in: current.section, before: next)
        reload()
    }
}
