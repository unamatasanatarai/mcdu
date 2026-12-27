import Darwin
import Foundation

// One window's state machine (SPEC.md §3, §10.6, §11): the browser plus whichever overlay or task
// screen is open. Keys go to the message box first, then the open overlay or task, then the
// browser. Anything that must happen outside (closing the window, scanning, deleting, running a
// command, opening Terminal) comes back as an Effect for the window controller, which runs it and
// reports the result back (scanFinished, deleteFinished, commandFinished).

/// What the window controller must do after a key.
enum Effect: Equatable {
    case close
    /// Scan `node`'s directory (a refresh); the session already shows the progress screen.
    case refresh(Node)
    case shell(String)
    /// Delete `node` (built in, or with --delete-command); the session shows "Deleting...".
    case delete(Node, next: Node?)
    case cancelDelete
    /// The answer to the deletion error box.
    case deleteDecision(DeleteDecision)
}

struct Session {
    enum Mode: Equatable {
        case browser
        case help(HelpOverlay)
        case info(InfoOverlay)
        case quit
        case scanning(ScanScreen)
        case confirmDelete(DeleteConfirm)
        case deleting(String)
        case deleteError(DeleteError)
    }

    var browser: Browser
    private(set) var mode = Mode.browser
    /// An open message box (any key closes it).
    private(set) var message: [String]?
    /// The directory being refreshed; nil during the initial scan.
    private(set) var scanTarget: Node?
    /// "ignore all" was chosen in a deletion error box (ncdu keeps it for the session).
    private(set) var ignoreDeleteErrors = false
    /// The window's button bar and disk line take the last row (SPEC.md §12.7). Off in tests and
    /// screen parity, so the ncdu screen gets every row.
    var bar = false
    /// The volume of the scanned directory, for the disk line.
    var disk: DiskSpace?

    init(browser: Browser) {
        self.browser = browser
    }

    /// A window whose tree is still being scanned: the progress screen over an empty listing.
    static func scanning(_ path: String, options: Options) -> Session {
        var s = Session(browser: Browser(root: Node(name: path, etype: .dir), options: options))
        s.mode = .scanning(ScanScreen())
        return s
    }

    /// Shows a message box (also used by the controller, e.g. when Terminal can't be opened).
    mutating func show(message lines: [String]) { message = lines }

    // MARK: Keys

    /// A key, with `rows` the window's height.
    mutating func handle(_ key: Key, rows: Int) -> Effect? {
        handleKey(key, rows: contentRows(rows))
    }

    /// The rows left for the ncdu screen.
    func contentRows(_ rows: Int) -> Int {
        bar ? max(0, rows - 1) : rows
    }

    private mutating func handleKey(_ key: Key, rows: Int) -> Effect? {
        if message != nil {
            message = nil
            return nil
        }
        switch mode {
        case .scanning(var screen): return scanKey(key, &screen)
        case .confirmDelete(var confirm): return confirmKey(key, &confirm)
        case .deleting: return Self.deletingKey(key)
        case .deleteError(var error): return deleteErrorKey(key, &error)
        default: return overlayKey(key, rows: rows)
        }
    }

    /// Keys of the browser and its overlays; ncdu saves the view after each of them.
    private mutating func overlayKey(_ key: Key, rows: Int) -> Effect? {
        defer { browser.saveView() }
        switch mode {
        case .help(var help): return helpKey(key, &help)
        case .info(var info): return infoKey(key, &info, rows: rows)
        case .quit: return quitKey(key)
        default: return browserKey(key, rows: rows)
        }
    }

    private mutating func helpKey(_ key: Key, _ help: inout HelpOverlay) -> Effect? {
        mode = help.handle(key) ? .help(help) : .browser
        return nil
    }

    private static let yes: Set<Key> = [.char("y"), .char("Y")]

    private mutating func quitKey(_ key: Key) -> Effect? {
        mode = .browser
        return Self.yes.contains(key) ? .close : nil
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

    private static let infoCloseKeys: Set<Key> = [.char("i"), .char("q"), .escape]
    /// `q`, and `Esc` (an mcdu addition), cancel the delete confirm and error boxes.
    private static let cancelKeys: Set<Key> = [.char("q"), .escape]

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
        case .refresh: return startRefresh(browser.dir)
        case .shell: return .shell(browser.path)
        case .delete(let node, let next): return deleteCommand(node, next)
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

    /// `q` in the "Deleting..." box stops after the current item.
    private static func deletingKey(_ key: Key) -> Effect? {
        key == .char("q") ? .cancelDelete : nil
    }

    // MARK: Scanning (initial scan and refresh)

    private mutating func startRefresh(_ dir: Node) -> Effect? {
        scanTarget = dir
        mode = .scanning(ScanScreen())
        return .refresh(dir)
    }

    /// ncdu sink.keyInput: `q` quits (asks first with --confirm-quit), `y` confirms, other keys
    /// clear the prompt. After a scan error any key goes back (or closes after a failed first scan).
    private mutating func scanKey(_ key: Key, _ screen: inout ScanScreen) -> Effect? {
        if screen.error != nil { return leaveScanError() }
        if key == .char("q") { return quitDuringScan(&screen) }
        if Self.yes.contains(key) && screen.confirmQuit { return .close }
        screen.confirmQuit = false
        mode = .scanning(screen)
        return nil
    }

    /// `q` quits at once, or with --confirm-quit shows (or withdraws) "Press y to confirm".
    private mutating func quitDuringScan(_ screen: inout ScanScreen) -> Effect? {
        guard browser.options.confirmQuit else { return .close }
        screen.confirmQuit.toggle()
        mode = .scanning(screen)
        return nil
    }

    private mutating func leaveScanError() -> Effect? {
        guard scanTarget != nil else { return .close }
        mode = .browser
        scanTarget = nil
        return nil
    }

    /// Once per refresh interval: the deletion's current path, or the next animation frame.
    mutating func tick(deleting path: String?) {
        if let path = path { showDeleting(path) }
        tick()
    }

    /// Advances the progress animation.
    mutating func tick() {
        guard case .scanning(var screen) = mode else { return }
        screen.tick()
        mode = .scanning(screen)
    }

    /// The scan the controller ran has ended. A refresh replaces the old directory's contents;
    /// a failure shows the "Scan error" box and keeps the old tree.
    mutating func scanFinished(_ result: Result<Node, Error>, path: String) {
        guard case .scanning = mode else { return }
        guard case .success(let tree) = result else { return mode = .scanning(ScanScreen(error: path)) }
        if let target = scanTarget {
            Self.graft(tree, into: target)
            Totals.recompute(browser.root)
            browser.loadDir()
        } else {
            browser = Browser(root: tree, options: browser.options)
        }
        scanTarget = nil
        mode = .browser
    }

    /// Moves a fresh scan's contents into the directory node that was refreshed.
    static func graft(_ tree: Node, into target: Node) {
        target.children.forEach { $0.parent = nil }
        target.children = []
        tree.children.forEach(target.add)
        tree.children = []
        target.ownBlocks = tree.ownBlocks
        target.ownSize = tree.ownSize
        target.err = tree.err
        target.ext = tree.ext
        target.dev = tree.dev
        target.ino = tree.ino
    }

    // MARK: Deleting

    private mutating func deleteCommand(_ node: Node, _ next: Node?) -> Effect? {
        guard browser.options.confirmDelete else { return startDelete(node, next) }
        mode = .confirmDelete(DeleteConfirm(node: node, next: next))
        return nil
    }

    private mutating func startDelete(_ node: Node, _ next: Node?) -> Effect? {
        mode = .deleting(Deleter.shownPath(node))
        return .delete(node, next: next)
    }

    /// The confirm box: yes deletes, no or `q` cancels, "don't ask me again" turns confirmation
    /// off for this window and deletes.
    private mutating func confirmKey(_ key: Key, _ confirm: inout DeleteConfirm) -> Effect? {
        if confirm.buttons.move(key) {
            mode = .confirmDelete(confirm)
            return nil
        }
        if Self.cancelKeys.contains(key) {
            mode = .browser
            return nil
        }
        return key == .enter ? choose(confirm) : nil
    }

    /// Enter in the confirm box: yes, no, or don't ask me again.
    private mutating func choose(_ confirm: DeleteConfirm) -> Effect? {
        switch confirm.buttons.selected {
        case 0: return startDelete(confirm.node, confirm.next)
        case 2:
            browser.options.confirmDelete = false
            return startDelete(confirm.node, confirm.next)
        default:
            mode = .browser
            return nil
        }
    }

    /// The deletion worker hit an error: ask what to do.
    mutating func showDeleteError(path: String, code: Int32) {
        mode = .deleteError(DeleteError(path: path, code: code))
    }

    /// The deletion worker moved on to another item.
    mutating func showDeleting(_ path: String) {
        guard case .deleting = mode else { return }
        mode = .deleting(path)
    }

    private static let decisions: [DeleteDecision] = [.abort, .ignore, .ignoreAll]

    private mutating func deleteErrorKey(_ key: Key, _ error: inout DeleteError) -> Effect? {
        if error.buttons.move(key) {
            mode = .deleteError(error)
            return nil
        }
        guard Self.cancelKeys.contains(key) || key == .enter else { return nil }
        let decision = key == .enter ? Self.decisions[error.buttons.selected] : .abort
        if decision == .ignoreAll { ignoreDeleteErrors = true }
        mode = .deleting(error.path)
        return .deleteDecision(decision)
    }

    /// Built-in deletion has ended: totals are recomputed and the cursor goes to the next item,
    /// or stays on the item if it's still there.
    mutating func deleteFinished(_ node: Node, next: Node?) {
        Totals.recompute(browser.root)
        let gone = node.parent == nil
        browser.loadDir(select: (gone ? next : node)?.name)
        mode = .browser
    }

    /// --delete-command has run. A path that's gone removes the node; otherwise the node gets the
    /// fresh stat, and a directory is refreshed (returned as an Effect).
    mutating func commandFinished(_ node: Node, next: Node?, outcome: CommandOutcome) -> Effect? {
        message = outcome.result.failureMessage.map { [$0] }
        guard let parent = node.parent, let st = outcome.stat else {
            node.detach()
            deleteFinished(node, next: next)
            return nil
        }
        let current = Self.replace(node, in: parent, with: st, extended: browser.options.extended)
        deleteFinished(current, next: next)
        return current.etype == .dir ? startRefresh(current) : nil
    }

    /// ncdu deleteCmd: a node that is (or became) a non-directory is replaced by a fresh one.
    static func replace(_ node: Node, in parent: Node, with st: EntryStat, extended: Bool) -> Node {
        guard node.etype != .dir || st.etype != .dir else { return node }
        let fresh = st.node(named: node.name, extended: extended)
        fresh.parent = parent
        parent.children[parent.children.firstIndex { $0 === node } ?? 0] = fresh
        node.parent = nil
        return fresh
    }

    // MARK: Menus and mouse (SPEC.md §12.5, §12.6; mcdu additions)

    /// The browser is showing with nothing on top: the only time mouse input and the
    /// menu actions that act on the listing apply.
    var isBrowsing: Bool { mode == .browser && message == nil }

    /// Copy Path: the selected item's absolute path (nil on the parent row or while busy).
    var selectedPath: String? {
        guard isBrowsing else { return nil }
        return browser.selected.map { $0.path() }
    }

    /// Export…: the tree, once the scan has finished and nothing is changing it.
    var exportable: Node? {
        guard isBrowsing || isOverlay else { return nil }
        return browser.root
    }

    private var isOverlay: Bool {
        switch mode {
        case .help, .info, .quit: return true
        default: return false
        }
    }

    /// Help › mcdu Help: the `?` overlay.
    mutating func showHelp() {
        guard isBrowsing else { return }
        mode = .help(HelpOverlay())
    }

    /// A click at screen row `row`, column `col` (window coordinates): a button-bar button acts
    /// like its key; a listing row is selected, and a double click acts like Enter.
    mutating func click(row: Int, col: Int, rows: Int, cols: Int, double: Bool) -> Effect? {
        guard isBrowsing else { return boxClick(row: row, col: col, rows: contentRows(rows), cols: cols) }
        if bar && row == rows - 1 { return ButtonBar.key(atColumn: col).flatMap { handleKey($0, rows: rows - 1) } }
        select(row: row, rows: contentRows(rows), double: double)
        return nil
    }

    /// A click with a box open acts like the key it stands for (§12.5).
    private mutating func boxClick(row: Int, col: Int, rows: Int, cols: Int) -> Effect? {
        if message != nil { return handleKey(.escape, rows: rows) }
        let at = { (h: Int, w: Int) in Box.centred(h, w, rows: rows, cols: cols).cell(row, col, height: h, width: w) }
        return boxKey(at).flatMap { handleKey($0, rows: rows) }
    }

    typealias BoxCell = (Int, Int) -> (r: Int, c: Int)?

    /// The key for a click; `at` gives the box cell clicked for a box size, nil outside it.
    private mutating func boxKey(_ at: BoxCell) -> Key? {
        switch mode {
        case .help: return Self.inside(at(HelpOverlay.height, HelpOverlay.width)) { Box.tabKey(HelpOverlay.tabs, $0, $1) }
        case .info(let info): return Self.inside(at(info.height, InfoOverlay.width), info.tabKey)
        case .quit: return Self.inside(at(QuitOverlay.height, QuitOverlay.width), QuitOverlay.key)
        default: return deleteBoxKey(at)
        }
    }

    /// Inside a box, the key of what was clicked (if anything); outside it, Esc.
    private static func inside(_ cell: (r: Int, c: Int)?, _ key: (Int, Int) -> Key?) -> Key? {
        guard let cell = cell else { return .escape }
        return key(cell.r, cell.c)
    }

    private mutating func deleteBoxKey(_ at: BoxCell) -> Key? {
        switch mode {
        case .confirmDelete(var confirm):
            return buttonKey(at(6, 60), DeleteConfirm.labels, outside: .escape) {
                confirm.buttons.selected = $0
                return .confirmDelete(confirm)
            }
        case .deleteError(var error):
            return buttonKey(at(6, 60), DeleteError.labels, outside: nil) {
                error.buttons.selected = $0
                return .deleteError(error)
            }
        default: return nil
        }
    }

    /// A click on a button selects it (the mode `selecting` returns) and stands for Enter.
    private mutating func buttonKey(_ cell: (r: Int, c: Int)?, _ labels: [(Int, String)], outside: Key?,
                                    _ selecting: (Int) -> Mode) -> Key? {
        guard let cell = cell else { return outside }
        guard let index = Buttons.index(labels, cell.r, cell.c) else { return nil }
        mode = selecting(index)
        return .enter
    }

    private mutating func select(row: Int, rows: Int, double: Bool) {
        guard let index = Self.listingIndex(row: row, rows: rows, top: browser.top),
              index < browser.items.count else { return }
        _ = browser.select(browser.items[index])
        browser.saveView()                                      // as after a key, before Enter leaves
        if double { _ = handleKey(.enter, rows: rows) }
    }

    /// The listing index shown on screen row `row`, or nil for the header, path and footer rows.
    static func listingIndex(row: Int, rows: Int, top: Int) -> Int? {
        guard row >= 2 && row < rows - 1 else { return nil }
        return top + row - 2
    }

    /// The scroll wheel: one row per line, up for positive `lines`.
    mutating func scroll(lines: Int, rows: Int) {
        guard isBrowsing else { return }
        for _ in 0..<abs(lines) { _ = handleKey(lines > 0 ? .up : .down, rows: contentRows(rows)) }
    }

    // MARK: Rendering

    /// The current screen: the browser with its overlay, or a task screen on an empty background
    /// (ncdu erases the screen while scanning and deleting). `scan` is the running scan's progress.
    mutating func render(rows: Int, cols: Int, separator: String = Format.groupingSeparator,
                         scan: ScanProgress.Snapshot = ScanProgress.Snapshot()) -> Screen {
        guard bar else { return renderContent(rows: rows, cols: cols, separator: separator, scan: scan) }
        var s = Screen(rows: rows, cols: cols)
        s.paste(renderContent(rows: contentRows(rows), cols: cols, separator: separator, scan: scan))
        ButtonBar.render(&s, disk: disk, si: browser.options.si)
        return s
    }

    private mutating func renderContent(rows: Int, cols: Int, separator: String, scan: ScanProgress.Snapshot) -> Screen {
        var s = Screen(rows: rows, cols: cols)
        let o = browser.options
        switch mode {
        case .scanning(let screen):
            screen.render(&s, scan, threads: o.threads, animate: o.updateDelay < 1, si: o.si, separator: separator)
        case .deleting(let path): DeletingOverlay.render(&s, path)
        case .deleteError(let error): error.render(&s)
        default: s = renderBrowser(rows: rows, cols: cols, separator: separator)
        }
        if let lines = message { MessageOverlay.render(&s, lines) }
        return s
    }

    private mutating func renderBrowser(rows: Int, cols: Int, separator: String) -> Screen {
        browser.scroll(rows: rows)
        var s = browser.render(rows: rows, cols: cols, separator: separator)
        switch mode {
        case .help(let help): help.render(&s)
        case .info(let info): info.render(&s, si: browser.options.si, separator: separator)
        case .quit: QuitOverlay.render(&s)
        case .confirmDelete(let confirm): confirm.render(&s, command: browser.options.deleteCommand)
        default: break
        }
        return s
    }
}

// MARK: Deletion engine

/// The filesystem calls deletion uses; each returns 0 or an errno. Tests inject failures.
struct DeleteFS {
    var openDir: (String) -> Int32
    var unlink: (String) -> Int32
    var rmdir: (String) -> Int32

    static let real = DeleteFS(
        openDir: { path in
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return errno }
            close(fd)
            return 0
        },
        unlink: { Darwin.unlink($0) == 0 ? 0 : errno },
        rmdir: { Darwin.rmdir($0) == 0 ? 0 : errno }
    )
}

enum DeleteDecision: Equatable { case abort, ignore, ignoreAll }

/// ncdu's deleteItem: depth first, removing each deleted node from the tree. Runs on a
/// background thread; `proceed` and `ask` are how it reports progress and errors.
struct Deleter {
    var fs = DeleteFS.real
    var ignoreErrors = false
    /// Called before each item; false stops the deletion (q was pressed).
    var proceed: (Node) -> Bool = { _ in true }
    /// Called on an error with the path as shown and the errno; blocks until the user decides.
    var ask: (String, Int32) -> DeleteDecision = { _, _ in .abort }

    /// The path as ncdu's progress and error boxes show it: the parent without the root, "/",
    /// then the name ("/big" for a child of the root, "big/x.bin" one level down).
    static func shownPath(_ node: Node) -> String {
        (node.parent?.path(withRoot: false) ?? "") + "/" + node.name
    }

    /// Deletes `node` at absolute `path`; true means stop (aborted).
    mutating func delete(_ node: Node, at path: String) -> Bool {
        guard proceed(node) else { return true }
        guard node.etype == .dir else { return finish(node, fs.unlink(path)) }
        return deleteDirectory(node, at: path)
    }

    /// Opens the directory, deletes its children, then removes it.
    private mutating func deleteDirectory(_ node: Node, at path: String) -> Bool {
        let code = fs.openDir(path)
        if code != 0 { return failed(node, code) }
        for child in node.children where delete(child, at: Self.join(path, child.name)) { return true }
        let removed = fs.rmdir(path)
        // Children that couldn't be deleted make rmdir fail with ENOTEMPTY; that's expected.
        if removed == ENOTEMPTY && !node.children.isEmpty { return false }
        return finish(node, removed)
    }

    private mutating func finish(_ node: Node, _ code: Int32) -> Bool {
        guard code == 0 else { return failed(node, code) }
        node.detach()
        return false
    }

    private mutating func failed(_ node: Node, _ code: Int32) -> Bool {
        guard !ignoreErrors else { return false }
        let decision = ask(Self.shownPath(node), code)
        if decision == .ignoreAll { ignoreErrors = true }
        return decision == .abort
    }

    static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }
}

// MARK: Commands (--delete-command)

/// How a child process ended.
enum CommandResult: Equatable {
    case exited(Int32)
    case signaled(Int32)
    case failed(String)

    /// ncdu's runCmd report, shown in a message box (nil for a clean exit).
    var failureMessage: String? {
        switch self {
        case .exited(let code): return code == 0 ? nil : "Command returned with error code \(code)."
        case .signaled(let sig): return "Command returned with signal code \(sig)."
        case .failed(let reason): return "Error running command: \(reason)"
        }
    }
}

struct CommandOutcome: Equatable {
    var result: CommandResult
    /// lstat of the path afterwards; nil when it's gone.
    var stat: EntryStat?
}

enum Command {
    /// Runs `argv` with extra environment variables and waits; no window, output discarded.
    static func run(_ argv: [String], env: [String: String] = [:]) -> CommandResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .failed(error.localizedDescription) }
        p.waitUntilExit()
        return p.terminationReason == .uncaughtSignal ? .signaled(p.terminationStatus) : .exited(p.terminationStatus)
    }

    /// ncdu deleteCmd: `/bin/sh -c 'CMD "$NCDU_DELETE_PATH"'`, then lstat the path.
    static func delete(_ path: String, command: String,
                       run: ([String], [String: String]) -> CommandResult = Command.run) -> CommandOutcome {
        let result = run(["/bin/sh", "-c", command + " \"$NCDU_DELETE_PATH\""], ["NCDU_DELETE_PATH": path])
        var st = stat()
        return CommandOutcome(result: result, stat: lstat(path, &st) == 0 ? EntryStat(st) : nil)
    }
}
