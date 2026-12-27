import Foundation

// One window's state machine (SPEC.md §3, §10.6, §11): the browser plus whichever overlay is
// open. Keys go to the message box first, then the open overlay, then the browser; anything that
// must happen outside (closing the window, scanning, deleting, opening Terminal) comes back as an
// Effect for the window controller.

/// What the window controller must do after a key.
enum Effect: Equatable {
    case close
    case refresh(Node)
    case shell(String)
    case delete(Node, next: Node?)
}

struct Session {
    enum Mode: Equatable {
        case browser
        case help(HelpOverlay)
        case info(InfoOverlay)
        case quit
    }

    var browser: Browser
    private(set) var mode = Mode.browser
    /// An open message box (any key closes it).
    private(set) var message: [String]?

    init(browser: Browser) {
        self.browser = browser
    }

    /// Shows a message box (also used by the controller, e.g. when Terminal can't be opened).
    mutating func show(message lines: [String]) { message = lines }

    // MARK: Keys

    mutating func handle(_ key: Key, rows: Int) -> Effect? {
        defer { browser.saveView() }
        if message != nil {
            message = nil
            return nil
        }
        switch mode {
        case .browser: return browserKey(key, rows: rows)
        case .help(var help): return helpKey(key, &help)
        case .info(var info): return infoKey(key, &info, rows: rows)
        case .quit: return quitKey(key)
        }
    }

    private mutating func helpKey(_ key: Key, _ help: inout HelpOverlay) -> Effect? {
        mode = help.handle(key) ? .help(help) : .browser
        return nil
    }

    private mutating func quitKey(_ key: Key) -> Effect? {
        mode = .browser
        return key == .char("y") || key == .char("Y") ? .close : nil
    }

    private static let infoTabKeys: [Key: InfoOverlay.Tab] = [
        .char("1"): .info, .char("h"): .info, .left: .info, .char("2"): .links, .char("l"): .links, .right: .links,
    ]

    /// ncdu's info.keyInput: tabs (links only), the links list, browser cursor keys, i/q; any
    /// other key falls through to the browser.
    private mutating func infoKey(_ key: Key, _ info: inout InfoOverlay, rows: Int) -> Effect? {
        if switchTab(key, info) { return nil }
        if info.tab == .links && linksKey(key, &info) { return nil }
        if browser.moveCursor(key, page: max(0, rows - 3)) { return followCursor() }
        if Self.infoCloseKeys.contains(key) {
            mode = .browser
            return nil
        }
        return passToBrowser(key, rows: rows)
    }

    private static let infoCloseKeys: Set<Key> = [.char("i"), .char("q")]

    /// The Info/Links tab keys, which only link entries have.
    private mutating func switchTab(_ key: Key, _ info: InfoOverlay) -> Bool {
        guard info.entry.etype == .link, let tab = Self.infoTabKeys[key] else { return false }
        mode = .info(InfoOverlay(entry: info.entry, tab: tab, root: browser.root))
        return true
    }

    /// Moves the links selection, or with Enter shows the selected link in its directory.
    private mutating func linksKey(_ key: Key, _ info: inout InfoOverlay) -> Bool {
        if info.moveLink(key) {
            mode = .info(info)
            return true
        }
        guard key == .enter, let link = info.selectedLink else { return false }
        browser.reveal(link)
        mode = .browser
        return true
    }

    /// The info box follows the browser cursor and closes on the parent row.
    private mutating func followCursor() -> Effect? {
        mode = browser.selected.map { .info(InfoOverlay(entry: $0, root: browser.root)) } ?? .browser
        return nil
    }

    /// A key the info box doesn't use: the browser handles it; changing directory or the hidden
    /// filter closes the box, as in ncdu.
    private mutating func passToBrowser(_ key: Key, rows: Int) -> Effect? {
        let dir = browser.dir
        let effect = browserKey(key, rows: rows)
        if browser.dir !== dir || key == .char("e") { mode = .browser }
        if case .info = mode, browser.selected == nil { mode = .browser }
        return effect
    }

    private mutating func browserKey(_ key: Key, rows: Int) -> Effect? {
        guard let command = browser.handle(key, rows: rows) else { return nil }
        return apply(command)
    }

    private mutating func apply(_ command: BrowserCommand) -> Effect? {
        switch command {
        case .quit: return quitCommand()
        case .refresh: return .refresh(browser.dir)
        case .shell: return .shell(browser.path)
        case .delete(let node, let next): return .delete(node, next: next)
        default: open(command)
        }
        return nil
    }

    /// Opens the overlay or message box a command asks for.
    private mutating func open(_ command: BrowserCommand) {
        switch command {
        case .help: mode = .help(HelpOverlay())
        case .info(let node): mode = .info(InfoOverlay(entry: node, root: browser.root))
        case .message(let lines): message = lines
        default: break
        }
    }

    private mutating func quitCommand() -> Effect? {
        guard browser.options.confirmQuit else { return .close }
        mode = .quit
        return nil
    }

    // MARK: Rendering

    /// The browser with the open overlay and message box on top.
    mutating func render(rows: Int, cols: Int, separator: String = Format.groupingSeparator) -> Screen {
        browser.scroll(rows: rows)
        var s = browser.render(rows: rows, cols: cols, separator: separator)
        switch mode {
        case .browser: break
        case .help(let help): help.render(&s)
        case .info(let info): info.render(&s, si: browser.options.si, separator: separator)
        case .quit: QuitOverlay.render(&s)
        }
        if let lines = message { MessageOverlay.render(&s, lines) }
        return s
    }
}
