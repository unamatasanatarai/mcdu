import AppKit

/// One window: owns the Session and the GridView, routes keys, redraws, and carries out effects
/// (SPEC.md §12.2). Step S8 handles closing; scanning, deleting and Terminal follow in S9/S10.
final class WindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let grid: GridView
    private(set) var session: Session?
    /// Called once the window has closed (the app delegate forgets the controller).
    var onClose: ((WindowController) -> Void)?

    /// A 100×30-cell window (minimum 60×10); without a session it shows the sample screen.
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
        redraw()
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
    }

    func redraw() {
        let (rows, cols) = grid.grid
        guard var s = session else { return grid.screen = Screen.sample(rows: rows, cols: cols) }
        grid.screen = s.render(rows: rows, cols: cols)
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
        if effect == .close { window.close() }
    }

    func windowWillClose(_ notification: Notification) {
        onClose?(self)
    }
}
