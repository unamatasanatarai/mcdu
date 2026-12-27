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
        additions(t)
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
            _ = s.click(row: 4, col: 20, rows: 24, cols: 80, double: false)
            try expectEqual(s.browser.selected?.name, "empty")
            _ = s.click(row: 9, col: 20, rows: 24, cols: 80, double: false)                 // below the last item
            try expectEqual(s.browser.selected?.name, "empty")
            s.scroll(lines: 2, rows: 24)
            try expectEqual(s.browser.selected?.name, "big")
            s.scroll(lines: -1, rows: 24)
            try expectEqual(s.browser.selected?.name, "a.bin")
            _ = s.click(row: 2, col: 20, rows: 24, cols: 80, double: true)
            try expectEqual(s.browser.path, "/tmp/demo/big")
            try expectEqual(s.browser.views["/tmp/demo"]?.selected, "big")
            s.showHelp()
            _ = s.click(row: 8, col: 20, rows: 24, cols: 80, double: false)  // inside the help box
            s.scroll(lines: -1, rows: 24)
            try expectEqual(s.mode, .help(HelpOverlay()))
            _ = s.click(row: 3, col: 20, rows: 24, cols: 80, double: false)  // outside: closes, selects nothing
            try expectEqual(s.mode, .browser)
            try expectEqual(s.browser.selected, nil)                 // still the parent row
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

extension SessionTests {
    static func additions(_ t: TestRunner) {
        t("button bar: buttons, styles and the disk line (80 columns)") {
            try expectEqual(ButtonBar.spans.map { $0.columns }, [0..<7, 8..<17, 18..<28])
            try expectEqual(ButtonBar.key(atColumn: 3), .char("i"))
            try expectEqual(ButtonBar.key(atColumn: 7), nil)
            try expectEqual(ButtonBar.key(atColumn: 27), .char("r"))
            let disk = DiskSpace(total: 500 << 30, free: 150 << 30)
            try expectEqual(disk.used, 350 << 30)
            try expectEqual(disk.percentUsed, 70)
            var wide = Screen(rows: 1, cols: 100)
            ButtonBar.render(&wide, disk: disk, si: false)
            try expectEqual(wide.lines[0], "i Info  d Delete  r Refresh" + String(repeating: " ", count: 10)
                                + "Disk size: 500.0 GiB   Used: 350.0 GiB (70%)   Free: 150.0 GiB ")
            try expectEqual(wide.lines[0].count, 100)                // ends one column before the edge
            var s = Screen(rows: 2, cols: 80)
            ButtonBar.render(&s, disk: disk, si: false)               // too narrow for the full line
            try expectEqual(s.lines[1], "i Info  d Delete  r Refresh" + String(repeating: " ", count: 13)
                                + "Used: 350.0 GiB (70%)   Free: 150.0 GiB ")
            try expectEqual(DiskSpace(total: 1_000_000_000, free: 400_000_000).text(si: true),
                            "Disk size: 1.0 GB   Used: 600.0 MB (60%)   Free: 400.0 MB")
            try expectEqual([s[1, 0].style, s[1, 1].style, s[1, 7].style, s[1, 8].style, s[1, 40].style, s[1, 79].style],
                            [.keyHd, .sel, .hd, .keyHd, .hd, .hd])
            var narrow = Screen(rows: 1, cols: 60)
            ButtonBar.render(&narrow, disk: disk, si: false)
            try expect(!narrow.lines[0].contains("Used"))             // neither form fits
            try expectEqual(DiskSpace(total: 0, free: 5).percentUsed, 0)
            try expectEqual(DiskSpace(total: 4, free: 5).used, 0)
            try expect(DiskSpace.of("/") != nil)
            try expect(DiskSpace.of("/nonexistent-mcdu-path") == nil)
        }
        t("with the bar the ncdu screen keeps rows − 1, and bar clicks act like keys") {
            var s = session(BrowserTests.demo())
            s.bar = true
            s.disk = DiskSpace(total: 100 << 30, free: 25 << 30)
            let lines = s.render(rows: 24, cols: 80, separator: ",").lines
            try expect(lines[22].hasPrefix("*Total disk usage:"), lines[22])
            try expect(lines[23].hasPrefix("i Info  d Delete  r Refresh"))
            try expect(lines[23].contains("(75%)"))
            try expectEqual(s.contentRows(24), 23)
            try expectEqual(s.click(row: 23, col: 2, rows: 24, cols: 80, double: false), nil)
            guard case .info = s.mode else { return try expect(false, "Info button") }
            try expectEqual(s.click(row: 23, col: 20, rows: 24, cols: 80, double: false), nil)   // ignored under the box
            _ = s.handle(.escape, rows: 24)
            try expectEqual(s.mode, .browser)
            try expectEqual(s.click(row: 23, col: 20, rows: 24, cols: 80, double: false), .refresh(s.browser.dir))
            s.scanFinished(.success(BrowserTests.demo()), path: "/tmp/demo")
            try expectEqual(s.click(row: 23, col: 7, rows: 24, cols: 80, double: false), nil)    // the gap
            _ = s.click(row: 23, col: 10, rows: 24, cols: 80, double: false)
            guard case .confirmDelete = s.mode else { return try expect(false, "Delete button") }
            _ = s.handle(.escape, rows: 24)
            try expectEqual(s.mode, .browser)
            _ = s.handle(.end, rows: 24)
            try expectEqual(s.browser.selected?.name, "empty")
        }
        t("Esc closes the info box and the delete boxes; the error box treats it as abort") {
            var s = session(BrowserTests.demo()) { $0.confirmDelete = false }
            _ = s.handle(.char("i"), rows: 24)
            _ = s.handle(.escape, rows: 24)
            try expectEqual(s.mode, .browser)
            _ = s.handle(.char("d"), rows: 24)
            s.showDeleteError(path: "/big", code: EACCES)
            _ = s.handle(.right, rows: 24)
            try expectEqual(s.handle(.escape, rows: 24), .deleteDecision(.abort))
        }
        t("the About tab shows both links; a URL is found under the click") {
            var s = session()
            _ = s.handle(.char("?"), rows: 24)
            _ = s.handle(.char("3"), rows: 24)
            let lines = s.render(rows: 24, cols: 80, separator: ",").lines.map {
                $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            }
            try expectEqual(lines[15], "          │               https://dev.yorhel.nl/ncdu                 │")
            try expectEqual(lines[16], "          │         https://github.com/unamatasanatarai/mcdu         │")
            try expectEqual(HelpOverlay.link(in: lines[16], at: 30), "https://github.com/unamatasanatarai/mcdu")
            try expectEqual(HelpOverlay.link(in: lines[16], at: 5), nil)
            try expectEqual(HelpOverlay.link(in: lines[14], at: 25), nil)
            try expectEqual(HelpOverlay.link(in: "x", at: 9), nil)
        }
        t("clicks on boxes at 80×24 with the bar: tabs, y/N, buttons, inside and outside") {
            var s = session(BrowserTests.demo()) { $0.confirmQuit = true }
            s.bar = true                                              // boxes centre in 23 rows
            func click(_ r: Int, _ c: Int) -> Effect? { s.click(row: r, col: c, rows: 24, cols: 80, double: false) }
            _ = s.handle(.char("?"), rows: 24)                        // help box at row 4, column 10
            _ = click(4, 10 + 39)                                     // "2:Format"
            try expectEqual(s.mode, .help(HelpOverlay(tab: .format)))
            _ = click(4, 10 + 38)                                     // the border between tabs
            _ = click(10, 30)                                         // inside, nothing there
            try expectEqual(s.mode, .help(HelpOverlay(tab: .format)))
            _ = click(1, 1)
            try expectEqual(s.mode, .browser)
            _ = s.handle(.char("q"), rows: 24)                        // quit box at row 9, column 29
            try expectEqual(click(11, 29 + 18), nil)                  // N
            try expectEqual(s.mode, .browser)
            _ = s.handle(.char("q"), rows: 24)
            _ = click(11, 29 + 17)                                    // the slash
            guard case .quit = s.mode else { return try expect(false, "quit box stays") }
            _ = click(0, 0)
            try expectEqual(s.mode, .browser)
            _ = s.handle(.char("q"), rows: 24)
            try expectEqual(click(11, 29 + 16), .close)               // y
            let big = s.browser.selected!
            _ = s.handle(.char("d"), rows: 24)                        // confirm box at row 8, column 10
            _ = click(12, 10 + 30)                                    // between "no" and "don't ask"
            guard case .confirmDelete(let c) = s.mode else { return try expect(false, "confirm stays") }
            try expectEqual(c.buttons.selected, 1)
            _ = click(20, 5)                                          // outside: cancel
            try expectEqual(s.mode, .browser)
            _ = s.handle(.char("d"), rows: 24)
            _ = click(12, 10 + 26)                                    // "no"
            try expectEqual(s.mode, .browser)
            _ = s.handle(.char("d"), rows: 24)
            try expectEqual(click(12, 10 + 15), .delete(big, next: s.browser.items[1]))   // "yes"
            s.showDeleteError(path: "/big", code: EACCES)
            try expectEqual(click(0, 0), nil)                         // outside: nothing
            try expectEqual(click(12, 10 + 40), .deleteDecision(.ignoreAll))
            s.showDeleteError(path: "/big", code: EACCES)
            try expectEqual(click(12, 10 + 23), .deleteDecision(.ignore))
            try expectEqual(click(12, 10 + 23), nil)                  // the deleting screen ignores clicks
            s.deleteFinished(big, next: nil)
            s.show(message: ["x"])
            _ = click(12, 40)
            try expectEqual(s.message, nil)
        }
        t("clicks on the info box's Info/Links tabs (link entries only)") {
            var s = session(BrowserTests.demo())
            _ = s.handle(.char("i"), rows: 24)
            guard case .info(let info) = s.mode else { return try expect(false, "info") }
            try expectEqual(info.tabKey(0, InfoOverlay.width - 9), nil)          // not a link entry
            let link = Node(name: "l", etype: .link)
            let linked = InfoOverlay(entry: link, root: s.browser.root)
            try expectEqual(linked.tabKey(0, InfoOverlay.width - 19), .char("1"))
            try expectEqual(linked.tabKey(0, InfoOverlay.width - 4), .char("2"))   // last cell of "2:Links"
            try expectEqual(linked.tabKey(1, InfoOverlay.width - 4), nil)
            try expectEqual(linked.tabKey(0, InfoOverlay.width - 3), nil)
            _ = s.click(row: 0, col: 0, rows: 24, cols: 80, double: false)       // outside: closes
            try expectEqual(s.mode, .browser)
        }
        t("Screen.paste copies into the top-left corner") {
            var small = Screen(rows: 1, cols: 3)
            small.addstr("abc")
            var big = Screen(rows: 2, cols: 2)
            big.paste(small)
            try expectEqual(big.lines, ["ab", "  "])
        }
    }
}
