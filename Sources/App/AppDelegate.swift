import Cocoa
import os

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: AppConfig.bundleIdentifier, category: "Application")

    /// The parsed command line (SPEC.md §12.1).
    let invocation: Invocation
    private(set) var controllers: [WindowController] = []
    /// False in tests: windows are created but never shown, and no frame is saved.
    var interactive = true

    init(invocation: Invocation = Invocation()) {
        self.invocation = invocation
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = Self.makeMainMenu(target: self)
        start(fromFinder: Self.launchedFromFinder)
        NSApp.activate(ignoringOtherApps: true)
        Self.logger.info("\(AppConfig.appName, privacy: .public) started.")
    }

    /// Opens the first window, or asks for a folder; a load error stops mcdu.
    func start(fromFinder: Bool) {
        do {
            guard let session = try Self.launchSession(invocation, fromFinder: fromFinder) else { return askForFolder() }
            open(session)
        } catch {
            Self.fatal("\(error)")
        }
    }

    /// Started from Finder or the Dock without a folder: the open panel, unless a Dock drop has
    /// already opened a window (that happens before launching finishes).
    private func askForFolder() {
        if controllers.isEmpty { DispatchQueue.main.async { self.runLaunchPanel() } }
    }

    /// Started by launchd, i.e. from Finder, the Dock or `open`, rather than from a shell.
    static var launchedFromFinder: Bool { getppid() == 1 }

    /// The first window's session (SPEC.md §12.1): the export given with -f (read before the
    /// window opens), else a scan of the given directory, else, started from a shell, a scan of
    /// the current directory like ncdu. Nil means show the open panel.
    static func launchSession(_ inv: Invocation, fromFinder: Bool) throws -> Session? {
        if let file = inv.importFile { return try importSession(file, options: inv.options) }
        if let dir = inv.scanDir ?? (fromFinder ? nil : ".") {
            return Session.scanning(Scanner.resolve(dir), options: inv.options)
        }
        return nil
    }

    static func importSession(_ file: String, options: Options) throws -> Session {
        let root = try JSONImport.load(file, extended: options.extended)
        return Session(browser: Browser(root: root, options: options, imported: true))
    }

    /// Opens a window for `session` and keeps its controller until the window closes.
    func open(_ session: Session) {
        let controller = WindowController(session: session, palette: Palette.preset(invocation.options.color),
                                          fontSize: fontSize, autosave: interactive)
        controller.onClose = { [weak self] closed in self?.controllers.removeAll { $0 === closed } }
        controllers.append(controller)
        if interactive { controller.show() }
    }

    func openScan(_ path: String) {
        open(Session.scanning(Scanner.resolve(path), options: invocation.options))
    }

    func openImport(_ path: String) {
        do {
            open(try Self.importSession(path, options: invocation.options))
        } catch {
            Self.alert("\(error)")
        }
    }

    /// A folder dropped on the Dock icon (or Open With) scans it; any other file is imported.
    public func application(_ sender: NSApplication, open urls: [URL]) {
        for url in urls {
            url.hasDirectoryPath || Self.isDirectory(url.path) ? openScan(url.path) : openImport(url.path)
        }
    }

    static func isDirectory(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    // MARK: Panels and alerts

    private func runLaunchPanel() {
        guard let path = Self.choose(directories: true, prompt: "Scan") else { return NSApp.terminate(nil) }
        openScan(path)
    }

    /// File › Open…: a folder to scan in a new window.
    @objc func openDocument(_ sender: Any?) {
        Self.choose(directories: true, prompt: "Scan").map(openScan)
    }

    /// File › Open Export…: an ncdu JSON export to browse (like -f).
    @objc func openExport(_ sender: Any?) {
        Self.choose(directories: false, prompt: "Open").map(openImport)
    }

    static func choose(directories: Bool, prompt: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directories
        panel.canChooseFiles = !directories
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return nil }
        return panel.url?.path
    }

    /// An error as an app-modal alert.
    static func alert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    /// An error as a sheet on `window`.
    static func alert(_ message: String, in window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: window)
    }

    /// An error that stops mcdu before any window: stderr from a shell (like ncdu), an alert when
    /// started from Finder, where nobody would see stderr.
    static func fatal(_ message: String) -> Never {
        if !launchedFromFinder {
            Headless.writeAll(message + "\n", to: STDERR_FILENO)
        } else {
            _ = NSApplication.shared
            alert(message)
        }
        exit(1)
    }

    // MARK: Font size (View menu, SPEC.md §12.2)

    static let fontSizeKey = "fontSize"
    /// Injected in tests.
    var defaults = UserDefaults.standard

    var fontSize: CGFloat {
        let stored = CGFloat(defaults.double(forKey: Self.fontSizeKey))
        return stored > 0 ? Self.clampFont(stored) : GridView.defaultFontSize
    }

    static func clampFont(_ size: CGFloat) -> CGFloat {
        min(max(size, GridView.fontSizeRange.lowerBound), GridView.fontSizeRange.upperBound)
    }

    func setFontSize(_ size: CGFloat) {
        let clamped = Self.clampFont(size)
        defaults.set(Double(clamped), forKey: Self.fontSizeKey)
        controllers.forEach { $0.setFontSize(clamped) }
    }

    @objc func biggerFont(_ sender: Any?) { setFontSize(fontSize + 1) }
    @objc func smallerFont(_ sender: Any?) { setFontSize(fontSize - 1) }
    @objc func actualSize(_ sender: Any?) { setFontSize(GridView.defaultFontSize) }

    // MARK: Menus (SPEC.md §12.6)

    static func makeMainMenu(target: AnyObject) -> NSMenu {
        let mainMenu = NSMenu()
        let windowMenu = makeWindowMenu()
        let helpMenu = makeHelpMenu()
        for menu in [makeAppMenu(target: target), makeFileMenu(target: target), makeEditMenu(),
                     makeViewMenu(target: target), windowMenu, helpMenu] {
            mainMenu.addItem(submenuItem(menu))
        }
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
        return mainMenu
    }

    /// A menu item; `target` nil sends the action to the key window's controller.
    static func item(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
                     target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = target
        return item
    }

    static func makeFileMenu(target: AnyObject) -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(item("Open…", #selector(openDocument(_:)), "o", target: target))
        menu.addItem(item("Open Export…", #selector(openExport(_:)), "o", [.command, .shift], target: target))
        menu.addItem(item("Export…", #selector(WindowController.exportTree(_:)), "e", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w"))
        return menu
    }

    static func makeEditMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Copy Path", #selector(WindowController.copyPath(_:)), "c"))
        return menu
    }

    static func makeViewMenu(target: AnyObject) -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item("Bigger", #selector(biggerFont(_:)), "+", target: target))
        menu.addItem(item("Smaller", #selector(smallerFont(_:)), "-", target: target))
        menu.addItem(item("Actual Size", #selector(actualSize(_:)), "0", target: target))
        return menu
    }

    static func makeHelpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        menu.addItem(item("\(AppConfig.appName) Help", #selector(WindowController.showHelp(_:)), "?"))
        return menu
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

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
