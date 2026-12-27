import Cocoa
import os

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: AppConfig.bundleIdentifier, category: "Application")

    /// The parsed command line (SPEC.md §12.1).
    let invocation: Invocation
    private(set) var controllers: [WindowController] = []

    init(invocation: Invocation = Invocation()) {
        self.invocation = invocation
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = Self.makeMainMenu(target: self)
        do {
            open(try Self.loadSession(invocation))
        } catch {
            Headless.writeAll("\(error)\n", to: STDERR_FILENO)
            exit(1)
        }
        NSApp.activate(ignoringOtherApps: true)
        Self.logger.info("\(AppConfig.appName, privacy: .public) started.")
    }

    /// The tree to browse: the export given with -f, else a scan of the given directory; nil when
    /// neither was given (the sample screen until the open panel exists, step S10).
    static func loadSession(_ inv: Invocation) throws -> Session? {
        if let file = inv.importFile {
            let root = try JSONImport.load(file, extended: inv.options.extended)
            return Session(browser: Browser(root: root, options: inv.options, imported: true))
        }
        guard let dir = inv.scanDir else { return nil }
        let root = try Scanner(options: inv.options).scan(Scanner.resolve(dir))
        return Session(browser: Browser(root: root, options: inv.options))
    }

    /// Opens a window for `session` and keeps its controller until the window closes.
    func open(_ session: Session?) {
        let controller = WindowController(session: session, palette: Palette.preset(invocation.options.color))
        controller.onClose = { [weak self] closed in self?.controllers.removeAll { $0 === closed } }
        controllers.append(controller)
        controller.show()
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
    /// A window without a session (tests; nothing is shown).
    func createWindow() -> NSWindow {
        WindowController(session: nil, palette: Palette.preset(invocation.options.color)).window
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
