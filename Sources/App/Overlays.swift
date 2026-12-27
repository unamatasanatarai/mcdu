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

    func render(_ s: inout Screen) {
        let box = s.box(15, 60, title: "mcdu help")
        s.tab(box, col: 30, selected: tab == .keys, num: 1, label: "Keys")
        s.tab(box, col: 39, selected: tab == .format, num: 2, label: "Format")
        s.tab(box, col: 50, selected: tab == .about, num: 3, label: "About")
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

    var selectedLink: Node? { links.indices.contains(linksIndex) ? links[linksIndex] : nil }

    func render(_ s: inout Screen, si: Bool, separator: String) {
        let box = s.box(height, Self.width, title: "Item info")
        if entry.etype == .link {
            s.tab(box, col: Self.width - 19, selected: tab == .info, num: 1, label: "Info")
            s.tab(box, col: Self.width - 10, selected: tab == .links, num: 2, label: "Links")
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
    static func render(_ s: inout Screen) {
        let box = s.box(4, 22, title: "Confirm quit")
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
