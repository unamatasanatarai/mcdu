import AppKit

/// One window: owns the Session and the GridView, routes keys, redraws, and carries out effects
/// (SPEC.md §12.2): scans and deletions run on a background thread while a timer redraws the
/// progress every refresh interval.
final class WindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let grid: GridView
    private(set) var session: Session?
    /// Called once the window has closed (the app delegate forgets the controller).
    var onClose: ((WindowController) -> Void)?
    /// Injected in tests, so nothing is deleted or launched for real.
    var deleteFS = DeleteFS.real
    var runCommand: ([String], [String: String]) -> CommandResult = Command.run

    /// The running scan, or the running deletion (its cancel flag and current path).
    private var job: ScanProgress?
    private var timer: Timer?
    /// Answers the deletion worker's open error box.
    private var pendingDecision: ((DeleteDecision) -> Void)?

    /// A 100×30-cell window (minimum 60×10); without a session it shows the sample screen.
    /// A session that is still scanning starts its scan here.
    init(session: Session?, palette: Palette) {
        grid = GridView(frame: .zero)
        grid.palette = palette
        window = NSWindow(contentRect: NSRect(origin: .zero, size: grid.size(rows: 30, cols: 100)),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        self.session = session
        super.init()
        window.title = AppConfig.displayName
        window.isReleasedWhenClosed = false
        window.contentMinSize = grid.size(rows: 10, cols: 60)
        window.contentView = grid
        window.initialFirstResponder = grid
        window.delegate = self
        grid.onResize = { [weak self] _, _ in self?.redraw() }
        grid.onKey = { [weak self] key in self?.key(key) }
        window.center()
        if let s = session, case .scanning = s.mode { startScan(s.browser.root.name) }
        redraw()
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
    }

    var isBusy: Bool { job != nil }

    func redraw() {
        let (rows, cols) = grid.grid
        guard var s = session else { return grid.screen = Screen.sample(rows: rows, cols: cols) }
        grid.screen = s.render(rows: rows, cols: cols, scan: job?.snapshot ?? ScanProgress.Snapshot())
        session = s
    }

    /// Routes a key to the session and carries out the effect.
    func key(_ key: Key) {
        guard var s = session else { return }
        let effect = s.handle(key, rows: grid.grid.rows)
        session = s
        if let effect = effect { perform(effect) }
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
        timer = Timer.scheduledTimer(withTimeInterval: session?.browser.options.updateDelay ?? 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        return progress
    }

    /// Once per refresh interval while a job runs: advance the progress screen and redraw.
    func tick() {
        session?.tick(deleting: job?.snapshot.currentPaths.first ?? nil)
        redraw()
    }

    /// Ends `progress`'s job and applies its result; nothing if the window closed meanwhile.
    private func endJob(_ progress: ScanProgress, _ apply: (inout Session) -> Effect?) {
        guard job === progress, var s = session else { return }
        timer?.invalidate()
        timer = nil
        job = nil
        let effect = apply(&s)
        session = s
        if let effect = effect { perform(effect) }
        redraw()
    }

    /// Scans `path` (the first scan or a refresh) on a background thread.
    func startScan(_ path: String) {
        guard let options = session?.browser.options else { return }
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
        guard let s = session else { return }
        let progress = startJob()
        let command = s.browser.options.deleteCommand
        var deleter = Deleter(fs: deleteFS, ignoreErrors: s.ignoreDeleteErrors)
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
            self.session?.showDeleteError(path: path, code: code)
            self.redraw()
        }
        answered.wait()
        return decision
    }

    /// `b`: open the directory in the terminal app (SPEC.md §12.3).
    func openTerminal(_ path: String) {
        guard let app = session?.browser.options.terminalApp else { return }
        let result = runCommand(["/usr/bin/open", "-a", app, path], [:])
        guard let reason = Self.openFailure(result) else { return }
        session?.show(message: ["Unable to open \(app): \(reason)"])
    }

    static func openFailure(_ result: CommandResult) -> String? {
        switch result {
        case .exited(let code): return code == 0 ? nil : "open exited with code \(code)"
        case .signaled(let sig): return "open was stopped by signal \(sig)"
        case .failed(let reason): return reason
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
