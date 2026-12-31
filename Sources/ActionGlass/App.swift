import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = Settings()
    private lazy var store = Store(settings: settings)
    private lazy var notifier = Notifier(settings: settings)
    private var status: StatusController?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()
        let status = StatusController(store: store, settings: settings)
        status.openSettings = { [weak self] in self?.showSettings() }
        self.status = status
        store.onEvent = { [weak self] in self?.notifier.handle($0, $1) }
        notifier.requestPermission()
        store.start()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func woke() { store.refresh() }

    /// Opening the app again (Finder, Spotlight) shows the list, in case the icon is hidden by a full menu bar.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        status?.open()
        return false
    }

    /// actionglass://open, actionglass://settings, actionglass://refresh
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch url.host() {
            case "open": status?.open()
            case "settings": showSettings()
            case "refresh": store.refresh(repoList: true)
            default: break
            }
        }
    }

    private func showSettings() {
        status?.close()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, store: store)))
            window.title = "ActionGlass Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.setContentSize(NSSize(width: 740, height: 560))
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Without a main menu, ⌘V does not reach text fields such as the token field.
    private func installEditMenu() {
        let main = NSMenu(), edit = NSMenu(title: "Edit"), window = NSMenu(title: "Window")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for menu in [NSMenu(title: "ActionGlass"), edit, window] {
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }
        NSApp.mainMenu = main
    }
}
