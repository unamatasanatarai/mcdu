import Cocoa
import os

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: AppConfig.bundleIdentifier, category: "Application")

    // Created on first use so tests can build a delegate without allocating a window.
    private lazy var window: NSWindow = createWindow()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = Self.makeMainMenu(target: self)
        showWindow()
        Self.logger.info("\(AppConfig.appName, privacy: .public) started.")
    }

    public func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func makeMainMenu(target: AnyObject) -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(submenuItem(makeAppMenu(target: target)))
        let windowMenu = makeWindowMenu()
        mainMenu.addItem(submenuItem(windowMenu))
        NSApp.windowsMenu = windowMenu
        return mainMenu
    }

    private static func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    static func makeAppMenu(target: AnyObject) -> NSMenu {
        let name = AppConfig.appName
        let menu = NSMenu(title: name)
        let about = NSMenuItem(title: "About \(name)", action: #selector(showAboutPanel(_:)), keyEquivalent: "")
        about.target = target
        menu.addItem(about)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Hide \(name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(hideOthers)
        menu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }

    static func makeWindowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        menu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        menu.addItem(NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        return menu
    }

    static func aboutCreditsAttributedString(urlString: String = AppConfig.repositoryURL) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        let credits = NSMutableAttributedString(
            string: urlString,
            attributes: [.font: NSFont.systemFont(ofSize: 11), .paragraphStyle: paragraphStyle]
        )
        if let url = URL(string: urlString) {
            credits.addAttribute(.link, value: url, range: NSRange(location: 0, length: credits.length))
        }
        return credits
    }

    @objc func showAboutPanel(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: Self.aboutCreditsAttributedString()])
    }

    /// Builds the main window without showing it (S6/S10 replace its content with the grid view).
    /// A 100×30-cell window (minimum 60×10) showing the step-S6 sample screen.
    func createWindow() -> NSWindow {
        let grid = GridView(frame: .zero)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: grid.size(rows: 30, cols: 100)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        win.title = AppConfig.displayName
        win.isReleasedWhenClosed = false
        win.contentMinSize = grid.size(rows: 10, cols: 60)
        grid.onResize = { [weak grid] rows, cols in grid?.screen = Screen.sample(rows: rows, cols: cols) }
        win.contentView = grid
        win.initialFirstResponder = grid
        win.center()
        return win
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
