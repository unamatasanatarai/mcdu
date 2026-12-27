import Foundation

// The character grid every screen is rendered into, ncdu's drawing primitives, and the
// ClassicCommander colour themes (SPEC.md §9.1, §9.3, §9.4).

/// ncdu's 17 styles plus mcdu's `border` (box-drawing glyphs of boxes).
enum Style: CaseIterable {
    case `default`, bold, boldHd, boxTitle, hd, sel, num, numHd, numSel, key, keyHd, dir, dirSel, flag, flagSel
    case graph, graphSel, border
}

/// The background a foreground role is drawn on (ncdu's `Bg`).
enum Bg {
    case `default`, hd, sel

    private static let hdStyles: [Style: Style] = [.default: .hd, .key: .keyHd, .num: .numHd]
    private static let selStyles: [Style: Style] = [
        .default: .sel, .num: .numSel, .dir: .dirSel, .flag: .flagSel, .graph: .graphSel,
    ]

    /// The style for `role` on this background (roles ncdu never combines stay as they are).
    func style(_ role: Style) -> Style {
        switch self {
        case .default: return role
        case .hd: return Self.hdStyles[role] ?? role
        case .sel: return Self.selStyles[role] ?? role
        }
    }
}

/// A key press, as GridView translates it (SPEC.md §12.4).
enum Key: Hashable {
    case up, down, left, right, enter, backspace, escape, pageUp, pageDown, home, end
    case char(Character)
}

struct Cell: Equatable {
    /// One grapheme cluster; "" for the right half of a wide character.
    var text = " "
    var style = Style.default
    /// The left half of a two-column character.
    var wide = false
}

struct Screen: Equatable {
    let rows: Int
    let cols: Int
    private(set) var cells: [Cell]
    private(set) var row = 0
    private(set) var col = 0
    private(set) var current = Style.default

    init(rows: Int, cols: Int) {
        self.rows = max(0, rows)
        self.cols = max(0, cols)
        cells = Array(repeating: Cell(), count: self.rows * self.cols)
    }

    subscript(r: Int, c: Int) -> Cell { cells[r * cols + c] }

    /// Plain text of every row, trailing spaces kept (what golden tests compare).
    var lines: [String] {
        (0..<rows).map { r in cells[r * cols..<(r + 1) * cols].map(\.text).joined() }
    }

    /// Like curses' wmove: a position outside the screen is refused and the cursor stays put
    /// (ncdu's boxes that don't fit rely on this).
    mutating func move(_ r: Int, _ c: Int) {
        guard inside(r, c) else { return }
        row = r
        col = c
    }

    mutating func style(_ s: Style) { current = s }

    mutating func style(_ bg: Bg, _ role: Style) { current = bg.style(role) }

    /// Writes `s` at the cursor with curses' line semantics (see `put`).
    mutating func addstr(_ s: String) {
        for ch in s where !put(ch) { return }
    }

    mutating func addch(_ ch: Character) { put(ch) }

    /// Writes one character like curses' waddch; false when the rest of the current string is lost.
    /// A character that does not fit on its row continues at column 0 of the next row. The bottom
    /// row cannot wrap: once a character fills its last cell the cursor stays there and the rest
    /// of that call is dropped, so every later call overwrites the last cell with its first
    /// character. ncdu's screens show both effects in narrow windows.
    @discardableResult
    private mutating func put(_ ch: Character) -> Bool {
        let width = Format.width(String(ch))
        guard width > 0 else { return true }
        wrapIfNeeded(width)
        if inside(row, col) && col + width <= cols { write(ch, width) }
        guard row == rows - 1 && col + width >= cols else {
            col += width
            return true
        }
        col = cols - 1
        return false
    }

    private mutating func wrapIfNeeded(_ width: Int) {
        guard col + width > cols && row < rows - 1 else { return }
        row += 1
        col = 0
    }

    private mutating func write(_ ch: Character, _ width: Int) {
        set(row, col, Cell(text: String(ch), style: current, wide: width > 1))
        if width > 1 { set(row, col + 1, Cell(text: "", style: current, wide: false)) }
    }

    private func inside(_ r: Int, _ c: Int) -> Bool { r >= 0 && r < rows && c >= 0 && c < cols }

    /// Copies `other` into the top-left corner (the ncdu screen above the window's button bar).
    mutating func paste(_ other: Screen) {
        for r in 0..<min(rows, other.rows) {
            for c in 0..<min(cols, other.cols) { set(r, c, other[r, c]) }
        }
    }

    private mutating func set(_ r: Int, _ c: Int, _ cell: Cell) {
        if inside(r, c) { cells[r * cols + c] = cell }
    }

    /// `n` copies of the one-column `ch` from the cursor, clipped at the edge; like curses, the
    /// cursor does not move.
    mutating func hline(_ ch: Character, _ n: Int) {
        for c in col..<max(col, min(cols, col + n)) { set(row, c, Cell(text: String(ch), style: current, wide: false)) }
    }

    /// ncdu's addsize: the number in `num`, the unit in `default`, on `bg`.
    mutating func addsize(_ bg: Bg, _ v: UInt64, si: Bool) {
        let size = Format.size(v, si: si)
        style(bg, .num)
        addstr(size.number)
        style(bg, .default)
        addstr(size.unit)
    }

    /// ncdu's addnum: the number with thousands separators in `num`, then back to `default`.
    mutating func addnum(_ bg: Bg, _ v: UInt64, separator: String = Format.groupingSeparator) {
        style(bg, .num)
        addstr(Format.number(v, separator: separator))
        style(bg, .default)
    }

    /// A bordered box centred on the screen (ncdu's Box.create); returns its position.
    @discardableResult
    mutating func box(_ height: Int, _ width: Int, title: String) -> Box {
        let b = Box.centred(height, width, rows: rows, cols: cols)
        style(.default)
        guard width >= 6 && height >= 3 else { return b }
        for i in 0..<height { boxRow(b, i, height, width) }
        move(b.row, b.col + 3)
        style(.boxTitle)
        addstr(" " + title + " ")
        style(.default)
        return b
    }

    private static let boxGlyphs: [(left: Character, fill: Character, right: Character)] = [
        ("┌", "─", "┐"), ("│", " ", "│"), ("└", "─", "┘"),
    ]

    private mutating func boxRow(_ b: Box, _ i: Int, _ height: Int, _ width: Int) {
        let g = Self.boxGlyphs[i == 0 ? 0 : (i == height - 1 ? 2 : 1)]
        move(b.row + i, b.col)
        style(.border)
        addch(g.left)
        style(g.fill == " " ? .default : .border)
        hline(g.fill, width - 2)
        move(b.row + i, b.col + width - 1)
        style(.border)
        addch(g.right)
        style(.default)
    }

    /// ncdu's Box.tab: "<num>:<label>" on the box's top border, highlighted when selected.
    mutating func tab(_ b: Box, col: Int, selected: Bool, num: Int, label: String) {
        let bg: Bg = selected ? .hd : .default
        move(b.row, b.col + col)
        style(bg, .key)
        addstr(String(num))
        style(bg, .default)
        addstr(":" + label)
        style(.default)
    }
}

/// Where a box was drawn; positions inside it are relative to its top-left corner.
struct Box: Equatable {
    let row: Int
    let col: Int

    func move(_ screen: inout Screen, _ r: Int, _ c: Int) { screen.move(row + r, col + c) }

    /// Where Screen.box puts a box of this size.
    static func centred(_ height: Int, _ width: Int, rows: Int, cols: Int) -> Box {
        Box(row: max(0, rows / 2 - height / 2), col: max(0, cols / 2 - width / 2))
    }

    /// Screen cell (row, col) relative to the box, or nil when it lies outside it.
    func cell(_ r: Int, _ c: Int, height: Int, width: Int) -> (r: Int, c: Int)? {
        let rel = (r: r - row, c: c - col)
        return (0..<height).contains(rel.r) && (0..<width).contains(rel.c) ? rel : nil
    }

    /// The key of the `<num>:<label>` tab drawn on the top border at box column (r, c), if any.
    static func tabKey(_ tabs: [(col: Int, num: Int, label: String)], _ r: Int, _ c: Int) -> Key? {
        guard r == 0, let tab = tabs.first(where: { (c - $0.col) >= 0 && c - $0.col < $0.label.count + 2 }) else { return nil }
        return .char(Character(String(tab.num)))
    }
}

// MARK: Colours

/// An sRGB colour, ported from ClassicCommander's RGBColor (luminance, contrast, readable).
struct RGBColor: Equatable, Hashable {
    var red: UInt8
    var green: UInt8
    var blue: UInt8

    init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// 0xRRGGBB.
    init(_ hex: UInt32) {
        self.init(red: UInt8(hex >> 16 & 0xFF), green: UInt8(hex >> 8 & 0xFF), blue: UInt8(hex & 0xFF))
    }

    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }

    /// WCAG relative luminance, 0 (black) … 1 (white).
    var luminance: Double {
        0.2126 * Self.channel(red) + 0.7152 * Self.channel(green) + 0.0722 * Self.channel(blue)
    }

    private static func channel(_ v: UInt8) -> Double {
        let c = Double(v) / 255
        return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// Darkened (on light backgrounds) or lightened (on dark ones) in 5 % steps until the contrast
    /// against `background` reaches `minimum`.
    func readable(on background: RGBColor, minimum: Double = 3) -> RGBColor {
        let target: Double = background.luminance > 0.5 ? 0 : 255
        var step = 0.0
        var color = self
        while color.contrast(with: background) < minimum && step < 1 {
            step += 0.05
            color = mixed(toward: target, step)
        }
        return color
    }

    private func mixed(toward target: Double, _ step: Double) -> RGBColor {
        func mix(_ v: UInt8) -> UInt8 { UInt8((Double(v) * (1 - step) + target * step).rounded()) }
        return RGBColor(red: mix(red), green: mix(green), blue: mix(blue))
    }

    /// WCAG contrast ratio, 1 … 21.
    func contrast(with other: RGBColor) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The ClassicCommander theme slots mcdu uses.
struct Palette: Equatable {
    var text: RGBColor
    var directoryText: RGBColor
    var background: RGBColor
    var cursorBackground: RGBColor
    var cursorText: RGBColor
    var chrome: RGBColor
    var chromeText: RGBColor
    var lines: RGBColor
    var markText: RGBColor
    var markOnCursorText: RGBColor
    var accent: RGBColor

    /// The header's key labels: the accent made readable on the chrome.
    var accentOnChrome: RGBColor { accent.readable(on: chrome) }

    /// Light window appearance when the chrome is light (ClassicCommander's rule).
    var isLight: Bool { chrome.luminance > 0.4 }

    static func preset(_ theme: ColorTheme) -> Palette {
        switch theme {
        case .classicBlueCyan: return classicBlueCyan
        case .classicBlue: return classicBlue
        case .totalCommander: return totalCommander
        case .darkMode: return darkMode
        }
    }

    static let classicBlueCyan = Palette(
        text: RGBColor(0xFFFFFF), directoryText: RGBColor(0xFFFFFF), background: RGBColor(0x0000A8),
        cursorBackground: RGBColor(0x00A8A8), cursorText: RGBColor(0x000000), chrome: RGBColor(0xF4F4F4),
        chromeText: RGBColor(0x000000), lines: RGBColor(0xE5E5E5), markText: RGBColor(0xFFFF55),
        markOnCursorText: RGBColor(0xFFFF55), accent: RGBColor(0x0A63E0))

    /// classic-blue has no explicit markOnCursorText: like ClassicCommander, it is derived.
    static let classicBlue = Palette(
        text: RGBColor(0xFFFFFF), directoryText: RGBColor(0xFFFFFF), background: RGBColor(0x0000A8),
        cursorBackground: RGBColor(0xFFFFFF), cursorText: RGBColor(0x000000), chrome: RGBColor(0xF4F4F4),
        chromeText: RGBColor(0x000000), lines: RGBColor(0x9E9E9E), markText: RGBColor(0xFFFF55),
        markOnCursorText: RGBColor(0xFFFF55).readable(on: RGBColor(0xFFFFFF)), accent: RGBColor(0x0A63E0))

    static let totalCommander = Palette(
        text: RGBColor(0x000000), directoryText: RGBColor(0x000000), background: RGBColor(0xFFFFFF),
        cursorBackground: RGBColor(0xD6D7DC), cursorText: RGBColor(0x071C95), chrome: RGBColor(0xF4F4F4),
        chromeText: RGBColor(0x000000), lines: RGBColor(0xAAABBC), markText: RGBColor(0xFF0000),
        markOnCursorText: RGBColor(0xFF0000), accent: RGBColor(0x0A63E0))

    static let darkMode = Palette(
        text: RGBColor(0xE6E6E6), directoryText: RGBColor(0x8CC4FF), background: RGBColor(0x1C1C1E),
        cursorBackground: RGBColor(0x0A63E0), cursorText: RGBColor(0xFFFFFF), chrome: RGBColor(0x242426),
        chromeText: RGBColor(0xE0E0E0), lines: RGBColor(0x3C3C40), markText: RGBColor(0xFFC94D),
        markOnCursorText: RGBColor(0xFFF0B0), accent: RGBColor(0x0A63E0))
}

/// How one style is drawn.
struct StyleColors: Equatable {
    let fg: RGBColor
    let bg: RGBColor
    let bold: Bool
}

enum Theme {
    typealias Slot = KeyPath<Palette, RGBColor>

    /// SPEC.md §9.4: ncdu style → (foreground slot, background slot, bold).
    static let mapping: [Style: (fg: Slot, bg: Slot, bold: Bool)] = [
        .default: (\.text, \.background, false),
        .bold: (\.text, \.background, true),
        .boxTitle: (\.text, \.background, true),
        .border: (\.lines, \.background, false),
        .hd: (\.chromeText, \.chrome, false),
        .boldHd: (\.chromeText, \.chrome, true),
        .numHd: (\.chromeText, \.chrome, true),
        .keyHd: (\.accentOnChrome, \.chrome, true),
        .sel: (\.cursorText, \.cursorBackground, true),
        .numSel: (\.cursorText, \.cursorBackground, true),
        .dirSel: (\.cursorText, \.cursorBackground, true),
        .graphSel: (\.cursorText, \.cursorBackground, false),
        .flagSel: (\.markOnCursorText, \.cursorBackground, false),
        .num: (\.text, \.background, true),
        .key: (\.markText, \.background, true),
        .dir: (\.directoryText, \.background, true),
        .flag: (\.markText, \.background, false),
        .graph: (\.lines, \.background, false),
    ]

    /// Every style's colours for `palette`.
    static func resolve(_ palette: Palette) -> [Style: StyleColors] {
        mapping.mapValues { StyleColors(fg: palette[keyPath: $0.fg], bg: palette[keyPath: $0.bg], bold: $0.bold) }
    }
}
