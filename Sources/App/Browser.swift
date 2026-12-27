import Foundation

// The directory browser (SPEC.md §10): listing, sorting, cursor and views, browser keys, and
// rendering. A port of ncdu 2.9.2's browser.zig; overlays and side effects belong to Session.

/// What a browser key asks the session to do.
enum BrowserCommand: Equatable {
    case quit
    case help
    case info(Node)
    case refresh
    case shell
    /// Delete `item`; `next` is where the cursor goes afterwards.
    case delete(Node, next: Node?)
    case message([String])
}

/// A directory's remembered scroll position and selected name (nil = the parent row or nothing).
struct BrowserView: Equatable {
    var top = 0
    var selected: String?
}

struct Browser {
    var options: Options
    let imported: Bool
    /// The root and every directory entered below it; the last one is shown.
    private(set) var stack: [Node]
    /// The listing; nil is the `/..` parent row.
    private(set) var items: [Node?] = []
    private(set) var cursor = 0
    private(set) var top = 0
    private(set) var maxBlocks: UInt64 = 1
    private(set) var maxSize: UInt64 = 1
    private(set) var hasShared = false
    private(set) var views: [String: BrowserView] = [:]

    init(root: Node, options: Options, imported: Bool = false) {
        self.options = options
        self.imported = imported
        stack = [root]
        loadDir()
    }

    var root: Node { stack[0] }
    var dir: Node { stack[stack.count - 1] }
    var path: String { dir.path() }
    var selected: Node? { items.isEmpty ? nil : items[cursor] }

    var canDelete: Bool { options.canDelete ?? !imported }
    var canShell: Bool { options.canShell ?? !imported }
    var canRefresh: Bool { options.canRefresh ?? !imported }

    // MARK: Listing (ncdu loadDir / sortDir / View)

    /// Hidden when hidden files are off: excluded entries, dotfiles and `~` backups.
    static func isShown(_ n: Node, showHidden: Bool) -> Bool {
        if showHidden { return true }
        if n.etype == .pattern || n.etype == .otherfs || n.etype == .kernfs { return false }
        return !n.name.hasPrefix(".") && !n.name.hasSuffix("~")
    }

    /// Rebuilds the listing of the current directory, then sorts it.
    mutating func loadDir(select: String? = nil) {
        items = stack.count > 1 ? [nil] : []
        maxBlocks = 1
        maxSize = 1
        hasShared = false
        for child in dir.children { consider(child) }
        sortDir(select: select)
    }

    private mutating func consider(_ child: Node) {
        maxBlocks = max(maxBlocks, child.blocks)
        maxSize = max(maxSize, child.size)
        guard Self.isShown(child, showHidden: options.showHidden) else { return }
        items.append(child)
        if child.etype == .dir && (child.sharedBlocks > 0 || child.sharedSize > 0) { hasShared = true }
    }

    /// Sorts everything but the parent row (stable, like ncdu) and restores the view.
    mutating func sortDir(select: String? = nil) {
        let start = items.first == .some(nil) ? 1 : 0
        let o = options
        let sorted = items[start...].compactMap { $0 }.enumerated().sorted { x, y in
            Self.less(x.element, y.element, o) || (!Self.less(y.element, x.element, o) && x.offset < y.offset)
        }
        items = Array(items[..<start]) + sorted.map { $0.element }
        loadView(select: select)
    }

    /// The saved view of this directory; the cursor goes to `select`, else the saved name, else 0.
    private mutating func loadView(select: String?) {
        let view = views[path] ?? BrowserView()
        top = view.top
        let wanted = select ?? view.selected
        cursor = items.firstIndex { $0?.name == wanted } ?? 0
    }

    /// Remembers this directory's view (ncdu saves it after every key press).
    mutating func saveView() {
        views[path] = BrowserView(top: top, selected: selected?.name)
    }

    // MARK: Sorting (ncdu sortLt)

    /// nil when equal, else whether `a` goes first in `order`.
    static func intLess(_ a: UInt64, _ b: UInt64, _ order: SortOrder) -> Bool? {
        a == b ? nil : (order == .asc ? a < b : a > b)
    }

    static func less(_ a: Node, _ b: Node, _ o: Options) -> Bool {
        if o.sortDirsFirst && a.etype.isDirectory != b.etype.isDirectory { return a.etype.isDirectory }
        if let r = columnLess(a, b, o) { return r }
        return nameLess(a.name, b.name, o)
    }

    /// The numeric keys each column compares, in order (name: none, mtime: see mtimeLess).
    private static let sortKeys: [SortCol: [(Node) -> UInt64]] = [
        .blocks: [{ $0.blocks }, { $0.size }],
        .size: [{ $0.size }, { $0.blocks }],
        .items: [itemCount, { $0.blocks }, { $0.size }],
    ]

    private static func columnLess(_ a: Node, _ b: Node, _ o: Options) -> Bool? {
        if o.sortCol == .mtime { return mtimeLess(a, b, o.sortOrder) }
        for key in sortKeys[o.sortCol] ?? [] {
            if let r = intLess(key(a), key(b), o.sortOrder) { return r }
        }
        return nil
    }

    static func itemCount(_ n: Node) -> UInt64 { n.etype == .dir ? n.items : 0 }

    /// Entries with extended data come first; then by (subtree-latest) mtime.
    private static func mtimeLess(_ a: Node, _ b: Node, _ order: SortOrder) -> Bool? {
        if a.ext == nil || b.ext == nil { return a.ext != nil }
        return intLess(a.latestMtime ?? 0, b.latestMtime ?? 0, order)
    }

    private static func nameLess(_ a: String, _ b: String, _ o: Options) -> Bool {
        let (x, y) = o.sortOrder == .asc ? (a, b) : (b, a)
        if o.sortNatural { return NaturalOrder.compare(x, y) == .orderedAscending }
        return x.utf8.lexicographicallyPrecedes(y.utf8)
    }

    // MARK: Keys (ncdu keyInput, main state)

    /// Applies a browser key; keys that need an overlay or a side effect come back as a command.
    mutating func handle(_ key: Key, rows: Int) -> BrowserCommand? {
        defer { saveView() }
        if let command = Self.commandKeys[key] { return command(&self) }
        if let action = Self.settingKeys[key] { action(&self); return nil }
        moveCursor(key, page: max(0, rows - 3))
        return nil
    }

    private static let commandKeys: [Key: (inout Browser) -> BrowserCommand?] = [
        .char("q"): { _ in .quit },
        .char("?"): { _ in .help },
        .char("i"): { b in b.selected.map(BrowserCommand.info) },
        .char("r"): { b in b.refreshCommand() },
        .char("b"): { b in b.canShell ? .shell : .message(["Shell feature disabled.", "Re-run with --enable-shell to enable this option."]) },
        .char("d"): { b in b.deleteCommand() },
    ]

    private static let settingKeys: [Key: (inout Browser) -> Void] = [
        .char("n"): { $0.sortToggle(.name, .asc) },
        .char("s"): { $0.sortToggle($0.options.showBlocks ? .blocks : .size, .desc) },
        .char("C"): { $0.sortToggle(.items, .desc) },
        .char("M"): { b in if b.options.extended { b.sortToggle(.mtime, .desc) } },
        .char("e"): { b in b.options.showHidden.toggle(); b.loadDir() },
        .char("t"): { b in b.options.sortDirsFirst.toggle(); b.sortDir() },
        .char("a"): { $0.toggleApparent() },
        .enter: { $0.enterSelected() }, .char("l"): { $0.enterSelected() }, .right: { $0.enterSelected() },
        .char("h"): { $0.enterParent() }, .char("<"): { $0.enterParent() }, .backspace: { $0.enterParent() },
        .left: { $0.enterParent() },
        .char("c"): { $0.options.showItems.toggle() },
        .char("m"): { b in if b.options.extended { b.options.showMtime.toggle() } },
        .char("g"): { $0.cycleGraph() },
        .char("u"): { $0.cycleShared() },
    ]

    private func refreshCommand() -> BrowserCommand {
        if canRefresh { return .refresh }
        if imported { return .message(["Refresh feature disabled.", "Re-run with --enable-refresh to enable this option."]) }
        return .message(["Directory refresh feature disabled."])
    }

    private func deleteCommand() -> BrowserCommand? {
        if items.isEmpty { return nil }
        if !canDelete && imported { return .message(["File deletion is disabled.", "Re-run with --enable-delete to enable this option."]) }
        if !canDelete { return .message(["File deletion is disabled."]) }
        return selected.map { BrowserCommand.delete($0, next: nextAfterDelete()) }
    }

    /// The row the cursor moves to once the selected item is gone.
    func nextAfterDelete() -> Node? {
        if cursor + 1 < items.count { return items[cursor + 1] }
        return cursor == 0 ? nil : items[cursor - 1]
    }

    mutating func sortToggle(_ col: SortCol, _ defaultOrder: SortOrder) {
        if options.sortCol != col {
            options.sortOrder = defaultOrder
        } else {
            options.sortOrder = options.sortOrder == .asc ? .desc : .asc
        }
        options.sortCol = col
        sortDir()
    }

    private static let apparentSwap: [SortCol: SortCol] = [.size: .blocks, .blocks: .size]

    /// `a`: disk usage ⇄ apparent size; a size sort follows along.
    mutating func toggleApparent() {
        options.showBlocks.toggle()
        let wanted: SortCol = options.showBlocks ? .blocks : .size
        if Self.apparentSwap[options.sortCol] == wanted {
            options.sortCol = wanted
            sortDir()
        }
    }

    /// graph → percent → both → none → graph: a 2-bit counter (graph = bit 0, percent = bit 1).
    mutating func cycleGraph() {
        let next = ((options.showGraph ? 1 : 0) + (options.showPercent ? 2 : 0) + 1) % 4
        options.showGraph = next & 1 != 0
        options.showPercent = next & 2 != 0
    }

    private static let nextShared: [SharedColumn: SharedColumn] = [.off: .shared, .shared: .unique, .unique: .off]

    mutating func cycleShared() { options.showShared = Self.nextShared[options.showShared] ?? .off }

    /// Opens the selected directory, or goes up on the parent row.
    mutating func enterSelected() {
        guard !items.isEmpty else { return }
        guard let item = items[cursor] else { return enterParent() }
        guard item.etype == .dir else { return }
        stack.append(item)
        loadDir()
    }

    mutating func enterParent() {
        guard stack.count > 1 else { return }
        stack.removeLast()
        loadDir()
    }

    /// ncdu's keyInputSelection: (cursor, last index, page) → new cursor.
    private static let moves: [Key: (Int, Int, Int) -> Int] = [
        .down: { c, last, _ in min(last, c + 1) }, .char("j"): { c, last, _ in min(last, c + 1) },
        .up: { c, _, _ in max(0, c - 1) }, .char("k"): { c, _, _ in max(0, c - 1) },
        .home: { _, _, _ in 0 }, .end: { _, last, _ in last },
        .pageUp: { c, _, page in max(0, c - page) }, .pageDown: { c, last, page in min(last, c + page) },
    ]

    /// The index after `key` in a list of `count` rows, or nil if `key` doesn't move a cursor.
    static func moved(_ key: Key, _ index: Int, count: Int, page: Int) -> Int? {
        moves[key].map { $0(index, max(0, count - 1), page) }
    }

    /// Moves the cursor; false if `key` isn't a cursor key.
    @discardableResult
    mutating func moveCursor(_ key: Key, page: Int) -> Bool {
        guard let index = Self.moved(key, cursor, count: items.count, page: page) else { return false }
        cursor = index
        return true
    }

    /// Shows the directory holding `node` with `node` selected (the info box's links tab).
    mutating func reveal(_ node: Node) {
        var chain: [Node] = []
        var dir = node.parent
        while let d = dir, d !== root {
            chain.insert(d, at: 0)
            dir = d.parent
        }
        guard dir === root || node.parent === root else { return }
        stack = [root] + chain
        loadDir(select: node.name)
    }

    /// Selects `node`'s row (mouse clicks, after a delete); false if it isn't listed.
    @discardableResult
    mutating func select(_ node: Node?) -> Bool {
        guard let i = items.firstIndex(where: { $0 === node }) else { return false }
        cursor = i
        return true
    }

    /// Keeps the cursor inside the visible rows (ncdu does this while drawing).
    mutating func scroll(rows: Int) {
        let numrows = max(0, rows - 3)
        if cursor < top { top = cursor }
        if cursor >= top + numrows { top = max(0, cursor - numrows + 1) }
    }
}

// MARK: Rendering (ncdu browser.draw and Row)

extension Browser {
    /// The browser screen; call `scroll(rows:)` first so the cursor row is visible.
    func render(rows: Int, cols: Int, separator: String = Format.groupingSeparator) -> Screen {
        var s = Screen(rows: rows, cols: cols)
        drawHeader(&s)
        drawPath(&s)
        let numrows = max(0, rows - 3)
        for i in 0..<numrows where top + i < items.count {
            var row = RowDrawer(browser: self, row: i + 2, bg: top + i == cursor ? .sel : .default,
                                item: items[top + i], separator: separator)
            row.draw(&s)
        }
        drawFooter(&s, separator: separator)
        return s
    }

    private func drawHeader(_ s: inout Screen) {
        s.style(.hd)
        s.move(0, 0)
        s.hline(" ", s.cols)
        s.addstr("mcdu \(AppConfig.version) ~ Use the arrow keys to navigate, press ")
        s.style(.keyHd)
        s.addstr("?")
        s.style(.hd)
        s.addstr(" for help")
        if let tag = imported ? "[imported]" : (canDelete ? nil : "[readonly]") {
            s.move(0, max(0, s.cols - 10))
            s.addstr(tag)
        }
    }

    private func drawPath(_ s: inout Screen) {
        s.style(.default)
        s.move(1, 0)
        s.hline("-", s.cols)
        s.move(1, 3)
        s.addstr(" ")
        s.style(.dir)
        s.addstr(Format.shorten(Format.display(path), max(0, s.cols - 5)))
        s.style(.default)
        s.addstr(" ")
    }

    private func drawFooter(_ s: inout Screen, separator: String) {
        let blocks = options.showBlocks
        s.style(.hd)
        s.move(s.rows - 1, 0)
        s.hline(" ", s.cols)
        s.addstr(blocks ? "*" : " ")
        s.style(blocks ? .boldHd : .hd)
        s.addstr("Total disk usage: ")
        s.addsize(.hd, dir.diskUsage, si: options.si)
        s.style(blocks ? .hd : .boldHd)
        s.addstr(blocks ? "   " : "  *")
        s.addstr("Apparent size: ")
        s.addsize(.hd, dir.size, si: options.si)
        s.addstr("   Items: ")
        s.addnum(.hd, dir.items, separator: separator)
    }
}

/// One listing row, drawn part by part like ncdu's Row; `col` advances as parts are drawn.
struct RowDrawer {
    let browser: Browser
    let row: Int
    let bg: Bg
    let item: Node?
    let separator: String
    var col = 0

    init(browser: Browser, row: Int, bg: Bg, item: Node?, separator: String) {
        self.browser = browser
        self.row = row
        self.bg = bg
        self.item = item
        self.separator = separator
    }

    private var o: Options { browser.options }

    mutating func draw(_ s: inout Screen) {
        if bg == .sel {
            s.style(bg, .default)
            s.move(row, 0)
            s.hline(" ", s.cols)
        }
        flag(&s)
        size(&s)
        graph(&s)
        items(&s)
        mtime(&s)
        name(&s)
    }

    private mutating func flag(_ s: inout Screen) {
        defer { col += 2 }
        guard let item = item, item.flag != " " else { return }
        s.move(row, col)
        s.style(bg, .flag)
        s.addch(item.flag)
    }

    /// Width of the size column (with the shared column when any dir has shared data).
    var sizeWidth: Int {
        let w = o.si ? 9 : 10
        return showsShared ? w + 2 + w : w
    }

    private var showsShared: Bool { browser.hasShared && o.showShared != .off }

    private mutating func size(_ s: inout Screen) {
        defer { col += sizeWidth }
        guard let item = item else { return }
        let value = o.showBlocks ? item.diskUsage : item.size
        let shared = sharedValue(item, value)
        s.move(row, col)
        s.addsize(bg, value, si: o.si)
        guard showsShared && shared > 0 else { return }
        s.style(bg, .flag)
        s.addstr(o.showShared == .unique ? " U " : " S ")
        s.addsize(bg, shared, si: o.si)
    }

    private func sharedValue(_ item: Node, _ value: UInt64) -> UInt64 {
        let blocks = item.etype == .dir ? item.sharedBlocks : 0
        let bytes = item.etype == .dir ? item.sharedSize : 0
        let shared = o.showBlocks ? blocks.multipliedReportingOverflow(by: 512).partialValue : bytes
        return o.showShared == .unique ? value - min(value, shared) : shared
    }

    private mutating func graph(_ s: inout Screen) {
        guard showsGraph(cols: s.cols) else { return }
        let bar = max(s.cols / 7, 10)
        defer { col += graphWidth(bar) }
        guard let item = item else { return }
        drawGraph(&s, item, bar)
    }

    /// The graph/percent column needs one of them on and 20 free columns.
    private func showsGraph(cols: Int) -> Bool { (o.showGraph || o.showPercent) && col + 20 <= cols }

    private func graphWidth(_ bar: Int) -> Int {
        3 + (o.showGraph ? bar : 0) + (o.showPercent ? 6 : 0) + (o.showGraph && o.showPercent ? 1 : 0)
    }

    private func drawGraph(_ s: inout Screen, _ item: Node, _ bar: Int) {
        s.move(row, col)
        s.style(bg, .default)
        s.addstr("[")
        if o.showPercent { percent(&s, item) }
        if o.showGraph && o.showPercent { s.addstr(" ") }
        if o.showGraph { bars(&s, item, bar) }
        s.style(bg, .default)
        s.addstr("]")
    }

    private func percent(_ s: inout Screen, _ item: Node) {
        let dir = browser.dir
        s.style(bg, .num)
        let text = Format.percent(o.showBlocks ? item.blocks : item.size, of: o.showBlocks ? dir.blocks : dir.size)
        s.addstr(String(text.dropLast()))
        s.style(bg, .default)
        s.addstr("%")
    }

    private static let glyphs: [GraphStyle: [Character]] = [
        .hash: [" ", " ", " ", " ", " ", " ", " ", " ", "#"],
        .half: [" ", " ", " ", " ", "▌", "▌", "▌", "▌", "█"],
        .eighth: [" ", "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█"],
    ]

    private func bars(_ s: inout Screen, _ item: Node, _ bar: Int) {
        let cells = Self.barFractions(value: o.showBlocks ? item.blocks : item.size,
                                      max: o.showBlocks ? browser.maxBlocks : browser.maxSize, bar: bar)
        let table = Self.glyphs[o.graphStyle] ?? Self.glyphs[.hash]!
        s.style(bg, .graph)
        for frac in cells { s.addch(table[frac]) }
    }

    /// ncdu's bar arithmetic: per cell, how many eighths (0–8) are filled.
    static func barFractions(value: UInt64, max: UInt64, bar: Int) -> [Int] {
        let scale: UInt64 = max < UInt64(bar) ? UInt64(bar) : 1
        var num = value &* scale
        let per = Swift.max(1, max &* scale / UInt64(bar))
        return (0..<bar).map { _ in
            let frac = Int(Swift.min(8, Swift.min(num, UInt64.max / 8) * 8 / per))
            num -= Swift.min(num, per)
            return frac
        }
    }

    private mutating func items(_ s: inout Screen) {
        guard o.showItems && col + 10 <= s.cols else { return }
        defer { col += 7 }
        guard let item = item, item.etype == .dir else { return }
        s.move(row, col)
        s.style(bg, .num)
        Self.itemCount(&s, item.items, bg, separator)
    }

    /// The item count with ncdu's styles (suffixes in default, the number in num).
    static func itemCount(_ s: inout Screen, _ n: UInt64, _ bg: Bg, _ separator: String) {
        let text = Format.itemCount(n, separator: separator)
        if n >= 999_950_000 {
            s.style(bg, .default)
            s.addstr("  > ")
            s.style(bg, .num)
            s.addstr("1")
            s.style(bg, .default)
            return s.addstr("G")
        }
        s.addstr(n >= 100_000 ? String(text.dropLast()) : text)
        if n >= 1000 { s.style(bg, .default) }
        if n >= 100_000 { s.addstr(String(text.suffix(1))) }
    }

    private mutating func mtime(_ s: inout Screen) {
        guard o.showMtime && col + 37 <= s.cols else { return }
        defer { col += 27 }
        s.move(row, col + 1)
        let node = item ?? browser.dir
        guard node.ext?.mtime != nil else { return s.addstr(Format.noMTime) }
        s.style(bg, .num)
        s.addstr(Format.mtime(node.latestMtime))
    }

    private func name(_ s: inout Screen) {
        s.move(row, col)
        guard let item = item else {
            s.style(bg, .dir)
            return s.addstr("/..")
        }
        s.style(bg, item.etype == .dir ? .dir : .default)
        s.addstr(item.etype.isDirectory ? "/" : " ")
        s.addstr(Format.shorten(Format.display(item.name), max(0, s.cols - col - 1)))
    }
}
