import Foundation

/// Session state machine and overlays (SPEC.md §11.1–§11.4). The overlay goldens were checked
/// against ncdu 2.9.2 with scripts/screen_parity.sh.
enum SessionTests {
    /// BrowserTests.demo plus hard links: big/l1 and other/l2 share inode 42.
    static func linked() -> Node {
        tree(dirNode("/tmp/demo", [
            dirNode("big", [fileNode("x.bin", blocks: 4096), linkNode("l1", ino: 42, nlink: 2, blocks: 8)]),
            fileNode("a.bin", blocks: 2048),
            dirNode("empty"),
            dirNode("other", [linkNode("l2", ino: 42, nlink: 2, blocks: 8)]),
        ]))
    }

    static func session(_ root: Node = linked(), _ configure: (inout Options) -> Void = { _ in }) -> Session {
        var o = Options()
        configure(&o)
        return Session(browser: Browser(root: root, options: o))
    }

    @discardableResult
    static func press(_ s: inout Session, _ keys: Key...) -> [Effect] {
        keys.compactMap { s.handle($0, rows: 24) }
    }

    /// Rows `from...` of an 80×24 render, trailing spaces removed.
    static func rows(_ s: inout Session, _ range: ClosedRange<Int>) -> [String] {
        let lines = s.render(rows: 24, cols: 80, separator: ",").lines
        return range.map { lines[$0].replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
    }

    static func run(_ t: TestRunner) {
        help(t)
        info(t)
        quitAndMessage(t)
        routing(t)
        mouseAndMenus(t)
    }

    static func help(_ t: TestRunner) {
        t("help golden: keys tab with -- more --") {
            var s = session()
            press(&s, .char("?"))
            try expectEqual(rows(&s, 5...19), [
                "e   0.0   ┌── mcdu help ────────────────1:Keys───2:Format───3:About──┐",
                "          │                                                          │",
                "          │       up, k Move cursor up                               │",
                "          │     down, j Move cursor down                             │",
                "          │ right/enter Open selected directory                      │",
                "          │  left, <, h Open parent directory                        │",
                "          │           n Sort by name (ascending/descending)          │",
                "          │           s Sort by size (ascending/descending)          │",
                "          │           C Sort by items (ascending/descending)         │",
                "          │           M Sort by mtime (-e flag)                      │",
                "          │           d Delete selected file or directory            │",
                "          │           t Toggle dirs before files when sorting        │",
                "          │                        -- more --                        │",
                "          │                                         Press q to close │",
                "          └──────────────────────────────────────────────────────────┘",
            ])
            let screen = s.render(rows: 24, cols: 80, separator: ",")
            try expectEqual(screen[7, 22].style, .key)        // "k" of "up, k" (box col 8–12)
            try expectEqual(screen[5, 40].style, .keyHd)      // the selected tab "1" (box col 30)
            try expectEqual(screen[5, 49].style, .key)        // "2" of the unselected 2:Format
        }
        t("help scrolls to 10 at most, resets on tab change, closes on other keys") {
            var s = session()
            press(&s, .char("?"))
            for _ in 0..<15 { press(&s, .char("j")) }
            try expectEqual(s.mode, .help(HelpOverlay(tab: .keys, offset: 10)))
            let last = rows(&s, 16...17)
            try expectEqual(last, ["          │           q Quit mcdu                                    │",
                                   "          │                                                          │"])
            press(&s, .char("k"))
            try expectEqual(s.mode, .help(HelpOverlay(tab: .keys, offset: 9)))
            press(&s, .char("l"))
            try expectEqual(s.mode, .help(HelpOverlay(tab: .format, offset: 0)))
            press(&s, .char("j"), .right)
            try expectEqual(s.mode, .help(HelpOverlay(tab: .about, offset: 0)))
            press(&s, .left, .left, .char("3"), .char("x"))
            try expectEqual(s.mode, .browser)
        }
        t("help format and about tabs") {
            var s = session()
            press(&s, .char("?"), .char("2"))
            let format = rows(&s, 7...16)
            try expectEqual(format[0], "          │  X  [size] [graph] [file or directory]                   │")
            try expectEqual(format[1], "          │   The X is only present in the following cases:          │")
            try expectEqual(format[3], "          │   ! An error occurred while reading this directory       │")
            try expectEqual(format[9], "          │   ^ Excluded Linux pseudo-filesystem                     │")
            press(&s, .char("3"))
            let about = rows(&s, 8...15)
            try expectEqual(about[0], "          │                                          MacOS           │")
            try expectEqual(about[6], "          │          Behaviour cloned from ncdu by Yorhel            │")
            let screen = s.render(rows: 24, cols: 80, separator: ",")
            // Logo row 1 "#######.#####..." starts at box column 12 → screen column 22.
            try expectEqual((22..<29).map { screen[8, $0].style }, Array(repeating: .sel, count: 7))
            try expectEqual(screen[8, 29].style, .default)
            try expectEqual(screen[12, 53].style, .num)       // the version (box col 43)
        }
    }

    static func info(_ t: TestRunner) {
        t("info golden: directory with shared sizes") {
            var s = session()
            press(&s, .char("i"))
            try expectEqual(rows(&s, 5...18), [
                "e   0.0   ┌── Item info ─────────────────────────────────────────────┐",
                "          │                                                          │",
                "          │  Name: big                                               │",
                "          │  Type: Directory                                         │",
                "          │     Disk usage:   2.0 MiB (2,101,248)                    │",
                "          │       > shared:   4.0 KiB (4,096)                        │",
                "          │       > unique:   2.0 MiB (2,097,152)                    │",
                "          │  Apparent size:   2.0 MiB (2,101,248)                    │",
                "          │       > shared:   4.0 KiB (4,096)                        │",
                "          │       > unique:   2.0 MiB (2,097,152)                    │",
                "          │      Sub items: 2                                        │",
                "          │                                                          │",
                "          │                             Press i to close this window │",
                "          └──────────────────────────────────────────────────────────┘",
            ])
        }
        t("info golden: link with both tabs") {
            var s = session()
            press(&s, .enter, .down, .down, .char("i"))
            try expectEqual(rows(&s, 7...16), [
                "          ┌── Item info ───────────────────────────1:Info───2:Links──┐",
                "          │                                                          │",
                "          │  Name: l1                                                │",
                "          │  Type: File                                              │",
                "          │     Disk usage:   4.0 KiB (4,096)                        │",
                "          │  Apparent size:   4.0 KiB (4,096)                        │",
                "          │     Link count: 2      Inode: 42                         │",
                "          │                                                          │",
                "          │                             Press i to close this window │",
                "          └──────────────────────────────────────────────────────────┘",
            ])
            press(&s, .char("2"))
            let links = rows(&s, 6...17)
            try expectEqual(links[2], "          │ *big/l1                                                  │")
            try expectEqual(links[3], "          │  other/l2                                                │")
            try expectEqual(links[11], "          │     1/2                     Press i to close this window │")
            press(&s, .down)
            guard case .info(let box) = s.mode else { return try expect(false, "info closed") }
            try expectEqual(box.selectedLink?.name, "l2")
            press(&s, .enter)
            try expectEqual(s.mode, .browser)
            try expectEqual(s.browser.path, "/tmp/demo/other")
            try expectEqual(s.browser.selected?.name, "l2")
        }
        t("info with ext shows mode, ids and mtime") {
            let f = fileNode("f", blocks: 8)
            f.ext = Ext(mtime: 0, uid: 501, gid: 20, mode: 0o100644)
            var s = session(tree(dirNode("/r", [f])))
            press(&s, .char("i"))
            let lines = rows(&s, 10...11)
            try expectEqual(lines[0], "          │  Mode: -rw-r--r--  UID: 501    GID: 20                   │")
            try expect(lines[1].hasPrefix("          │  Last modified: 1970-01-01 "), lines[1])
            try expectEqual(InfoText.leftAligned(7), "7     ")
        }
        t("info follows the browser cursor, closes on /.. and on i/q, passes other keys on") {
            var s = session()
            press(&s, .char("i"), .down)
            guard case .info(let box) = s.mode else { return try expect(false, "info closed") }
            try expectEqual(box.entry.name, "a.bin")
            press(&s, .char("q"))
            try expectEqual(s.mode, .browser)
            press(&s, .up, .enter, .down, .char("i"), .up)
            try expectEqual(s.mode, .browser)                       // cursor on /..
            press(&s, .down, .char("i"), .char("n"))
            guard case .info = s.mode else { return try expect(false, "n closed the info box") }
            try expectEqual(s.browser.options.sortCol, .name)
            press(&s, .left)                                        // tab key on a non-link: browser goes up
            try expectEqual(s.mode, .browser)
            try expectEqual(s.browser.path, "/tmp/demo")
        }
    }

    static func quitAndMessage(_ t: TestRunner) {
        t("quit closes at once, or asks with --confirm-quit") {
            var s = session()
            try expectEqual(press(&s, .char("q")), [.close])
            var c = session { $0.confirmQuit = true }
            try expectEqual(press(&c, .char("q")), [])
            try expectEqual(rows(&c, 10...13), [
                "                             ┌── Confirm quit ────┐",
                "                             │                    │",
                "                             │ Really quit? (y/N) │",
                "                             └────────────────────┘",
            ])
            try expectEqual(press(&c, .char("n")), [])
            try expectEqual(c.mode, .browser)
            try expectEqual(press(&c, .char("q"), .char("Y")), [.close])
        }
        t("message box shows on disabled keys and any key closes it") {
            var s = session { $0.canRefresh = false }
            press(&s, .char("r"))
            try expectEqual(s.message, ["Directory refresh feature disabled."])
            try expectEqual(rows(&s, 9...14), [
                "          ┌── Message ───────────────────────────────────────────────┐",
                "          │                                                          │",
                "          │ Directory refresh feature disabled.                      │",
                "          │                                                          │",
                "          │                                Press any key to continue │",
                "          └──────────────────────────────────────────────────────────┘",
            ])
            press(&s, .char("q"))
            try expectEqual(s.message, nil)
            try expectEqual(s.mode, .browser)                       // q was swallowed
        }
    }

    static func routing(_ t: TestRunner) {
        t("side effects come back as Effects") {
            var s = session()
            try expectEqual(press(&s, .char("b")), [.shell("/tmp/demo")])
            let root = s.browser.dir
            try expectEqual(press(&s, .char("r")), [.refresh(root)])
            try expectEqual(s.mode, .scanning(ScanScreen()))
            s.scanFinished(.failure(ScanError.cancelled), path: "/tmp/demo")
            press(&s, .char("x"))                                   // leaves the scan error box
            try expectEqual(s.mode, .browser)
            let big = s.browser.selected!
            try expectEqual(press(&s, .char("d"), .char("h"), .enter), [.delete(big, next: s.browser.items[1])])
            try expectEqual(s.mode, .deleting("/big"))
            s.deleteFinished(big, next: s.browser.items[1])
            s.show(message: ["x"])
            try expectEqual(press(&s, .char("q")), [])
            try expectEqual(s.message, nil)
        }
    }
}

extension SessionTests {
    static func mouseAndMenus(_ t: TestRunner) {
        t("mouse: click selects, double click enters, wheel moves; ignored under overlays") {
            var s = session(BrowserTests.demo())
            try expectEqual(Session.listingIndex(row: 1, rows: 24, top: 0), nil)
            try expectEqual(Session.listingIndex(row: 23, rows: 24, top: 0), nil)
            try expectEqual(Session.listingIndex(row: 5, rows: 24, top: 2), 5)
            s.click(row: 4, rows: 24, double: false)
            try expectEqual(s.browser.selected?.name, "empty")
            s.click(row: 9, rows: 24, double: false)                 // below the last item
            try expectEqual(s.browser.selected?.name, "empty")
            s.scroll(lines: 2, rows: 24)
            try expectEqual(s.browser.selected?.name, "big")
            s.scroll(lines: -1, rows: 24)
            try expectEqual(s.browser.selected?.name, "a.bin")
            s.click(row: 2, rows: 24, double: true)
            try expectEqual(s.browser.path, "/tmp/demo/big")
            try expectEqual(s.browser.views["/tmp/demo"]?.selected, "big")
            s.showHelp()
            s.click(row: 3, rows: 24, double: false)
            s.scroll(lines: -1, rows: 24)
            try expectEqual(s.browser.selected, nil)                 // still the parent row
            s.showHelp()
            try expectEqual(s.mode, .help(HelpOverlay()))
        }
        t("Copy Path and Export availability") {
            var s = session(BrowserTests.demo())
            try expectEqual(s.selectedPath, "/tmp/demo/big")
            try expect(s.exportable === s.browser.root)
            _ = s.handle(.char("i"), rows: 24)
            try expectEqual(s.selectedPath, nil)
            try expect(s.exportable != nil)
            _ = s.handle(.char("q"), rows: 24)
            _ = s.handle(.enter, rows: 24)
            try expectEqual(s.selectedPath, nil)                     // the parent row
            s.show(message: ["x"])
            try expect(!s.isBrowsing)
            let scanning = Session.scanning("/x", options: Options())
            try expect(scanning.exportable == nil)
        }
    }
}
