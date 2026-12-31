import ActionGlassCore
import AppKit
import SwiftUI

final class GlassPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Owns the menu bar item and the glass panel under it.
final class StatusController: NSObject {
    private let store: Store
    private let settings: Settings
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel: GlassPanel
    private let glass = NSGlassEffectView()
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    private var phase = 0.0
    private var shown: (icon: IconState, badge: Bool) = (.idle, false)
    private var lastRender = Date.distantPast
    private var autoClosed = Date.distantPast
    private var outsideClicks: Any?
    private var contentHeight: CGFloat = 200
    var openSettings: () -> Void = {}

    init(store: Store, settings: Settings) {
        self.store = store
        self.settings = settings
        panel = GlassPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()

        item.autosaveName = "ActionGlass"
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageLeading

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the window shadow is square; the glass draws its own
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.onCancel = { [weak self] in self?.close() }

        let root = PanelView(store: store, settings: settings, close: { [weak self] in self?.close() },
                             openSettings: { [weak self] in self?.close(); self?.openSettings() },
                             onHeight: { [weak self] in self?.resize(to: $0) })
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [] // the panel is sized from the reported content height
        glass.cornerRadius = 26
        glass.contentView = host
        panel.contentView = glass

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(self, selector: #selector(closeFromNotification), name: name, object: nil)
        }
        observe()
    }

    // MARK: Icon

    private func observe() {
        withObservationTracking { render() } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private var state: (icon: IconState, lead: WorkflowRun?, runs: [WorkflowRun]) {
        let runs = store.runs, now = Date()
        // Runs waiting for an approval can sit for days, so they do not count as activity here.
        let running = runs.filter { $0.phase == .running }
        if let lead = running.last { // the oldest is the closest to finishing
            return (.running(fraction: store.progress(of: lead, at: now).fraction, count: running.count), lead, runs)
        }
        let queued = runs.filter { $0.phase == .queued }
        if !queued.isEmpty { return (.queued(count: queued.count), queued.last, runs) }
        if store.error != nil && (store.lastUpdate.map { now.timeIntervalSince($0) > 180 } ?? true) { return (.offline, nil, runs) }
        guard let last = Overview.latestFinished(in: runs) else { return (.idle, nil, runs) }
        let visible = switch settings.prefs.hold {
        case .always: true
        case .untilViewed: last.updatedAt > store.lastViewed
        case .minutes5: now.timeIntervalSince(last.updatedAt) < 300
        case .hour: now.timeIntervalSince(last.updatedAt) < 3600
        }
        return (visible ? (last.phase == .success ? .success : .failure) : .idle, last, runs)
    }

    private func render() {
        guard let button = item.button else { return }
        let prefs = settings.prefs, now = Date()
        let (icon, lead, runs) = state
        let failures = Overview.unresolvedFailures(in: runs, since: store.lastViewed)
        let badge = prefs.failureBadge && !failures.isEmpty && icon != .failure
        shown = (icon, badge)
        lastRender = now
        drawIcon()

        var text = ""
        if case .running(let fraction, let count) = icon, let lead {
            let percent = fraction.map { "\(Int($0 * 100))%" }
            let elapsed = Format.duration(lead.duration(at: now))
            text = switch prefs.iconText {
            case .none: ""
            case .count: "\(count)"
            case .percent: percent ?? elapsed
            case .elapsed: elapsed
            case .remaining: store.progress(of: lead, at: now).remaining.map { "−" + Format.duration($0) } ?? elapsed
            case .repo: "\(lead.repoShort) \(percent ?? elapsed)"
            case .step: store.jobs(for: lead).lazy.compactMap(\.currentStep).first?.name ?? "Starting"
            }
            if text.count > 28 { text = text.prefix(27) + "…" }
        }
        if button.title != text {
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.title = text
        }

        let summary = switch icon {
        case .running(_, let count): "\(count) GitHub \(count == 1 ? "action" : "actions") running"
        case .queued(let count): "\(count) GitHub \(count == 1 ? "action" : "actions") queued"
        case .success: "Last action succeeded"
        case .failure: "Last action failed"
        case .idle: "No actions running"
        case .offline: "GitHub is unreachable"
        }
        let tip = summary + (lead.map { "\n\($0.repo) · \($0.workflow)" } ?? "")
        if button.toolTip != tip { button.toolTip = tip; button.setAccessibilityLabel(summary) }

        schedule(icon.isAnimated ? (prefs.animateIcon ? 0.25 : 1) : 15)
    }

    private func drawIcon() {
        let prefs = settings.prefs
        item.button?.image = StatusIcon.image(shown.icon, prefs: prefs, phase: prefs.animateIcon ? phase : 0, badge: shown.badge)
    }

    private func schedule(_ interval: TimeInterval) {
        guard interval != timerInterval else { return }
        timer?.invalidate()
        timerInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.phase = (self.phase + interval / 2).truncatingRemainder(dividingBy: 1)
                // Animation frames only redraw the icon; the state behind it is worked out once a second.
                if Date().timeIntervalSince(self.lastRender) >= 0.95 { self.render() } else { self.drawIcon() }
            }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Panel

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true { showMenu() } else { toggle() }
    }

    func toggle() {
        if panel.isVisible { return close() }
        // A click on the icon can first close the panel as a click elsewhere. It must not open it again.
        if Date().timeIntervalSince(autoClosed) < 0.3 { return }
        open()
    }

    private func autoClose() {
        guard panel.isVisible else { return }
        close()
        autoClosed = Date()
    }

    func open() {
        applyLook()
        place()
        panel.makeKeyAndOrderFront(nil)
        item.button?.highlight(true)
        store.refresh()
        if outsideClicks == nil {
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                guard let self else { return }
                // A click on our own icon is handled by `clicked`. Closing here too would reopen the panel.
                if let frame = self.item.button?.window?.frame, frame.contains(NSEvent.mouseLocation) { return }
                self.autoClose()
            }
        }
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        item.button?.highlight(false)
        store.markViewed()
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
    }

    @objc private func closeFromNotification(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier { autoClose() }
    }

    private func applyLook() {
        let prefs = settings.prefs
        glass.style = prefs.glass == .clear ? .clear : .regular
        glass.tintColor = prefs.tintGlass ? NSColor(hex: prefs.runningColor).withAlphaComponent(0.18) : nil
    }

    private func resize(to height: CGFloat) {
        guard abs(height - contentHeight) > 0.5 else { return }
        contentHeight = height
        // SwiftUI reports this from inside a layout pass. Resizing the window there leaves it with a wrong
        // frame, partly above the screen, so wait for the pass to end.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.place()
        }
    }

    private func place() {
        let anchor = item.button?.window?.frame ?? .zero
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width = settings.prefs.panelWidth
        let height = min(contentHeight, visible.height - 16)
        // An icon hidden behind the notch reports no usable frame. The panel then opens top right instead of nowhere.
        let hasAnchor = anchor.width > 0 && screen?.frame.intersects(anchor) == true
        let wanted = hasAnchor ? anchor.midX - width / 2 : visible.maxX - width - 8
        let x = min(max(wanted, visible.minX + 8), visible.maxX - width - 8)
        panel.setFrame(NSRect(x: x, y: visible.maxY - height - 6, width: width, height: height), display: true)
    }

    private func showMenu() {
        close()
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "") {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        add("Refresh Now", #selector(menuRefresh), "r")
        add("Settings…", #selector(menuSettings), ",")
        menu.addItem(.separator())
        add("Quit ActionGlass", #selector(menuQuit), "q")
        guard let button = item.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }

    @objc private func menuRefresh() { store.refresh(repoList: true) }
    @objc private func menuSettings() { openSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
