import AppKit
import ServiceManagement

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let controller: Controller
    private let editor: LayoutEditor
    private let window: NSWindow
    private let loginSwitch = NSSwitch()
    private var refreshTask: Task<Void, Never>?

    init(controller: Controller) {
        self.controller = controller
        editor = LayoutEditor(controller: controller, width: 720)
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 768, height: 480),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.title = "Tuckbar"
        window.isReleasedWhenClosed = false
        window.delegate = self

        let hint = NSTextField(labelWithString: "Drag icons between rows, or hold ⌘ and drag in the menu bar itself. New apps appear at “New Items”.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        loginSwitch.controlSize = .small
        loginSwitch.target = self
        loginSwitch.action = #selector(toggleLogin)
        let style = popUp(BarStyle.allCases.map(\.title), selected: BarStyle.allCases.firstIndex(of: Preferences.barStyle)!,
                          action: #selector(changeStyle))
        let options = NSStackView(views: [
            label("Bar style"), style, spacer(20), label("Launch at login"), loginSwitch,
        ])
        options.spacing = 8

        let stack = NSStackView(views: [editor, hint, options])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.setCustomSpacing(20, after: hint)
        stack.edgeInsets = NSEdgeInsets(top: 44, left: 24, bottom: 22, right: 24)
        window.contentView = stack
        editor.onHeightChange = { [weak self] in self?.fitWindow() }
        controller.onChange = { [weak self] in
            guard let self, self.window.isVisible else { return }
            self.reload()
        }
    }

    private func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }
    private func spacer(_ width: CGFloat) -> NSView {
        let view = NSView()
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
        return view
    }
    private func popUp(_ titles: [String], selected: Int, action: Selector) -> NSPopUpButton {
        let button = NSPopUpButton()
        button.addItems(withTitles: titles)
        button.selectItem(at: selected)
        button.target = self
        button.action = action
        return button
    }

    func show() {
        controller.closeBar()
        loginSwitch.state = SMAppService.mainApp.status == .enabled ? .on : .off
        editor.reload()
        fitWindow()
        if !window.isVisible { window.center() }
        // A background app is often refused polite activation, which would leave the window buried.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.controller.refreshImages()
                self?.editor.updateImages()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        controller.scheduleCheck(after: 0)
    }

    /// Follows the content when a lane wraps, keeping the title bar where it is.
    private func fitWindow() {
        guard let content = window.contentView else { return }
        let height = window.frameRect(forContentRect: CGRect(origin: .zero, size: content.fittingSize)).height
        var frame = window.frame
        guard height != frame.height else { return }
        frame.origin.y += frame.height - height
        frame.size.height = height
        window.setFrame(frame, display: true)
    }

    private func reload() {
        Task {
            await controller.refreshImages()
            editor.reload()
        }
    }

    func windowWillClose(_ notification: Notification) { refreshTask?.cancel() }

    @objc private func changeStyle(_ sender: NSPopUpButton) { Preferences.barStyle = BarStyle.allCases[sender.indexOfSelectedItem] }
    @objc private func toggleLogin(_ sender: NSSwitch) {
        do {
            if sender.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            sender.state = SMAppService.mainApp.status == .enabled ? .on : .off
            NSAlert(error: error).runModal()
        }
    }

    #if TESTING
    /// Renders off screen without activating, so tests never cover the user's work.
    func testShot(_ path: String) {
        Task {
            await controller.refreshImages()
            editor.reload()
            fitWindow()
            window.setFrameOrigin(CGPoint(x: -6000, y: 100))
            window.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(400))
            if let image = WindowServer.capture([CGWindowID(window.windowNumber)]) {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            window.orderOut(nil)
        }
    }
    #endif
}
