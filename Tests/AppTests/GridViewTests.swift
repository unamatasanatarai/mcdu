import AppKit

enum GridViewTests {
    static func view(rows: Int, cols: Int) -> GridView {
        let v = GridView(frame: .zero)
        v.setFrameSize(v.size(rows: rows, cols: cols))
        return v
    }

    /// The colour in the middle of cell (r, c) of a snapshot.
    static func pixel(_ rep: NSBitmapImageRep, _ v: GridView, _ r: Int, _ c: Int) -> RGBColor? {
        let scale = CGFloat(rep.pixelsWide) / v.bounds.width
        let x = Int((CGFloat(c) + 0.5) * v.cellSize.width * scale)
        let y = Int((CGFloat(r) + 0.5) * v.cellSize.height * scale)
        guard x < rep.pixelsWide, y < rep.pixelsHigh else { return nil }
        var p = [Int](repeating: 0, count: 4)
        rep.getPixel(&p, atX: x, y: y)
        return RGBColor(UInt8(p[0]), UInt8(p[1]), UInt8(p[2]))
    }

    static func close(_ a: RGBColor?, _ b: RGBColor) -> Bool {
        guard let a = a else { return false }
        return abs(Int(a.red) - Int(b.red)) <= 3 && abs(Int(a.green) - Int(b.green)) <= 3 && abs(Int(a.blue) - Int(b.blue)) <= 3
    }

    static func run(_ t: TestRunner) {
        geometry(t)
        drawing(t)
        keys(t)
    }

    static func geometry(_ t: TestRunner) {
        t("cell size comes from the font; grid from the view size") {
            let v = view(rows: 30, cols: 100)
            try expect(v.cellSize.width > 4 && v.cellSize.height > v.cellSize.width)
            try expectEqual(v.cellSize, GridView.cellSize(for: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)))
            try expect(v.grid == (30, 100))
            try expect(GridView.grid(for: NSSize(width: 25, height: 33), cell: NSSize(width: 8, height: 16)) == (2, 3))
            try expect(GridView.grid(for: NSSize(width: -5, height: 0), cell: NSSize(width: 8, height: 16)) == (0, 0))
        }
        t("font size clamps to 9–28 and resizes the cells") {
            let v = view(rows: 10, cols: 10)
            let small = v.cellSize
            v.fontSize = 40
            try expectEqual(v.fontSize, 28)
            try expect(v.cellSize.width > small.width)
            v.fontSize = 2
            try expectEqual(v.fontSize, 9)
        }
        t("onResize fires only when the grid changes") {
            let v = GridView(frame: .zero)
            var calls: [String] = []
            v.onResize = { calls.append("\($0)x\($1)") }
            v.setFrameSize(v.size(rows: 5, cols: 20))
            v.setFrameSize(NSSize(width: v.bounds.width + 1, height: v.bounds.height))
            v.fontSize = 26
            try expectEqual(calls.count, 2)
            try expectEqual(calls[0], "5x20")
        }
    }

    static func drawing(_ t: TestRunner) {
        t("runs merge ASCII of one style and isolate other glyphs") {
            var s = Screen(rows: 1, cols: 12)
            s.addstr("ab")
            s.style(.sel)
            s.addstr("cd│Ｗe")
            let runs = GridView.runs(s.cells[0..<12])
            try expectEqual(runs, [
                GridView.Run(col: 0, width: 2, text: "ab", style: .default),
                GridView.Run(col: 2, width: 2, text: "cd", style: .sel),
                GridView.Run(col: 4, width: 1, text: "│", style: .sel),
                GridView.Run(col: 5, width: 2, text: "Ｗ", style: .sel),
                GridView.Run(col: 7, width: 1, text: "e", style: .sel),
                GridView.Run(col: 8, width: 4, text: "    ", style: .default),
            ])
        }
        t("drawing paints each style's background (off-screen snapshot)") {
            let v = view(rows: 3, cols: 10)
            var s = Screen(rows: 3, cols: 10)
            s.move(1, 2)
            s.style(.sel)
            s.addstr("  ")
            s.move(2, 0)
            s.style(.hd)
            s.addstr(" ")
            v.screen = s
            let rep = try v.snapshot().unwrap()
            try expect(close(pixel(rep, v, 0, 0), RGBColor(0x0000A8)), "\(String(describing: pixel(rep, v, 0, 0)))")
            try expect(close(pixel(rep, v, 1, 2), RGBColor(0x00A8A8)))
            try expect(close(pixel(rep, v, 2, 0), RGBColor(0xF4F4F4)))
            v.palette = .darkMode
            let dark = try v.snapshot().unwrap()
            try expect(close(pixel(dark, v, 0, 0), RGBColor(0x1C1C1E)))
            try expectEqual(v.colors[.sel]?.bg, RGBColor(0x0A63E0))
        }
        t("box lines join across cells without gaps at three font sizes") {
            for size: CGFloat in [10, 13, 24] {
                let v = view(rows: 5, cols: 12)
                v.fontSize = size
                v.setFrameSize(v.size(rows: 5, cols: 12))
                var s = Screen(rows: 5, cols: 12)
                s.box(5, 12, title: "")
                v.screen = s
                let rep = try v.snapshot().unwrap()
                func raw(_ x: Int, _ y: Int) -> RGBColor {
                    var p = [Int](repeating: 0, count: 4)
                    rep.getPixel(&p, atX: x, y: y)
                    return RGBColor(UInt8(p[0]), UInt8(p[1]), UInt8(p[2]))
                }
                let lines = RGBColor(0xE5E5E5)
                let vertical = GridView.lineRects(GridView.lineGlyphs["│"]!, in: v.cellRect(row: 1, col: 0, width: 1), thickness: v.lineThickness)[0]
                let top = GridView.lineRects(GridView.lineGlyphs["─"]!, in: v.cellRect(row: 0, col: 1, width: 1), thickness: v.lineThickness)[0]
                // The left border is unbroken from the top line down to the bottom line.
                for y in Int(top.minY)..<Int(v.cellRect(row: 4, col: 0, width: 1).midY) {
                    try expectEqual(raw(Int(vertical.minX), y), lines, "left border at y=\(y), \(size) pt")
                }
                // The top border is unbroken from the left line to the right line, except for the
                // two title spaces (columns 3–4) that every box has.
                let title = v.cellRect(row: 0, col: 3, width: 2)
                for x in Int(vertical.minX)..<Int(v.cellRect(row: 0, col: 11, width: 1).midX)
                    where !(Int(title.minX)..<Int(title.maxX)).contains(x) {
                    try expectEqual(raw(x, Int(top.minY)), lines, "top border at x=\(x), \(size) pt")
                }
                try expectEqual(raw(Int(v.cellRect(row: 2, col: 5, width: 1).midX), Int(v.cellRect(row: 2, col: 5, width: 1).midY)),
                                RGBColor(0x0000A8), "inside at \(size) pt")
            }
        }
        t("line and block glyph geometry") {
            let rect = NSRect(x: 10, y: 20, width: 9, height: 16)
            try expectEqual(GridView.lineRects(GridView.lineGlyphs["┌"]!, in: rect, thickness: 1),
                            [NSRect(x: 14, y: 28, width: 5, height: 1), NSRect(x: 14, y: 28, width: 1, height: 8)])
            try expectEqual(GridView.lineRects(GridView.lineGlyphs["┼"]!, in: rect, thickness: 2),
                            [NSRect(x: 10, y: 27, width: 9, height: 2), NSRect(x: 14, y: 20, width: 2, height: 16)])
            try expectEqual(GridView.lineRects(GridView.Sides(left: false, right: false, up: false, down: false), in: rect, thickness: 1), [])
            try expectEqual(GridView.blockGlyphs.count, 8)
            try expectEqual(GridView.backgroundRuns(Screen(rows: 1, cols: 3).cells[0..<3]),
                            [GridView.Run(col: 0, width: 3, text: "", style: .default)])
        }
        t("block glyphs and centred wide glyphs draw without errors") {
            let v = view(rows: 1, cols: 6)
            var s = Screen(rows: 1, cols: 6)
            s.style(.graph)
            s.addstr("█▌Ｗ")
            v.screen = s
            let rep = try v.snapshot().unwrap()
            try expectEqual(pixel(rep, v, 0, 0), RGBColor(0xE5E5E5))
        }
        t("mouse: rows from y, scroll lines with carry") {
            let cell = NSSize(width: 8, height: 16)
            try expectEqual(GridView.row(at: 0, cell: cell), 0)
            try expectEqual(GridView.row(at: 31.9, cell: cell), 1)
            try expectEqual(GridView.row(at: 32, cell: cell), 2)
            var carry: CGFloat = 0
            try expectEqual(GridView.scrollLines(3, precise: false, cellHeight: 16, carry: &carry), 3)
            try expectEqual(GridView.scrollLines(10, precise: true, cellHeight: 16, carry: &carry), 0)
            try expectEqual(GridView.scrollLines(10, precise: true, cellHeight: 16, carry: &carry), 1)
            try expectEqual(carry, 0.25)
            try expectEqual(GridView.scrollLines(-1.5, precise: false, cellHeight: 16, carry: &carry), -1)
        }
    }

    static func keys(_ t: TestRunner) {
        t("key translation") {
            let codes: [(UInt16, Key)] = [(126, .up), (125, .down), (123, .left), (124, .right), (36, .enter), (76, .enter),
                                          (51, .backspace), (53, .escape), (116, .pageUp), (121, .pageDown), (115, .home), (119, .end)]
            for (code, key) in codes {
                try expectEqual(GridView.translate(keyCode: code, characters: "x", modifiers: []), key)
            }
            try expectEqual(GridView.translate(keyCode: 0, characters: "a", modifiers: [.shift]), .char("a"))
            try expectEqual(GridView.translate(keyCode: 0, characters: "", modifiers: []), nil)
            try expectEqual(GridView.translate(keyCode: 0, characters: nil, modifiers: []), nil)
            for mod: NSEvent.ModifierFlags in [.command, .control, .option] {
                try expectEqual(GridView.translate(keyCode: 126, characters: "a", modifiers: mod), nil)
            }
        }
        t("keyDown delivers translated keys") {
            let v = view(rows: 2, cols: 2)
            var got: [Key] = []
            v.onKey = { got.append($0) }
            let event = try NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                             context: nil, characters: "?", charactersIgnoringModifiers: "?", isARepeat: false,
                                             keyCode: 44).unwrap()
            v.keyDown(with: event)
            try expectEqual(got, [.char("?")])
            try expect(v.acceptsFirstResponder && v.isFlipped && v.isOpaque)
        }
    }
}
