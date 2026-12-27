import Darwin
import Foundation

enum BrowserTests {
    /// SPEC §10.3's demo tree: /tmp/demo { big/ { x.bin 4096 blocks }, a.bin 2048 blocks, empty/ }.
    static func demo() -> Node {
        tree(dirNode("/tmp/demo", [
            dirNode("big", [fileNode("x.bin", blocks: 4096)]),
            fileNode("a.bin", blocks: 2048),
            dirNode("empty"),
        ]))
    }

    /// `text` padded with spaces (or cut) to `cols` characters.
    static func line(_ text: String, _ cols: Int) -> String {
        String((text + String(repeating: " ", count: max(0, cols))).prefix(cols))
    }

    static func header(_ cols: Int) -> String {
        line("mcdu \(AppConfig.version) ~ Use the arrow keys to navigate, press ? for help", cols)
    }

    static func render(_ b: inout Browser, rows: Int, cols: Int) -> Screen {
        b.scroll(rows: rows)
        return b.render(rows: rows, cols: cols, separator: ",")
    }

    static func run(_ t: TestRunner) {
        goldens(t)
        listing(t)
        sorting(t)
        keys(t)
        columns(t)
    }

    static func goldens(_ t: TestRunner) {
        t("golden 1: SPEC §10.3 demo screen, 80×24") {
            var b = Browser(root: demo(), options: Options())
            let s = render(&b, rows: 24, cols: 80)
            var expected = [
                header(80),
                line("--- /tmp/demo " + String(repeating: "-", count: 66), 80),
                line("    2.0 MiB [###########] /big", 80),
                line("    1.0 MiB [#####      ]  a.bin", 80),
                line("e   0.0   B [           ] /empty", 80),
            ]
            expected += Array(repeating: line("", 80), count: 18)
            expected.append(line("*Total disk usage:   3.0 MiB   Apparent size:   3.0 MiB   Items: 4", 80))
            try expectEqual(s.lines, expected)
            // Styles: header hd with ? in key_hd, selected row sel (number num_sel, name dir_sel),
            // graph in graph, flag `e` in flag, footer label bold_hd.
            try expectEqual(s[0, 0].style, .hd)
            try expectEqual(s[0, Array(expected[0]).firstIndex(of: "?")!].style, .keyHd)
            try expectEqual(s[1, 4].style, .dir)
            try expectEqual(s[2, 0].style, .sel)
            try expectEqual(s[2, 4].style, .numSel)
            try expectEqual(s[2, 8].style, .sel)
            try expectEqual(s[2, 13].style, .graphSel)
            try expectEqual(s[2, 27].style, .dirSel)
            try expectEqual(s[3, 13].style, .graph)
            try expectEqual(s[3, 27].style, .default)
            try expectEqual(s[4, 0].style, .flag)
            try expectEqual(s[23, 0].style, .hd)
            try expectEqual(s[23, 1].style, .boldHd)
            try expectEqual(s[23, 22].style, .numHd)
        }
        t("golden 2: percent + graph (half-block) + item counts, cursor on a.bin") {
            // Columns: flag 0–1, size 2–11 (c=12). Graph needs c+20 ≤ 80: bar = 11, width
            // 3 + 11 + 6 + 1 = 21 → `[` 12, percent 13–17, `%` 18, space 19, bar 20–30, `]` 31 (c=33).
            // Items: c+10 ≤ 80 → 33–39 (c=40); name at 40.
            // Percent of the dir's 6144 blocks: big (4096·1000+3072)/6144 = 667 → " 66.7";
            // a.bin (2048·1000+3072)/6144 = 333 → " 33.3"; empty 0 → "  0.0".
            // Half-block bar, per = 4096/11 = 372: big 11 × █; a.bin 5 × █, then num 188 →
            // frac 188·8/372 = 4 → ▌, then spaces. Items: big 1 → "     1", empty 0 → "     0",
            // a.bin is not a dir → blank.
            var o = Options()
            o.showPercent = true
            o.showItems = true
            o.graphStyle = .half
            var b = Browser(root: demo(), options: o)
            _ = b.handle(.down, rows: 24)
            let s = render(&b, rows: 24, cols: 80)
            try expectEqual(Array(s.lines[2...4]), [
                line("    2.0 MiB [ 66.7% ███████████]      1 /big", 80),
                line("    1.0 MiB [ 33.3% █████▌     ]         a.bin", 80),
                line("e   0.0   B [  0.0%            ]      0 /empty", 80),
            ])
            try expectEqual(s[3, 0].style, .sel)
            try expectEqual(s[2, 13].style, .num)
            try expectEqual(s[2, 18].style, .default)
            try expectEqual(s[2, 38].style, .num)
        }
        t("golden 3: inside big at 60×10 — parent row, readonly tag, narrow footer") {
            // bar = max(60/7, 10) = 10; graph width 13 → `[` 12, `]` 23, name at 25.
            // x.bin: max 4096, per 409; 4096 − 409k ≥ 409 for k ≤ 9 → 10 × #.
            // The parent row is selected (no saved view): blank size and graph, `/..` at 25.
            var o = Options()
            o.canDelete = false
            var b = Browser(root: demo(), options: o)
            _ = b.handle(.enter, rows: 10)
            let s = render(&b, rows: 10, cols: 60)
            var expected = [
                String(header(60).prefix(50)) + "[readonly]",
                line("--- /tmp/demo/big " + String(repeating: "-", count: 42), 60),
                line(String(repeating: " ", count: 25) + "/..", 60),
                line("    2.0 MiB [##########]  x.bin", 60),
            ]
            expected += Array(repeating: line("", 60), count: 5)
            // The footer is 66 wide: as in ncdu (curses), the bottom row keeps the first character
            // of each write past the edge: "   Items: " loses all but "I", then addnum's "1" lands.
            expected.append("*Total disk usage:   2.0 MiB   Apparent size:   2.0 MiB   I1")
            try expectEqual(s.lines, expected)
            try expectEqual(s[2, 25].style, .dirSel)
            try expectEqual(s[2, 0].style, .sel)
        }
        t("golden 4: apparent sizes in the footer and the size column") {
            var b = Browser(root: demo(), options: Options())
            _ = b.handle(.char("a"), rows: 24)
            let s = render(&b, rows: 24, cols: 80)
            try expectEqual(s.lines[23], line(" Total disk usage:   3.0 MiB  *Apparent size:   3.0 MiB   Items: 4", 80))
            try expectEqual(s[23, 1].style, .hd)
            try expectEqual(s[23, 29].style, .boldHd)
            try expectEqual(s.lines[2], line("    2.0 MiB [###########] /big", 80))
        }
        t("imported tag and a long path shortened to cols − 5") {
            let root = tree(dirNode("/a/very/long/path/name/that/does/not/fit", [fileNode("f", blocks: 1)]))
            var b = Browser(root: root, options: Options(), imported: true)
            let s = render(&b, rows: 5, cols: 30)
            try expect(s.lines[0].hasSuffix("[imported]"))
            try expectEqual(s.lines[1], "--- /a/very/lon...oes/not/fit ")
        }
    }

    static func listing(_ t: TestRunner) {
        t("hidden entries are filtered but still count for the bar maximum") {
            let root = tree(dirNode("/r", [
                fileNode(".dot", blocks: 100), fileNode("backup~", blocks: 1), Node(name: "p", etype: .pattern),
                Node(name: "o", etype: .otherfs), Node(name: "k", etype: .kernfs), fileNode("shown", blocks: 10),
            ]))
            var o = Options()
            o.showHidden = false
            var b = Browser(root: root, options: o)
            try expectEqual(b.items.map { $0?.name }, ["shown"])
            try expectEqual(b.maxBlocks, 100)
            _ = b.handle(.char("e"), rows: 10)
            try expectEqual(b.items.count, 6)
            try expect(Browser.isShown(Node(name: ".x", etype: .reg), showHidden: true))
        }
        t("an empty dir has maximum 1 and no shared column") {
            let b = Browser(root: tree(dirNode("/r")), options: Options())
            try expectEqual(b.items.count, 0)
            try expect(b.maxBlocks == 1 && b.maxSize == 1 && !b.hasShared && b.selected == nil)
            let s = b.render(rows: 4, cols: 40, separator: ",")
            try expectEqual(s.lines[3], "*Total disk usage:   0.0   B   Apparent0")
        }
        t("views: the cursor returns to the dir you came from and remembers names") {
            var o = Options()
            o.sortCol = .name
            o.sortOrder = .asc
            var b = Browser(root: demo(), options: o)
            try expectEqual(b.items.map { $0?.name }, ["a.bin", "big", "empty"])
            _ = b.handle(.down, rows: 24)
            _ = b.handle(.right, rows: 24)
            try expectEqual(b.path, "/tmp/demo/big")
            try expectEqual(b.items.map { $0?.name }, [nil, "x.bin"])
            _ = b.handle(.down, rows: 24)
            _ = b.handle(.backspace, rows: 24)
            try expectEqual(b.selected?.name, "big")
            _ = b.handle(.char("l"), rows: 24)
            try expectEqual(b.selected?.name, "x.bin")
            _ = b.handle(.up, rows: 24)
            _ = b.handle(.enter, rows: 24)
            try expectEqual(b.path, "/tmp/demo")
            _ = b.handle(.char("h"), rows: 24)
            try expectEqual(b.path, "/tmp/demo")
            _ = b.handle(.char("s"), rows: 24)
            try expectEqual(b.selected?.name, "big")
            try expectEqual(b.items.map { $0?.name }, ["big", "a.bin", "empty"])
            _ = b.handle(.down, rows: 24)
            _ = b.handle(.enter, rows: 24)
            try expectEqual(b.path, "/tmp/demo")
        }
        t("cursor movement, paging and scrolling") {
            let root = dirNode("/r")
            for i in 0..<30 { root.add(fileNode(String(format: "f%02d", i), blocks: UInt64(100 - i))) }
            var b = Browser(root: tree(root), options: Options())
            _ = b.handle(.pageDown, rows: 10)
            try expectEqual(b.cursor, 7)
            _ = b.handle(.end, rows: 10)
            try expectEqual(b.cursor, 29)
            _ = b.handle(.char("j"), rows: 10)
            try expectEqual(b.cursor, 29)
            b.scroll(rows: 10)
            try expectEqual(b.top, 23)
            let s = b.render(rows: 10, cols: 40, separator: ",")
            try expect(s.lines[8].contains("f29") && s.lines[2].contains("f23"))
            _ = b.handle(.pageUp, rows: 10)
            _ = b.handle(.char("k"), rows: 10)
            try expectEqual(b.cursor, 21)
            b.scroll(rows: 10)
            try expectEqual(b.top, 21)
            _ = b.handle(.home, rows: 10)
            try expectEqual(b.cursor, 0)
            _ = b.handle(.pageUp, rows: 10)
            try expectEqual(b.cursor, 0)
            try expect(b.select(b.items[4]) && b.cursor == 4)
            try expect(!b.select(Node(name: "x", etype: .reg)))
        }
    }

    static func sorting(_ t: TestRunner) {
        func names(_ o: Options, _ nodes: [Node]) -> [String] {
            Browser(root: tree(dirNode("/r", nodes)), options: o).items.map { $0!.name }
        }
        t("sort columns, ties and order like ncdu") {
            var o = Options()
            let files = { [fileNode("b", blocks: 2, size: 10), fileNode("a", blocks: 2, size: 20), fileNode("c", blocks: 9, size: 1)] }
            try expectEqual(names(o, files()), ["c", "a", "b"])
            o.sortCol = .size
            try expectEqual(names(o, files()), ["a", "b", "c"])
            o.sortOrder = .asc
            try expectEqual(names(o, files()), ["c", "b", "a"])
            o.sortCol = .name
            try expectEqual(names(o, files()), ["a", "b", "c"])
            o.sortOrder = .desc
            try expectEqual(names(o, files()), ["c", "b", "a"])
            o.sortCol = .items
            let withDirs = { [dirNode("d1", [fileNode("x", blocks: 1)]), dirNode("d2", [fileNode("x", blocks: 1), fileNode("y", blocks: 1)]),
                              fileNode("f", blocks: 50)] }
            try expectEqual(names(o, withDirs()), ["d2", "d1", "f"])
            o.sortDirsFirst = true
            o.sortCol = .blocks
            try expectEqual(names(o, withDirs()), ["d2", "d1", "f"])
            o.sortDirsFirst = false
            try expectEqual(names(o, withDirs()), ["f", "d2", "d1"])
        }
        t("mtime sort puts entries with extended data first") {
            var o = Options()
            o.sortCol = .mtime
            o.sortOrder = .asc
            let make = { () -> [Node] in
                let a = fileNode("a", blocks: 1); a.ext = Ext(mtime: 5)
                let b = fileNode("b", blocks: 1); b.ext = Ext(mtime: 3)
                let c = fileNode("c", blocks: 1)
                let d = dirNode("d", [fileNode("in", blocks: 1)]); d.ext = Ext(mtime: 1)
                d.children[0].ext = Ext(mtime: 9)
                return [c, a, d, b]
            }
            try expectEqual(names(o, make()), ["b", "a", "d", "c"])
            o.sortOrder = .desc
            try expectEqual(names(o, make()), ["d", "a", "b", "c"])
        }
        t("natural vs bytewise names, and stable order for natural ties") {
            var o = Options()
            o.sortCol = .name
            o.sortOrder = .asc
            let make = { [fileNode("x10", blocks: 1), fileNode("x9", blocks: 1), fileNode("X1", blocks: 1)] }
            try expectEqual(names(o, make()), ["X1", "x9", "x10"])
            o.sortNatural = false
            try expectEqual(names(o, make()), ["X1", "x10", "x9"])
            o.sortNatural = true
            try expectEqual(names(o, [fileNode("a 1", blocks: 1), fileNode("a1", blocks: 1)]), ["a 1", "a1"])
            try expectEqual(names(o, [fileNode("a1", blocks: 1), fileNode("a 1", blocks: 1)]), ["a1", "a 1"])
            try expectEqual(Browser.intLess(1, 1, .asc), nil)
        }
        t("sort keys toggle and 'a' moves a size sort between blocks and size") {
            var b = Browser(root: demo(), options: Options())
            _ = b.handle(.char("s"), rows: 24)
            try expect(b.options.sortCol == .blocks && b.options.sortOrder == .asc)
            _ = b.handle(.char("n"), rows: 24)
            try expect(b.options.sortCol == .name && b.options.sortOrder == .asc)
            _ = b.handle(.char("n"), rows: 24)
            try expectEqual(b.options.sortOrder, .desc)
            _ = b.handle(.char("C"), rows: 24)
            try expect(b.options.sortCol == .items && b.options.sortOrder == .desc)
            _ = b.handle(.char("M"), rows: 24)
            try expectEqual(b.options.sortCol, .items)
            _ = b.handle(.char("t"), rows: 24)
            try expect(b.options.sortDirsFirst)
            _ = b.handle(.char("a"), rows: 24)
            try expect(!b.options.showBlocks && b.options.sortCol == .items)
            _ = b.handle(.char("s"), rows: 24)
            try expectEqual(b.options.sortCol, .size)
            _ = b.handle(.char("a"), rows: 24)
            try expectEqual(b.options.sortCol, .blocks)
            _ = b.handle(.char("a"), rows: 24)
            try expectEqual(b.options.sortCol, .size)
            b.options.extended = true
            _ = b.handle(.char("M"), rows: 24)
            try expect(b.options.sortCol == .mtime && b.options.sortOrder == .desc)
        }
    }

    static func keys(_ t: TestRunner) {
        t("commands for the session") {
            var b = Browser(root: demo(), options: Options())
            try expectEqual(b.handle(.char("q"), rows: 24), .quit)
            try expectEqual(b.handle(.char("?"), rows: 24), .help)
            try expectEqual(b.handle(.char("i"), rows: 24), .info(b.items[0]!))
            try expectEqual(b.handle(.char("r"), rows: 24), .refresh)
            try expectEqual(b.handle(.char("b"), rows: 24), .shell)
            try expectEqual(b.handle(.char("d"), rows: 24), .delete(b.items[0]!, next: b.items[1]))
            _ = b.handle(.end, rows: 24)
            try expectEqual(b.handle(.char("d"), rows: 24), .delete(b.items[2]!, next: b.items[1]))
            _ = b.handle(.home, rows: 24)
            _ = b.handle(.enter, rows: 24)
            try expectEqual(b.handle(.char("i"), rows: 24), nil)
            try expectEqual(b.handle(.char("d"), rows: 24), nil)
            try expectEqual(b.handle(.char("x"), rows: 24), nil)
            let single = Browser(root: tree(dirNode("/r", [fileNode("f", blocks: 1)])), options: Options())
            try expectEqual(single.nextAfterDelete(), nil)
        }
        t("disabled features give ncdu's messages") {
            var imported = Browser(root: demo(), options: Options(), imported: true)
            try expectEqual(imported.handle(.char("r"), rows: 24),
                            .message(["Refresh feature disabled.", "Re-run with --enable-refresh to enable this option."]))
            try expectEqual(imported.handle(.char("b"), rows: 24),
                            .message(["Shell feature disabled.", "Re-run with --enable-shell to enable this option."]))
            try expectEqual(imported.handle(.char("d"), rows: 24),
                            .message(["File deletion is disabled.", "Re-run with --enable-delete to enable this option."]))
            var o = Options()
            o.canDelete = false
            o.canRefresh = false
            var local = Browser(root: demo(), options: o)
            try expectEqual(local.handle(.char("r"), rows: 24), .message(["Directory refresh feature disabled."]))
            try expectEqual(local.handle(.char("d"), rows: 24), .message(["File deletion is disabled."]))
            var empty = Browser(root: tree(dirNode("/e")), options: o)
            try expectEqual(empty.handle(.char("d"), rows: 24), nil)
            o.canDelete = true
            var enabled = Browser(root: demo(), options: o, imported: true)
            try expect(enabled.canDelete && !enabled.canShell)
            try expectEqual(enabled.handle(.char("d"), rows: 24), .delete(enabled.items[0]!, next: enabled.items[1]))
        }
        t("display toggles") {
            var b = Browser(root: demo(), options: Options())
            let cycle: [(Bool, Bool)] = [(false, true), (true, true), (false, false), (true, false)]
            for (graph, percent) in cycle {
                _ = b.handle(.char("g"), rows: 24)
                try expect(b.options.showGraph == graph && b.options.showPercent == percent)
            }
            _ = b.handle(.char("u"), rows: 24)
            try expectEqual(b.options.showShared, .unique)
            _ = b.handle(.char("u"), rows: 24)
            try expectEqual(b.options.showShared, .off)
            _ = b.handle(.char("u"), rows: 24)
            try expectEqual(b.options.showShared, .shared)
            _ = b.handle(.char("c"), rows: 24)
            try expect(b.options.showItems)
            _ = b.handle(.char("m"), rows: 24)
            try expect(!b.options.showMtime)
            b.options.extended = true
            _ = b.handle(.char("m"), rows: 24)
            try expect(b.options.showMtime)
        }
    }

    static func columns(_ t: TestRunner) {
        t("shared and unique columns") {
            // d1 and d2 each hold one link of the same inode (100 blocks): both share it.
            // Size column: 10 + 2 + 10 = 22 wide → graph `[` at 24.
            let root = tree(dirNode("/r", [
                dirNode("d1", [linkNode("a", ino: 7, nlink: 2, blocks: 100)]),
                dirNode("d2", [linkNode("b", ino: 7, nlink: 2, blocks: 100)]),
                fileNode("f", blocks: 8),
            ]))
            var o = Options()
            o.sortCol = .name
            o.sortOrder = .asc
            var b = Browser(root: root, options: o)
            try expect(b.hasShared)
            var s = render(&b, rows: 6, cols: 80)
            try expectEqual(String(s.lines[2].prefix(37)), "   50.0 KiB S  50.0 KiB [###########]")
            try expectEqual(String(s.lines[4].prefix(25)), "    4.0 KiB             [")
            try expectEqual(s[2, 13].style, .flagSel)
            _ = b.handle(.char("u"), rows: 6)
            s = render(&b, rows: 6, cols: 80)
            // d1's unique part is 0, and like ncdu nothing is written for 0.
            try expectEqual(String(s.lines[2].prefix(25)), "   50.0 KiB             [")
            try expectEqual(String(s.lines[4].prefix(23)), "    4.0 KiB U   4.0 KiB")
            _ = b.handle(.char("u"), rows: 6)
            s = render(&b, rows: 6, cols: 80)
            try expectEqual(String(s.lines[2].prefix(14)), "   50.0 KiB [#")
            o.si = true
            o.showBlocks = false
            var si = Browser(root: root, options: o)
            s = render(&si, rows: 6, cols: 80)
            try expectEqual(String(s.lines[2].prefix(21)), "   51.2 kB S  51.2 kB")
        }
        t("graph and items need room; narrow screens drop them") {
            var o = Options()
            o.showItems = true
            var b = Browser(root: demo(), options: o)
            // 30 cols: graph needs 12+20 ≤ 30 → no; items need 12+10 ≤ 30 → yes (12–18); name at 19.
            let s = render(&b, rows: 5, cols: 30)
            try expectEqual(s.lines[2], line("    2.0 MiB      1 /big", 30))
            // 21 cols: no items either (12+10 > 21); the name is shortened to 21−12−1 = 8.
            var longName = Browser(root: tree(dirNode("/r", [fileNode("abcdefghijklmnop", blocks: 1)])), options: o)
            try expectEqual(render(&longName, rows: 4, cols: 21).lines[2], line("  512.0   B  ab...nop", 21))
        }
        t("item counts with ncdu's styles") {
            let cases: [(UInt64, String)] = [(5, "     5"), (1234, " 1,234"), (12345, "12,345"), (123456, "123.5k"),
                                             (12_345_678, " 12.3M"), (999_950_000, "  > 1G")]
            for (n, text) in cases {
                var s = Screen(rows: 1, cols: 10)
                RowDrawer.itemCount(&s, n, .default, ",")
                try expectEqual(s.lines[0], line(text, 10), "\(n)")
            }
            var big = Screen(rows: 1, cols: 10)
            RowDrawer.itemCount(&big, 999_950_000, .sel, ",")
            try expect(big[0, 2].style == .sel && big[0, 4].style == .numSel && big[0, 5].style == .sel)
            var k = Screen(rows: 1, cols: 10)
            k.style(.num)  // the row sets num before the count, as ncdu does
            RowDrawer.itemCount(&k, 123456, .default, ",")
            try expect(k[0, 1].style == .num && k[0, 5].style == .default)
            var small = Screen(rows: 1, cols: 10)
            small.style(.num)
            RowDrawer.itemCount(&small, 5, .default, ",")
            try expectEqual(small.current, .num)
        }
        t("mtime column with -e") {
            setenv("TZ", "UTC", 1)
            tzset()
            defer { unsetenv("TZ"); tzset() }
            let f = fileNode("f", blocks: 1)
            f.ext = Ext(mtime: 86400)
            let g = fileNode("g", blocks: 1)
            let root = dirNode("/r", [f, g])
            root.ext = Ext(mtime: 0)
            var o = Options()
            o.extended = true
            o.showMtime = true
            o.sortCol = .name
            o.sortOrder = .asc
            var b = Browser(root: tree(root), options: o)
            // Graph `[` 12 … `]` 24 (c=26); mtime needs 26+37 ≤ 80: written at c+1 = 27, 25 wide (c=53);
            // name at 53.
            var s = render(&b, rows: 5, cols: 80)
            try expectEqual(s.lines[2], line("  512.0   B [###########]  1970-01-02 00:00:00 +0000  f", 80))
            try expectEqual(s.lines[3], line("  512.0   B [###########]                   no mtime  g", 80))
            try expectEqual(s[2, 27].style, .numSel)
            let sub = dirNode("sub", [f])
            let top = dirNode("/t", [sub])
            top.ext = Ext(mtime: 0)
            sub.ext = Ext(mtime: 1)
            var nested = Browser(root: tree(top), options: o)
            _ = nested.handle(.enter, rows: 5)
            s = render(&nested, rows: 5, cols: 80)
            try expect(s.lines[2].contains("1970-01-02 00:00:00 +0000 /.."), s.lines[2])
        }
        t("bar fractions") {
            try expectEqual(RowDrawer.barFractions(value: 2048, max: 4096, bar: 11), [8, 8, 8, 8, 8, 4, 0, 0, 0, 0, 0])
            try expectEqual(RowDrawer.barFractions(value: 1, max: 1, bar: 10), Array(repeating: 8, count: 10))
            try expectEqual(RowDrawer.barFractions(value: 0, max: 1, bar: 10), Array(repeating: 0, count: 10))
            try expectEqual(RowDrawer.barFractions(value: .max, max: .max, bar: 10), Array(repeating: 8, count: 10))
        }
        t("eighth-block graph and names with control characters") {
            var o = Options()
            o.graphStyle = .eighth
            let root = tree(dirNode("/r", [fileNode("big", blocks: 80), fileNode("a\tb", blocks: 13)]))
            var b = Browser(root: root, options: o)
            let s = render(&b, rows: 5, cols: 80)
            // max 80 blocks, bar 11, per 7: 13 → cell 0 frac 8, cell 1 num 6 → frac 6 (▊).
            try expectEqual(String(s.lines[3].prefix(33)), "    6.5 KiB [█▊         ]  a\\x09b")
        }
    }
}
