import AppKit
import TaandCore
import SwiftUI

/// A see-through panel that may sit over the menu bar and never takes focus.
final class NotchPanel: NSPanel {
    init(rect: CGRect) {
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }

    // AppKit would otherwise push the window down, below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class NotchHostingView: NSHostingView<NotchView> {
    var onPointer: () -> Void = {}
    private var pointerArea: NSTrackingArea?

    // The panel is never the active window, so let the first click count.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard pointerArea == nil else { return }   // .inVisibleRect keeps it sized
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); onPointer() }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); onPointer() }
}

@MainActor
final class NotchController: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var watchers: [AnyObject] = []
    private lazy var whileOpen = PanelWatcher(model: model)
    private var monitors: [Any] = []
    private var panel: NotchPanel?
    private var layout: NotchLayout?
    private var gate = HoverGate()
    private var recheck: DispatchWorkItem?
    private var dragCountAtPress = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.alert = { [weak self] in self?.alert($0, page: $1) }
        model.bannerChanged = { [weak self] in self?.pointerMoved() }
        watchers = [ClipboardWatcher(model: model), CalendarWatcher(model: model), FocusGuard(model: model), whileOpen, SpeedTester(model: model), Shortcut { [weak self] in self?.toggle() }]
        place()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }

        // Mouse events reach a global monitor without any permission. Only
        // keyboard events would need Accessibility access.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.mouse(type) }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.mouse(type) }
            return event
        }) { monitors.append(m) }
    }

    // Or a speed test could go on using data after Taand has quit.
    func applicationWillTerminate(_ notification: Notification) { model.stopSpeedTest() }

    /// Puts the panel on the screen with the notch, or the main one.
    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        let layout = NotchLayout(
            screen: screen.frame,
            leftArea: screen.auxiliaryTopLeftArea?.width,
            rightArea: screen.auxiliaryTopRightArea?.width,
            topInset: screen.safeAreaInsets.top,
            menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY)
        self.layout = layout
        model.notchSize = layout.notch

        if panel == nil {
            let panel = NotchPanel(rect: layout.windowRect)
            let view = NotchHostingView(rootView: NotchView(model: model))
            view.safeAreaRegions = []   // or SwiftUI keeps the content below the notch
            view.sizingOptions = []
            view.onPointer = { [weak self] in self?.pointerMoved() }
            panel.contentView = view
            panel.ignoresMouseEvents = true
            self.panel = panel
        }
        panel?.setFrame(layout.windowRect, display: true)
        panel?.orderFrontRegardless()
    }

    private func mouse(_ type: NSEvent.EventType) {
        let drags = NSPasteboard(name: .drag)
        if type == .leftMouseDown { dragCountAtPress = drags.changeCount }
        if type == .leftMouseDragged, !gate.isOpen, isInside(),
           drags.changeCount != dragCountAtPress, drags.types?.contains(.fileURL) == true {
            // A file is being carried to the notch, so meet it with the shelf.
            model.page = .shelf
            gate.openNow()
            show()
        }
        pointerMoved()
    }

    private func toggle() {
        if gate.isOpen { gate.closeNow() } else { gate.hold() }
        show()
    }

    /// Opens the panel for a few seconds to say something.
    private func alert(_ text: String, page: Page) {
        model.notice = text
        model.page = page
        gate.hold()
        show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, model.notice == text else { return }
            gate.release()
            pointerMoved()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.model.notice = nil }
        }
    }

    private func isInside() -> Bool {
        // Reaching for a notification's button shouldn't open the panel over it.
        if !gate.isOpen, !model.banners.isEmpty { return false }
        return layout?.hotRect(open: gate.isOpen).contains(NSEvent.mouseLocation) ?? false
    }

    private func pointerMoved() {
        recheck?.cancel()
        let pressed = NSEvent.pressedMouseButtons != 0
        // While a button is down, keep the state as it is: the person may be
        // dragging a file off the shelf, or a window past the notch.
        let inside = pressed ? gate.isOpen : isInside()
        if let wait = gate.update(inside: inside, now: ProcessInfo.processInfo.systemUptime) {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.pointerMoved() } }
            recheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
        }
        show()
    }

    /// Clicks go through to whatever is underneath, unless the panel is open or
    /// the pointer is on a notification.
    private func show() {
        let takesClicks = gate.isOpen || (!model.banners.isEmpty && layout?.bannerRect.contains(NSEvent.mouseLocation) == true)
        if panel?.ignoresMouseEvents != !takesClicks { panel?.ignoresMouseEvents = !takesClicks }
        if model.isOpen != gate.isOpen {
            model.now = Date()
            model.isOpen = gate.isOpen
            whileOpen.panelChanged(open: gate.isOpen)
        }
    }
}
