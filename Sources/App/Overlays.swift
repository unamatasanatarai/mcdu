import Foundation

// The help, info, quit and message boxes (SPEC.md §11.1–§11.4), ported from ncdu 2.9.2's
// browser.zig. Each one draws on top of the browser screen.

// MARK: Help

struct HelpOverlay: Equatable {
    enum Tab: Equatable { case keys, format, about }

    var tab = Tab.keys
    var offset = 0

    static let keys: [(String, String)] = [
        ("up, k", "Move cursor up"), ("down, j", "Move cursor down"),
        ("right/enter", "Open selected directory"), ("left, <, h", "Open parent directory"),
        ("n", "Sort by name (ascending/descending)"), ("s", "Sort by size (ascending/descending)"),
        ("C", "Sort by items (ascending/descending)"), ("M", "Sort by mtime (-e flag)"),
        ("d", "Delete selected file or directory"), ("t", "Toggle dirs before files when sorting"),
        ("g", "Show percentage and/or graph"), ("u", "Show/hide hard link shared sizes"),
        ("a", "Toggle between apparent size and disk usage"), ("c", "Toggle display of child item counts"),
        ("m", "Toggle display of latest mtime (-e flag)"), ("e", "Show/hide hidden or excluded files"),
        ("i", "Show information about selected item"), ("r", "Recalculate the current directory"),
        ("b", "Open Terminal in current directory"), ("q", "Quit mcdu"),
    ]
    static let keyLines = 10

    static let flags: [(String, String)] = [
        ("!", "An error occurred while reading this directory"),
        (".", "An error occurred while reading a subdirectory"),
        ("<", "File or directory is excluded from the statistics"),
        ("e", "Empty directory"),
        (">", "Directory was on another filesystem"),
        ("@", "This is not a file nor a dir (symlink, socket, ...)"),
        ("^", "Excluded Linux pseudo-filesystem"),
        ("H", "Same file was already counted (hard link)"),
    ]

    /// "mcdu" in 5 × 28 cells; `#` cells are drawn in the `sel` style.
    static let logo = [
        "#######.#####.....##..##..##",
        "##.#.##.##........##..##..##",
        "##.#.##.##.....######.##..##",
        "##.#.##.##.....##..##.##..##",
        "##.#.##.#####..######.######",
    ]

    static let height = 15, width = 60
    static let tabs: [(col: Int, num: Int, label: String)] = [(30, 1, "Keys"), (39, 2, "Format"), (50, 3, "About")]

    func render(_ s: inout Screen) {
        let box = s.box(Self.height, Self.width, title: "mcdu help")
        for (t, item) in zip([Tab.keys, .format, .about], Self.tabs) {
            s.tab(box, col: item.col, selected: tab == t, num: item.num, label: item.label)
        }
        box.move(&s, 13, 42)
        Self.keyHint(&s, "Press ", "q", " to close")
        switch tab {
        case .keys: drawKeys(&s, box)
        case .format: Self.drawFormat(&s, box)
        case .about: Self.drawAbout(&s, box)
        }
    }

    /// "<before><key><after>" with the key in key style.
    static func keyHint(_ s: inout Screen, _ before: String, _ key: String, _ after: String) {
        s.style(.default)
        s.addstr(before)
        s.style(.key)
        s.addstr(key)
        s.style(.default)
        s.addstr(after)
    }

    private func drawKeys(_ s: inout Screen, _ box: Box) {
        for (i, entry) in Self.keys[offset..<offset + Self.keyLines].enumerated() {
            box.move(&s, i + 2, 13 - entry.0.count)
            s.style(.key)
            s.addstr(entry.0)
            s.style(.default)
            s.addstr(" " + entry.1)
        }
        if offset < Self.keys.count - Self.keyLines {
            box.move(&s, 12, 25)
            s.addstr("-- more --")
        }
    }

    private static func drawFormat(_ s: inout Screen, _ box: Box) {
        box.move(&s, 2, 3)
        s.style(.bold)
        s.addstr("X  [size] [graph] [file or directory]")
        box.move(&s, 3, 4)
        s.style(.default)
        s.addstr("The X is only present in the following cases:")
        for (i, flag) in flags.enumerated() {
            box.move(&s, i + 5, 4)
            s.style(.flag)
            s.addstr(flag.0)
            s.style(.default)
            s.addstr(" " + flag.1)
        }
    }

    private static func drawAbout(_ s: inout Screen, _ box: Box) {
        for (n, line) in logo.enumerated() {
            box.move(&s, n + 3, 12)
            for cell in line {
                s.style(cell == "#" ? .sel : .default)
                s.addstr(" ")
            }
        }
        s.style(.default)
        for (row, text) in [(3, "MacOS"), (4, "Disk"), (5, "Usage")] {
            box.move(&s, row, 43)
            s.addstr(text)
        }
        s.style(.num)
        box.move(&s, 7, 43)
        s.addstr(AppConfig.version)
        s.style(.default)
        box.move(&s, 9, 11)
        s.addstr("Behaviour cloned from ncdu by Yorhel")
        box.move(&s, 10, 16)
        s.addstr("https://dev.yorhel.nl/ncdu")
        box.move(&s, 11, 10)
        s.addstr(AppConfig.repositoryURL)
    }

    /// The URL under column `col` of a screen line, for clicks in the About tab.
    static func link(in line: String, at col: Int) -> String? {
        let chars = Array(line)
        guard chars.indices.contains(col), chars[col] != " " else { return nil }
        let start = chars[..<col].lastIndex(of: " ").map { $0 + 1 } ?? 0
        let end = chars[col...].firstIndex(of: " ") ?? chars.count
        let word = String(chars[start..<end])
        return word.hasPrefix("https://") ? word : nil
    }

    private static let tabKeys: [Key: (Tab) -> Tab] = [
        .char("1"): { _ in .keys }, .char("2"): { _ in .format }, .char("3"): { _ in .about },
        .char("h"): { $0 == .about ? .format : .keys }, .left: { $0 == .about ? .format : .keys },
        .char("l"): { $0 == .keys ? .format : .about }, .right: { $0 == .keys ? .format : .about },
    ]
    private static let scrollDown: Set<Key> = [.char("j"), .char(" "), .down, .pageDown]
    private static let scrollUp: Set<Key> = [.char("k"), .up, .pageUp]

    /// Applies a key; false means the help closes. Changing tabs resets the scroll.
    mutating func handle(_ key: Key) -> Bool {
        if let change = Self.tabKeys[key] {
            let next = change(tab)
            if next != tab { offset = 0 }
            tab = next
            return true
        }
        if Self.scrollDown.contains(key) {
            offset = min(offset + 1, tab == .keys ? Self.keys.count - Self.keyLines : 0)
            return true
        }
        guard Self.scrollUp.contains(key) else { return false }
        offset = max(0, offset - 1)
        return true
    }
}

// MARK: Info

struct InfoOverlay: Equatable {
    enum Tab: Equatable { case info, links }

    let entry: Node
    var tab = Tab.info
    /// Every link of the entry's inode, sorted by path (links tab).
    private(set) var links: [Node] = []
    private(set) var linksIndex = 0
    private(set) var linksTop = 0

    init(entry: Node, tab: Tab = .info, root: Node) {
        self.entry = entry
        self.tab = .info
        if tab == .links { showLinks(root: root) }
    }

    static let width = 60

    /// ncdu's dynamic height.
    var height: Int {
        if tab == .links { return 5 + 8 }
        let ext = entry.ext != nil ? 1 : 0
        let link = entry.etype == .link ? 1 : 0
        return 5 + 4 + ext + link + dirRows
    }

    private var dirRows: Int {
        guard entry.etype == .dir else { return 0 }
        return 1 + (entry.sharedSize > 0 ? 2 : 0) + (entry.sharedBlocks > 0 ? 2 : 0)
    }

    mutating func showLinks(root: Node) {
        tab = .links
        guard links.isEmpty else { return }
        links = Totals.links(of: entry, in: root)
        linksIndex = links.firstIndex { $0 === entry } ?? 0
        scrollLinks()
    }

    private mutating func scrollLinks() {
        let numrows = max(0, height - 4)
        if linksIndex < linksTop { linksTop = linksIndex }
        if linksIndex >= linksTop + numrows { linksTop = linksIndex - numrows + 1 }
    }

    /// Moves the links selection (page 5); false if `key` isn't a selection key.
    mutating func moveLink(_ key: Key) -> Bool {
        guard let index = Browser.moved(key, linksIndex, count: links.count, page: 5) else { return false }
        linksIndex = index
        scrollLinks()
        return true
    }

    /// The tabs a link entry shows.
    static let tabs: [(col: Int, num: Int, label: String)] = [(width - 19, 1, "Info"), (width - 10, 2, "Links")]

    /// The tab key under box cell (r, c); only link entries have tabs.
    func tabKey(_ r: Int, _ c: Int) -> Key? {
        entry.etype == .link ? Box.tabKey(Self.tabs, r, c) : nil
    }

    var selectedLink: Node? { links.indices.contains(linksIndex) ? links[linksIndex] : nil }

    func render(_ s: inout Screen, si: Bool, separator: String) {
        let box = s.box(height, Self.width, title: "Item info")
        if entry.etype == .link {
            s.tab(box, col: Self.tabs[0].col, selected: tab == .info, num: 1, label: "Info")
            s.tab(box, col: Self.tabs[1].col, selected: tab == .links, num: 2, label: "Links")
        }
        var row = 2
        if tab == .info {
            InfoText(box: box, entry: entry, si: si, separator: separator).draw(&s, &row)
        } else {
            drawLinks(&s, box)
        }
        box.move(&s, height - 2, Self.width - 30)
        HelpOverlay.keyHint(&s, "Press ", "i", " to close this window")
    }

    private func drawLinks(_ s: inout Screen, _ box: Box) {
        let numrows = max(0, height - 4)
        for i in 0..<numrows where linksTop + i < links.count {
            let link = links[linksTop + i]
            s.style(linksTop + i == linksIndex ? .sel : .default)
            box.move(&s, 2 + i, 2)
            s.addstr(link === entry ? "*" : " ")
            s.addstr(Format.shorten(Format.display(link.path(withRoot: false)), Self.width - 5))
        }
        s.style(.default)
        box.move(&s, height - 2, 4)
        s.addstr(Format.pad(String(linksIndex + 1), 3) + "/\(links.count)")
    }
}

/// The info tab's lines (ncdu drawInfo).
struct InfoText {
    let box: Box
    let entry: Node
    let si: Bool
    let separator: String

    func draw(_ s: inout Screen, _ row: inout Int) {
        name(&s, &row)
        typeOrMode(&s, &row)
        modified(&s, &row)
        let dir = entry.etype == .dir
        size(&s, &row, "   Disk usage: ", entry.diskUsage, dir ? entry.sharedBlocks.multipliedReportingOverflow(by: 512).partialValue : 0)
        size(&s, &row, "Apparent size: ", entry.size, dir ? entry.sharedSize : 0)
        subItems(&s, &row)
        linkCount(&s, &row)
    }

    private func label(_ s: inout Screen, _ row: Int, _ text: String) {
        box.move(&s, row, 3)
        s.style(.bold)
        s.addstr(text)
    }

    private func name(_ s: inout Screen, _ row: inout Int) {
        label(&s, row, "Name: ")
        s.style(.default)
        s.addstr(Format.shorten(Format.display(entry.name), InfoOverlay.width - 11))
        row += 1
    }

    private static let typeNames: [EType: String] = [.dir: "Directory", .nonreg: "Other", .reg: "File", .link: "File"]

    private func typeOrMode(_ s: inout Screen, _ row: inout Int) {
        box.move(&s, row, 3)
        s.style(.bold)
        defer { row += 1 }
        guard let ext = entry.ext else {
            s.addstr("Type: ")
            s.style(.default)
            return s.addstr(Self.typeNames[entry.etype] ?? "Excluded")
        }
        ownership(&s, ext)
    }

    /// "Mode: <mode>  UID: <uid> GID: <gid>", each part only when recorded.
    private func ownership(_ s: inout Screen, _ ext: Ext) {
        let parts: [(String, String?)] = [
            ("Mode: ", ext.mode.map(Format.mode)), ("  UID: ", ext.uid.map { Self.leftAligned($0) }),
            (" GID: ", ext.gid.map { Self.leftAligned($0) }),
        ]
        for case let (title, value?) in parts {
            s.style(.bold)
            s.addstr(title)
            s.style(.default)
            s.addstr(value)
        }
    }

    static func leftAligned(_ v: UInt32) -> String {
        let text = String(v)
        return text + String(repeating: " ", count: max(0, 6 - text.count))
    }

    private func modified(_ s: inout Screen, _ row: inout Int) {
        guard let mtime = entry.ext?.mtime else { return }
        label(&s, row, "Last modified: ")
        let text = Format.mtime(mtime)
        s.style(text.hasPrefix(" ") ? .default : .num)      // ncdu: "invalid mtime" isn't a number
        s.addstr(text)
        row += 1
    }

    private func size(_ s: inout Screen, _ row: inout Int, _ title: String, _ value: UInt64, _ shared: UInt64) {
        s.style(.bold)
        sizeRow(&s, &row, title, value)
        guard shared > 0 else { return }
        s.style(.default)
        sizeRow(&s, &row, "     > shared: ", shared)
        sizeRow(&s, &row, "     > unique: ", value - min(value, shared))
    }

    private func sizeRow(_ s: inout Screen, _ row: inout Int, _ title: String, _ value: UInt64) {
        box.move(&s, row, 3)
        s.addstr(title)
        s.addsize(.default, value, si: si)
        s.addstr(" (")
        s.addnum(.default, value, separator: separator)
        s.addstr(")")
        row += 1
    }

    private func subItems(_ s: inout Screen, _ row: inout Int) {
        guard entry.etype == .dir else { return }
        label(&s, row, "    Sub items: ")
        s.addnum(.default, entry.items, separator: separator)
        row += 1
    }

    private func linkCount(_ s: inout Screen, _ row: inout Int) {
        guard entry.etype == .link else { return }
        label(&s, row, "   Link count: ")
        s.addnum(.default, UInt64(entry.nlink), separator: separator)
        box.move(&s, row, 23)
        s.style(.bold)
        s.addstr("  Inode: ")
        s.style(.default)
        s.addstr(String(entry.ino))
        row += 1
    }
}

// MARK: Quit and message

enum QuitOverlay {
    static let height = 4, width = 22

    /// `y` and `N` in "Really quit? (y/N)" at box row 2.
    static func key(_ r: Int, _ c: Int) -> Key? {
        [16: Key.char("y"), 18: .char("n")][r == 2 ? c : -1]
    }

    static func render(_ s: inout Screen) {
        let box = s.box(height, width, title: "Confirm quit")
        box.move(&s, 2, 2)
        s.addstr("Really quit? (")
        s.style(.key)
        s.addstr("y")
        s.style(.default)
        s.addstr("/")
        s.style(.key)
        s.addstr("N")
        s.style(.default)
        s.addstr(")")
    }
}

enum MessageOverlay {
    static func render(_ s: inout Screen, _ lines: [String]) {
        let box = s.box(lines.count + 5, 60, title: "Message")
        for (i, line) in lines.enumerated() {
            box.move(&s, i + 2, 2)
            s.addstr(line)
        }
        box.move(&s, lines.count + 3, 33)
        s.addstr("Press any key to continue")
    }
}

// MARK: Scan progress (SPEC.md §11.5)

/// The scan screen's own state; the counters come from ScanProgress.
struct ScanScreen: Equatable {
    /// `q` was pressed with --confirm-quit: "Press y to confirm".
    var confirmQuit = false
    /// ncdu's animation_pos, advanced once per refresh interval (ncdu advances it before its
    /// first draw, so it starts at 1).
    var frame = 1
    /// The directory that couldn't be opened ("Scan error" box), or nil while scanning.
    var error: String?

    static let animation = Array("Scanning...")

    mutating func tick() {
        frame += 1
        if frame >= Self.animation.count * 2 { frame = 0 }
    }

    /// ncdu sink.draw: an empty screen with the progress, finalizing or error box.
    func render(_ s: inout Screen, _ p: ScanProgress.Snapshot, threads: Int, animate: Bool, si: Bool, separator: String) {
        let width = max(0, s.cols - 5)
        if let path = error { return Self.drawError(&s, path, width) }
        if p.finalizing { return Self.drawFinalizing(&s, width) }
        drawProgress(&s, p, width, threads: threads, animate: animate, si: si, separator: separator)
    }

    private static func drawFinalizing(_ s: inout Screen, _ width: Int) {
        let box = s.box(4, width, title: "Finalizing")
        box.move(&s, 2, 2)
        s.addstr("Counting hardlinks... ")
    }

    private func drawProgress(_ s: inout Screen, _ p: ScanProgress.Snapshot, _ width: Int, threads: Int, animate: Bool, si: Bool, separator: String) {
        let numthreads = min(max(1, threads), max(1, s.rows - 10))
        let box = s.box(8 + numthreads, width, title: "Scanning...")
        Self.drawTotals(&s, box, p, width, si: si, separator: separator)
        for i in 0..<numthreads {
            box.move(&s, 3 + i, 4)
            let path = i < p.currentPaths.count ? p.currentPaths[i] : nil
            s.addstr(Format.shorten(Format.display(path ?? "(waiting)"), max(0, width - 6)))
        }
        Self.drawWarning(&s, box, p.lastError, numthreads, width)
        drawPrompt(&s, box, numthreads, width)
        if animate && width > 40 { drawAnimation(&s, box, numthreads) }
    }

    private static func drawTotals(_ s: inout Screen, _ box: Box, _ p: ScanProgress.Snapshot, _ width: Int, si: Bool, separator: String) {
        box.move(&s, 2, 2)
        s.addstr("Total items: ")
        s.addnum(.default, p.files, separator: separator)
        guard width > 48 else { return }
        box.move(&s, 2, 30)
        s.addstr("size: ")
        s.addsize(.default, p.bytes, si: si)
    }

    private static func drawWarning(_ s: inout Screen, _ box: Box, _ error: String?, _ numthreads: Int, _ width: Int) {
        guard let error = error else { return }
        box.move(&s, 4 + numthreads, 2)
        s.style(.bold)
        s.addstr("Warning: ")
        s.style(.default)
        s.addstr("error scanning " + Format.shorten(Format.display(error), max(0, width - 28)))
        box.move(&s, 5 + numthreads, 3)
        s.addstr("some directory sizes may not be correct.")
    }

    private func drawPrompt(_ s: inout Screen, _ box: Box, _ numthreads: Int, _ width: Int) {
        box.move(&s, 6 + numthreads, max(0, width - (confirmQuit ? 20 : 18)))
        HelpOverlay.keyHint(&s, "Press ", confirmQuit ? "y" : "q", confirmQuit ? " to confirm" : " to abort")
    }

    /// "Scanning..." types itself out over 11 frames, then is erased from the end.
    private func drawAnimation(_ s: inout Screen, _ box: Box, _ numthreads: Int) {
        let text = Self.animation
        if frame < text.count {
            box.move(&s, 6 + numthreads, 2)
            return s.addstr(String(text[0...frame]))
        }
        for i in stride(from: text.count - 1, to: frame - text.count, by: -1) {
            box.move(&s, 6 + numthreads, 2 + i)
            s.addstr(String(text[i]))
        }
    }

    private static func drawError(_ s: inout Screen, _ path: String, _ width: Int) {
        let box = s.box(6, width, title: "Scan error")
        box.move(&s, 2, 2)
        s.addstr("Unable to open directory:")
        box.move(&s, 3, 4)
        s.addstr(Format.shorten(Format.display(path), max(0, width - 10)))
        box.move(&s, 4, max(0, width - 27))
        s.addstr("Press any key to continue")
    }
}

// MARK: Delete (SPEC.md §11.6)

/// A row of buttons; h/← and l/→ move the selection like ncdu's confirm and error boxes.
struct Buttons: Equatable {
    var selected: Int

    /// Moves the selection; false if `key` isn't a selection key.
    mutating func move(_ key: Key) -> Bool {
        if key == .char("h") || key == .left {
            selected = max(0, selected - 1)
            return true
        }
        guard key == .char("l") || key == .right else { return false }
        selected = min(2, selected + 1)
        return true
    }

    /// The button whose label covers box cell (r, c); the labels sit on row 4.
    static func index(_ labels: [(Int, String)], _ r: Int, _ c: Int) -> Int? {
        guard r == 4 else { return nil }
        return labels.firstIndex { c >= $0.0 && c < $0.0 + $0.1.count }
    }

    func draw(_ s: inout Screen, _ box: Box, _ labels: [(Int, String)]) {
        for (i, label) in labels.enumerated() {
            box.move(&s, 4, label.0)
            s.style(i == selected ? .sel : .default)
            s.addstr(label.1)
        }
        s.style(.default)
    }
}

struct DeleteConfirm: Equatable {
    let node: Node
    let next: Node?
    /// yes, no, don't ask me again; ncdu starts on "no".
    var buttons = Buttons(selected: 1)
    static let labels = [(15, "yes"), (25, "no"), (31, "don't ask me again")]

    func render(_ s: inout Screen, command: String) {
        let box = s.box(6, 60, title: "Confirm delete")
        box.move(&s, 1, 2)
        if command.isEmpty {
            s.addstr("Are you sure you want to delete \"" + Format.shorten(Format.display(node.name), 21) + "\"")
            if node.etype != .dir {
                s.addstr("?")
            } else {
                box.move(&s, 2, 18)
                s.addstr("and all of its contents?")
            }
        } else {
            s.addstr("Are you sure you want to run \"" + Format.shorten(Format.display(command), 25) + "\"")
            box.move(&s, 2, 4)
            s.addstr("on \"" + Format.shorten(Format.display(node.name), 50) + "\"")
        }
        buttons.draw(&s, box, Self.labels)
    }
}

struct DeleteError: Equatable {
    /// The path as ncdu shows it (root excluded).
    let path: String
    let code: Int32
    /// abort, ignore, ignore all.
    var buttons = Buttons(selected: 0)
    static let labels = [(14, "abort"), (23, "ignore"), (33, "ignore all")]

    func render(_ s: inout Screen) {
        let box = s.box(6, 60, title: "Error")
        box.move(&s, 1, 2)
        s.addstr("Error deleting " + Format.shorten(Format.display(path), 41))
        box.move(&s, 2, 4)
        s.addstr(Format.errorString(code))
        buttons.draw(&s, box, Self.labels)
    }
}

enum DeletingOverlay {
    static func render(_ s: inout Screen, _ path: String) {
        let box = s.box(6, 60, title: "Deleting...")
        box.move(&s, 2, 2)
        s.addstr(Format.shorten(Format.display(path), 56))
        box.move(&s, 4, 41)
        HelpOverlay.keyHint(&s, "Press ", "q", " to abort")
    }
}

// MARK: Button bar and disk line (SPEC.md §12.7)

/// The size of the volume holding the scanned directory.
struct DiskSpace: Equatable {
    var total: UInt64
    var free: UInt64

    var used: UInt64 { total - min(total, free) }
    var percentUsed: Int { total == 0 ? 0 : Int((Double(used) * 100 / Double(total)).rounded()) }

    /// statfs(2) of `path`; nil when it fails (an import from another machine).
    static func of(_ path: String) -> DiskSpace? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        let block = UInt64(fs.f_bsize)
        return DiskSpace(total: UInt64(fs.f_blocks) * block, free: UInt64(fs.f_bavail) * block)
    }

    func text(si: Bool) -> String {
        let size = { (v: UInt64) in Format.sizeString(v, si: si).trimmingCharacters(in: .whitespaces) }
        return "Disk size: \(size(total))   " + shortText(si: si)
    }

    /// The fallback for narrow windows.
    func shortText(si: Bool) -> String {
        let size = { (v: UInt64) in Format.sizeString(v, si: si).trimmingCharacters(in: .whitespaces) }
        return "Used: \(size(used)) (\(percentUsed)%)   Free: \(size(free))"
    }
}

/// The window's last row: `i`/`d`/`r` buttons on the left, the disk line on the right.
enum ButtonBar {
    static let buttons: [(key: Character, label: String)] = [("i", "Info"), ("d", "Delete"), ("r", "Refresh")]

    /// Each button's columns (key + " label ") and its key.
    static var spans: [(columns: Range<Int>, key: Key)] {
        var col = 0
        return buttons.map { button in
            let span = col..<(col + button.label.count + 3)
            col = span.upperBound + 1
            return (span, Key.char(button.key))
        }
    }

    static func key(atColumn col: Int) -> Key? {
        spans.first { $0.columns.contains(col) }?.key
    }

    static func render(_ s: inout Screen, disk: DiskSpace?, si: Bool) {
        let row = s.rows - 1
        s.move(row, 0)
        s.style(.hd)
        s.hline(" ", s.cols)
        for (button, span) in zip(buttons, spans) {
            s.move(row, span.columns.lowerBound)
            s.style(.keyHd)
            s.addstr(String(button.key))
            s.style(.sel)
            s.addstr(" \(button.label) ")
        }
        drawDisk(&s, row, disk, si: si)
    }

    private static func drawDisk(_ s: inout Screen, _ row: Int, _ disk: DiskSpace?, si: Bool) {
        let first = (spans.last?.columns.upperBound ?? 0) + 2
        let texts = disk.map { [$0.text(si: si), $0.shortText(si: si)] } ?? []
        guard let text = texts.first(where: { s.cols - 1 - $0.count >= first }) else { return }
        s.move(row, s.cols - 1 - text.count)
        s.style(.hd)
        s.addstr(text)
    }
}
