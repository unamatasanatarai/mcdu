import AppKit

/// One window: owns the Session and the GridView, routes keys, redraws, and carries out effects
/// (SPEC.md §12.2): scans and deletions run on a background thread while a timer redraws the
/// progress every refresh interval.
final class WindowController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    let window: NSWindow
    let grid: GridView
    private(set) var session: Session
    /// Called once the window has closed (the app delegate forgets the controller).
    var onClose: ((WindowController) -> Void)?
    /// Injected in tests, so nothing is deleted, launched or copied for real.
    var deleteFS = DeleteFS.real
    var runCommand: ([String], [String: String]) -> CommandResult = Command.run
    var pasteboard = NSPasteboard.general
    var openURL: (URL) -> Void = { _ = NSWorkspace.shared.open($0) }

    /// The first window remembers its frame under this name; later ones cascade from it.
    static let autosaveName = "mcdu.main"

    /// The running scan, or the running deletion (its cancel flag and current path).
    private var job: ScanProgress?
    private var timer: Timer?
    /// Answers the deletion worker's open error box.
    private var pendingDecision: ((DeleteDecision) -> Void)?

    /// A 100×30-cell window (minimum 60×10). A session that is still scanning starts its scan
    /// here. `autosave` remembers the frame in the user defaults (the app; never in tests).
    init(session: Session, palette: Palette, fontSize: CGFloat = GridView.defaultFontSize, autosave: Bool = false) {
        grid = GridView(frame: .zero)
        grid.palette = palette
        grid.fontSize = fontSize
        window = NSWindow(contentRect: NSRect(origin: .zero, size: grid.size(rows: 30, cols: 100)),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        self.session = session
        self.session.bar = true
        self.session.disk = DiskSpace.of(session.browser.root.name)
        super.init()
        window.title = AppConfig.displayName
        window.isReleasedWhenClosed = false
        window.contentMinSize = grid.size(rows: 10, cols: 60)
        window.contentView = grid
        window.initialFirstResponder = grid
        window.delegate = self
        grid.onResize = { [weak self] _, _ in self?.redraw() }
        grid.onKey = { [weak self] key in self?.key(key) }
        grid.onClick = { [weak self] row, col, double in self?.click(row: row, col: col, double: double) }
        grid.onScroll = { [weak self] lines in self?.scroll(lines: lines) }
        window.center()
        if autosave && !window.setFrameAutosaveName(Self.autosaveName) { cascade() }
        if case .scanning = session.mode, session.scanTarget == nil { startScan(session.browser.root.name) }
        redraw()
    }

    /// Places a further window down and to the right of the frontmost one.
    private func cascade() {
        guard let front = NSApp.windows.first(where: { $0 !== window && $0.isVisible }) else { return }
        let topLeft = NSPoint(x: front.frame.minX, y: front.frame.maxY)
        window.setFrameTopLeftPoint(window.cascadeTopLeft(from: topLeft))
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
    }

    var isBusy: Bool { job != nil }

    func redraw() {
        let (rows, cols) = grid.grid
        grid.screen = session.render(rows: rows, cols: cols, scan: job?.snapshot ?? ScanProgress.Snapshot())
    }

    /// Routes a key to the session and carries out the effect.
    func key(_ key: Key) {
        if let effect = session.handle(key, rows: grid.grid.rows) { perform(effect) }
        redraw()
    }

    /// A click: a link in the help's About tab opens in the browser; anything else goes to the
    /// session (listing rows, button-bar buttons).
    func click(row: Int, col: Int, double: Bool) {
        if let url = aboutLink(row: row, col: col) {
            openURL(url)
        } else if let effect = session.click(row: row, col: col, rows: grid.grid.rows, cols: grid.grid.cols, double: double) {
            perform(effect)
        }
        redraw()
    }

    private func aboutLink(row: Int, col: Int) -> URL? {
        guard case .help(let help) = session.mode, help.tab == .about, grid.screen.lines.indices.contains(row) else { return nil }
        return HelpOverlay.link(in: grid.screen.lines[row], at: col).flatMap { URL(string: $0) }
    }

    func scroll(lines: Int) {
        session.scroll(lines: lines, rows: grid.grid.rows)
        redraw()
    }

    func setFontSize(_ size: CGFloat) {
        grid.fontSize = size
        redraw()
    }

    func perform(_ effect: Effect) {
        switch effect {
        case .close: window.close()
        case .refresh(let dir): startScan(dir.path())
        case .shell(let path): openTerminal(path)
        case .delete(let node, let next): startDelete(node, next: next)
        default: answer(effect)
        }
    }

    /// q in the "Deleting..." box, or a button in the error box.
    private func answer(_ effect: Effect) {
        if effect == .cancelDelete { job?.cancel() }
        guard case .deleteDecision(let decision) = effect else { return }
        pendingDecision?(decision)
        pendingDecision = nil
    }

    // MARK: Jobs

    private func startJob() -> ScanProgress {
        let progress = ScanProgress()
        job = progress
        timer = Timer.scheduledTimer(withTimeInterval: session.browser.options.updateDelay, repeats: true) { [weak self] _ in
            self?.tick()
        }
        return progress
    }

    /// Once per refresh interval while a job runs: advance the progress screen and redraw.
    func tick() {
        session.tick(deleting: job?.snapshot.currentPaths.first ?? nil)
        redraw()
    }

    /// Ends `progress`'s job and applies its result; nothing if the window closed meanwhile.
    private func endJob(_ progress: ScanProgress, _ apply: (inout Session) -> Effect?) {
        guard job === progress else { return }
        timer?.invalidate()
        timer = nil
        job = nil
        let effect = apply(&session)
        session.disk = DiskSpace.of(session.browser.root.name)
        if let effect = effect { perform(effect) }
        redraw()
    }

    /// Scans `path` (the first scan or a refresh) on a background thread.
    func startScan(_ path: String) {
        let options = session.browser.options
        let progress = startJob()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try Scanner(options: options, progress: progress).scan(path) }
            DispatchQueue.main.async {
                self?.endJob(progress) { $0.scanFinished(result, path: path); return nil }
            }
        }
    }

    /// Deletes `node` on a background thread: built in, or with --delete-command.
    func startDelete(_ node: Node, next: Node?) {
        let progress = startJob()
        let command = session.browser.options.deleteCommand
        var deleter = Deleter(fs: deleteFS, ignoreErrors: session.ignoreDeleteErrors)
        deleter.proceed = { n in
            progress.setCurrent(Deleter.shownPath(n))
            return !progress.isCancelled
        }
        deleter.ask = { [weak self] path, code in self?.ask(path, code, progress) ?? .abort }
        let run = runCommand
        let path = node.path()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if command.isEmpty {
                _ = deleter.delete(node, at: path)
                return DispatchQueue.main.async { self?.endJob(progress) { $0.deleteFinished(node, next: next); return nil } }
            }
            let outcome = Command.delete(path, command: command, run: run)
            DispatchQueue.main.async { self?.endJob(progress) { $0.commandFinished(node, next: next, outcome: outcome) } }
        }
    }

    /// Called on the deletion thread: shows the error box and waits for the answer.
    private func ask(_ path: String, _ code: Int32, _ progress: ScanProgress) -> DeleteDecision {
        let answered = DispatchSemaphore(value: 0)
        var decision = DeleteDecision.abort
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.job === progress else {
                answered.signal()
                return
            }
            self.pendingDecision = { d in
                decision = d
                answered.signal()
            }
            self.session.showDeleteError(path: path, code: code)
            self.redraw()
        }
        answered.wait()
        return decision
    }

    /// `b`: open the directory in the terminal app (SPEC.md §12.3).
    func openTerminal(_ path: String) {
        let app = session.browser.options.terminalApp
        let result = runCommand(["/usr/bin/open", "-a", app, path], [:])
        guard let reason = Self.openFailure(result) else { return }
        session.show(message: ["Unable to open \(app): \(reason)"])
    }

    static func openFailure(_ result: CommandResult) -> String? {
        switch result {
        case .exited(let code): return code == 0 ? nil : "open exited with code \(code)"
        case .signaled(let sig): return "open was stopped by signal \(sig)"
        case .failed(let reason): return reason
        }
    }

    // MARK: Menu actions (they reach the window through its delegate)

    @objc func copyPath(_ sender: Any?) {
        guard let path = session.selectedPath else { return }
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
    }

    @objc func showHelp(_ sender: Any?) {
        session.showHelp()
        redraw()
    }

    @objc func exportTree(_ sender: Any?) {
        guard let root = session.exportable else { return }
        let panel = Self.savePanel()
        panel.beginSheetModal(for: window) { [weak self] response in
            self?.save(root, response: response, to: panel.url)
        }
    }

    static func savePanel() -> NSSavePanel {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "mcdu-export.json"
        return panel
    }

    /// The save panel's answer: writes the export, or shows why it couldn't.
    func save(_ root: Node, response: NSApplication.ModalResponse, to url: URL?) {
        guard response == .OK, let url = url else { return }
        do {
            try Self.export(root, to: url.path, extended: session.browser.options.extended)
        } catch {
            AppDelegate.alert("\(error)", in: window)
        }
    }

    /// Writes `root` as ncdu JSON (SPEC.md §8.1) to `path`.
    static func export(_ root: Node, to path: String, extended: Bool) throws {
        let out = try OutputBuffer.open(path)
        try JSONExport.write(root, to: out, extended: extended)
        try out.close()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        Self.isEnabled(item.action, session)
    }

    /// Which window menu items apply now.
    static func isEnabled(_ action: Selector?, _ session: Session) -> Bool {
        switch action {
        case #selector(copyPath(_:)): return session.selectedPath != nil
        case #selector(exportTree(_:)): return session.exportable != nil
        case #selector(showHelp(_:)): return session.isBrowsing
        default: return true
        }
    }

    /// Closing stops a running scan or deletion (deletion after the current item).
    func windowWillClose(_ notification: Notification) {
        job?.cancel()
        job = nil
        timer?.invalidate()
        timer = nil
        pendingDecision?(.abort)
        pendingDecision = nil
        onClose?(self)
    }
}
