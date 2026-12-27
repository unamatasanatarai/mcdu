import Foundation

enum ScreenTests {
    static func run(_ t: TestRunner) {
        writing(t)
        boxes(t)
        themes(t)
    }

    static func writing(_ t: TestRunner) {
        t("a new screen is blank and lines keep trailing spaces") {
            let s = Screen(rows: 2, cols: 3)
            try expectEqual(s.lines, ["   ", "   "])
            try expectEqual(s[1, 2], Cell())
            try expectEqual(Screen(rows: -1, cols: 5).lines, [])
        }
        t("addstr writes with the current style and wraps like curses") {
            var s = Screen(rows: 3, cols: 5)
            s.move(0, 3)
            s.style(.num)
            s.addstr("abc")
            try expectEqual(s.lines, ["   ab", "c    ", "     "])
            try expectEqual(s[1, 0].style, .num)
            try expectEqual(s.col, 1)
            // Like curses, moves outside the screen are refused: the text lands at the cursor.
            s.move(5, 0)
            s.addstr("x")
            s.move(-1, 0)
            s.addch("y")
            try expectEqual(s.lines, ["   ab", "cxy  ", "     "])
        }
        t("the bottom row cannot wrap: each call puts its first overflowing character in the last cell") {
            var s = Screen(rows: 2, cols: 6)
            s.move(1, 0)
            s.addstr("Items:")
            try expectEqual(s.lines[1], "Items:")
            s.addstr(" 34")
            try expectEqual(s.lines[1], "Items ")
            s.addnum(.default, 34, separator: ",")
            try expectEqual(s.lines[1], "Items3")
            try expectEqual(s.col, 5)
            s.move(0, 4)
            s.addstr("wrap")
            try expectEqual(s.lines, ["    wr", "apems3"])
        }
        t("wide characters take two cells; zero-width ones are skipped") {
            var s = Screen(rows: 1, cols: 5)
            s.addstr("\u{301}Ａe\u{301}Ｃ")
            try expectEqual(s.lines, ["Ａe\u{301}Ｃ"])
            try expect(s[0, 0].wide && s[0, 1].text.isEmpty && !s[0, 2].wide)
            var edge = Screen(rows: 1, cols: 3)
            edge.move(0, 2)
            edge.addstr("Ｗ")
            try expectEqual(edge.lines, ["   "])
            try expectEqual(edge.col, 2)  // a one-row screen is the bottom row: the cursor sticks
        }
        t("hline does not move the cursor") {
            var s = Screen(rows: 1, cols: 6)
            s.move(0, 1)
            s.hline("-", 3)
            s.addstr("x")
            try expectEqual(s.lines, [" x--  "])
            s.hline("=", -2)
            try expectEqual(s.lines, [" x--  "])
        }
        t("addsize and addnum style the number and the rest like ncdu") {
            var s = Screen(rows: 1, cols: 30)
            s.addsize(.sel, 1024, si: false)
            s.addnum(.hd, 1234567, separator: ".")
            try expectEqual(s.lines, ["  1.0 KiB1.234.567            "])
            try expectEqual(s[0, 0].style, .numSel)
            try expectEqual(s[0, 5].style, .sel)
            try expectEqual(s[0, 9].style, .numHd)
            try expectEqual(s.current, .hd)
            var si = Screen(rows: 1, cols: 10)
            si.addsize(.default, 1050, si: true)
            try expectEqual(si.lines, ["  1.1 kB  "])
        }
        t("Bg maps roles like ncdu and leaves other roles alone") {
            let hd: [Style: Style] = [.default: .hd, .key: .keyHd, .num: .numHd]
            let sel: [Style: Style] = [.default: .sel, .num: .numSel, .dir: .dirSel, .flag: .flagSel, .graph: .graphSel]
            for role in Style.allCases {
                try expectEqual(Bg.default.style(role), role)
                try expectEqual(Bg.hd.style(role), hd[role] ?? role)
                try expectEqual(Bg.sel.style(role), sel[role] ?? role)
            }
        }
    }

    static func boxes(_ t: TestRunner) {
        t("box golden: centred, borders, title at column 3") {
            var s = Screen(rows: 10, cols: 30)
            let b = s.box(5, 20, title: "Hi")
            try expectEqual(b, Box(row: 3, col: 5))
            let expected = [
                String(repeating: " ", count: 30), String(repeating: " ", count: 30), String(repeating: " ", count: 30),
                "     ┌── Hi ────────────┐     ",
                "     │                  │     ",
                "     │                  │     ",
                "     │                  │     ",
                "     └──────────────────┘     ",
                String(repeating: " ", count: 30), String(repeating: " ", count: 30),
            ]
            try expectEqual(s.lines, expected)
            try expectEqual(s[3, 5].style, .border)
            try expectEqual(s[3, 6].style, .border)
            try expectEqual(s[3, 8].style, .boxTitle)
            try expectEqual(s[4, 10].style, .default)
            try expectEqual(s[7, 24].style, .border)
            try expectEqual(s.current, .default)
        }
        t("box fills over existing text, small boxes draw nothing, big ones clamp") {
            var s = Screen(rows: 5, cols: 10)
            s.addstr("xxxxxxxxxx")
            s.move(2, 0)
            s.addstr("yyyyyyyyyy")
            s.box(3, 6, title: "")
            try expectEqual(s.lines[1], "  ┌──  ┐  ")
            try expectEqual(s.lines[2], "yy│    │yy")
            var tiny = Screen(rows: 5, cols: 10)
            try expectEqual(tiny.box(2, 10, title: "t"), Box(row: 1, col: 0))
            try expectEqual(tiny.box(3, 5, title: "t"), Box(row: 1, col: 3))
            try expectEqual(tiny.lines, Screen(rows: 5, cols: 10).lines)
            var big = Screen(rows: 4, cols: 8)
            try expectEqual(big.box(10, 20, title: "x"), Box(row: 0, col: 0))
            // The right corner's move (column 19) is refused, so ┐ lands after ┌, as in curses.
            try expectEqual(big.lines[0], "┌┐─ x ──")
        }
        t("tabs and moving inside a box") {
            var s = Screen(rows: 6, cols: 30)
            let b = s.box(6, 30, title: "Item info")
            s.tab(b, col: 18, selected: true, num: 1, label: "Info")
            s.tab(b, col: 25, selected: false, num: 2, label: "L")
            try expectEqual(s.lines[0], "┌── Item info ────1:Info─2:L─┐")
            try expectEqual(s[0, 18].style, .keyHd)
            try expectEqual(s[0, 19].style, .hd)
            try expectEqual(s[0, 25].style, .key)
            try expectEqual(s[0, 26].style, .default)
            b.move(&s, 2, 3)
            s.addstr("x")
            try expectEqual(s[2, 3].text, "x")
        }
    }

    static func themes(_ t: TestRunner) {
        t("readable, luminance and contrast match ClassicCommander") {
            try expectEqual(RGBColor(0xFFFFFF).luminance, 1)
            try expectEqual(RGBColor(0x000000).luminance, 0)
            try expectEqual(RGBColor(0x000000).contrast(with: RGBColor(0xFFFFFF)), 21)
            try expectEqual(RGBColor(0x0A63E0).readable(on: RGBColor(0xF4F4F4)), RGBColor(0x0A63E0))
            let derived = RGBColor(0xFFFF55).readable(on: RGBColor(0xFFFFFF))
            try expect(derived.contrast(with: RGBColor(0xFFFFFF)) >= 3)
            try expect(RGBColor(derived.red, derived.green, derived.blue) != RGBColor(0xFFFF55))
            try expectEqual(Palette.classicBlue.markOnCursorText, derived)
            let lightened = RGBColor(0x101010).readable(on: RGBColor(0x000000), minimum: 5)
            try expect(lightened.red > 0x10 && lightened.contrast(with: RGBColor(0x000000)) >= 5)
            try expectEqual(RGBColor(0x808080).readable(on: RGBColor(0x808080), minimum: 30), RGBColor(0xFFFFFF))
            try expectEqual(RGBColor(0x0A63E0).hex, "#0A63E0")
        }
        t("resolved default theme (SPEC §9.4 golden)") {
            let c = Theme.resolve(.classicBlueCyan)
            try expectEqual(Set(c.keys), Set(Style.allCases))
            func check(_ s: Style, _ fg: UInt32, _ bg: UInt32, _ bold: Bool) throws {
                try expectEqual(c[s], StyleColors(fg: RGBColor(fg), bg: RGBColor(bg), bold: bold), "\(s)")
            }
            try check(.default, 0xFFFFFF, 0x0000A8, false)
            try check(.hd, 0x000000, 0xF4F4F4, false)
            try check(.keyHd, 0x0A63E0, 0xF4F4F4, true)
            try check(.sel, 0x000000, 0x00A8A8, true)
            try check(.flagSel, 0xFFFF55, 0x00A8A8, false)
            try check(.dir, 0xFFFFFF, 0x0000A8, true)
            try check(.key, 0xFFFF55, 0x0000A8, true)
            try check(.flag, 0xFFFF55, 0x0000A8, false)
            try check(.graph, 0xE5E5E5, 0x0000A8, false)
            try check(.border, 0xE5E5E5, 0x0000A8, false)
            try check(.boxTitle, 0xFFFFFF, 0x0000A8, true)
        }
        t("presets and appearance") {
            try expectEqual(Palette.preset(.classicBlueCyan), .classicBlueCyan)
            try expectEqual(Palette.preset(.classicBlue), .classicBlue)
            try expectEqual(Palette.preset(.totalCommander), .totalCommander)
            try expectEqual(Palette.preset(.darkMode), .darkMode)
            try expectEqual(ColorTheme.allCases.map { Palette.preset($0).isLight }, [true, true, true, false])
            try expectEqual(Theme.resolve(.darkMode)[.dirSel]?.bg, RGBColor(0x0A63E0))
            try expectEqual(Theme.resolve(.totalCommander)[.default]?.fg, RGBColor(0x000000))
        }
    }
}

extension RGBColor {
    init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { self.init(red: r, green: g, blue: b) }
}
