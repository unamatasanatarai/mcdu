import AppKit

/// Draws a `Screen` as a grid of monospaced cells and turns key presses into `Key`s (SPEC.md §12.2,
/// §12.4).
final class GridView: NSView {
    static let fontSizeRange: ClosedRange<CGFloat> = 9...28
    static let defaultFontSize: CGFloat = 13

    var screen = Screen(rows: 0, cols: 0) {
        didSet { needsDisplay = true }
    }

    var palette = Palette.classicBlueCyan {
        didSet { applyPalette() }
    }

    var fontSize = GridView.defaultFontSize {
        didSet {
            fontSize = min(max(fontSize, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
            applyFont()
        }
    }

    /// Called with every translated key press.
    var onKey: ((Key) -> Void)?
    /// Called when the number of rows or columns changes.
    var onResize: ((Int, Int) -> Void)?
    /// Called with the clicked row and column and whether it was a double click.
    var onClick: ((Int, Int, Bool) -> Void)?
    /// Called with whole lines of scroll-wheel movement (positive = up).
    var onScroll: ((Int) -> Void)?
    private var scrollCarry: CGFloat = 0

    private(set) var cellSize = NSSize(width: 8, height: 16)
    private(set) var colors = Theme.resolve(.classicBlueCyan)
    private var regularFont = NSFont.monospacedSystemFont(ofSize: GridView.defaultFontSize, weight: .regular)
    private var boldFont = NSFont.monospacedSystemFont(ofSize: GridView.defaultFontSize, weight: .bold)
    private var lastGrid = (rows: -1, cols: -1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        applyFont()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    // MARK: Geometry

    /// Cell width = advance of "M"; height = ceil(ascent + descent + leading).
    static func cellSize(for font: NSFont) -> NSSize {
        let width = ("M" as NSString).size(withAttributes: [.font: font]).width
        return NSSize(width: width, height: ceil(font.ascender - font.descender + font.leading))
    }

    static func grid(for size: NSSize, cell: NSSize) -> (rows: Int, cols: Int) {
        (max(0, Int(size.height / cell.height)), max(0, Int(size.width / cell.width)))
    }

    /// The view size that holds exactly `rows` × `cols` cells.
    func size(rows: Int, cols: Int) -> NSSize {
        NSSize(width: CGFloat(cols) * cellSize.width, height: CGFloat(rows) * cellSize.height)
    }

    var grid: (rows: Int, cols: Int) { Self.grid(for: bounds.size, cell: cellSize) }

    private func applyFont() {
        regularFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        boldFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        cellSize = Self.cellSize(for: regularFont)
        notifyResize()
        needsDisplay = true
    }

    private func applyPalette() {
        colors = Theme.resolve(palette)
        window?.appearance = NSAppearance(named: palette.isLight ? .aqua : .darkAqua)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        notifyResize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyPalette()
    }

    private func notifyResize() {
        let g = grid
        guard g != lastGrid else { return }
        lastGrid = g
        onResize?(g.rows, g.cols)
    }

    // MARK: Drawing

    /// A stretch of one row: either cells of one style or a single non-ASCII glyph.
    struct Run: Equatable {
        let col: Int
        let width: Int
        let text: String
        let style: Style
    }

    /// Splits a row into runs: ASCII text of one style together, every other glyph on its own so
    /// fallback fonts cannot shift the columns.
    static func runs(_ cells: ArraySlice<Cell>) -> [Run] {
        var runs: [Run] = []
        var col = 0
        for cell in cells {
            if let last = runs.last, canExtend(last, with: cell, at: col) {
                runs[runs.count - 1] = Run(col: last.col, width: last.width + 1, text: last.text + cell.text, style: last.style)
            } else if !cell.text.isEmpty {
                runs.append(Run(col: col, width: cell.wide ? 2 : 1, text: cell.text, style: cell.style))
            }
            col += 1
        }
        return runs
    }

    private static func canExtend(_ run: Run, with cell: Cell, at col: Int) -> Bool {
        run.style == cell.style && run.col + run.width == col && isASCII(run.text) && isASCII(cell.text) && !cell.text.isEmpty
    }

    private static func isASCII(_ s: String) -> Bool { s.utf8.allSatisfy { $0 < 0x80 } }

    override func draw(_ dirtyRect: NSRect) {
        Self.nsColor(palette.background).setFill()
        bounds.fill()
        for r in 0..<min(screen.rows, grid.rows + 1) {
            let cells = screen.cells[r * screen.cols..<(r + 1) * screen.cols]
            for run in Self.backgroundRuns(cells) { fillBackground(run, row: r) }
            for run in Self.runs(cells) { drawGlyphs(run, row: r) }
        }
    }

    /// Stretches of one style, glyph kind ignored, so backgrounds have no seams.
    static func backgroundRuns(_ cells: ArraySlice<Cell>) -> [Run] {
        var runs: [Run] = []
        for (col, cell) in cells.enumerated() {
            if let last = runs.last, last.style == cell.style {
                runs[runs.count - 1] = Run(col: last.col, width: last.width + 1, text: "", style: last.style)
            } else {
                runs.append(Run(col: col, width: 1, text: "", style: cell.style))
            }
        }
        return runs
    }

    /// The pixel-aligned rectangle of `width` cells from (row, col).
    func cellRect(row: Int, col: Int, width: Int) -> NSRect {
        let x0 = (CGFloat(col) * cellSize.width).rounded()
        let x1 = (CGFloat(col + width) * cellSize.width).rounded()
        return NSRect(x: x0, y: CGFloat(row) * cellSize.height, width: x1 - x0, height: cellSize.height)
    }

    private func look(_ style: Style) -> StyleColors { colors[style] ?? colors[.default]! }

    private func fillBackground(_ run: Run, row: Int) {
        Self.nsColor(look(run.style).bg).setFill()
        cellRect(row: row, col: run.col, width: run.width).fill()
    }

    private func drawGlyphs(_ run: Run, row: Int) {
        let rect = cellRect(row: row, col: run.col, width: run.width)
        let fg = Self.nsColor(look(run.style).fg)
        fg.setFill()
        if let lines = Self.lineGlyphs[run.text] { return Self.drawLines(lines, in: rect, thickness: lineThickness) }
        if let fraction = Self.blockGlyphs[run.text] { return Self.drawBlock(fraction, in: rect) }
        drawText(run.text, in: rect, color: fg, bold: look(run.style).bold)
    }

    private func drawText(_ text: String, in rect: NSRect, color: NSColor, bold: Bool) {
        let attributes: [NSAttributedString.Key: Any] = [.font: bold ? boldFont : regularFont, .foregroundColor: color]
        let string = text as NSString
        let x = Self.isASCII(text) ? rect.minX : rect.midX - string.size(withAttributes: attributes).width / 2
        string.draw(at: NSPoint(x: x, y: rect.minY), withAttributes: attributes)
    }

    // MARK: Line and block glyphs

    /// Which sides of the cell a box-drawing glyph connects to.
    struct Sides: Equatable {
        let left, right, up, down: Bool
    }

    static let lineGlyphs: [String: Sides] = [
        "─": Sides(left: true, right: true, up: false, down: false),
        "│": Sides(left: false, right: false, up: true, down: true),
        "┌": Sides(left: false, right: true, up: false, down: true),
        "┐": Sides(left: true, right: false, up: false, down: true),
        "└": Sides(left: false, right: true, up: true, down: false),
        "┘": Sides(left: true, right: false, up: true, down: false),
        "├": Sides(left: false, right: true, up: true, down: true),
        "┤": Sides(left: true, right: false, up: true, down: true),
        "┬": Sides(left: true, right: true, up: false, down: true),
        "┴": Sides(left: true, right: true, up: true, down: false),
        "┼": Sides(left: true, right: true, up: true, down: true),
    ]

    /// Left-aligned block elements and the fraction of the cell width they fill.
    static let blockGlyphs: [String: CGFloat] = [
        "▏": 1 / 8, "▎": 2 / 8, "▍": 3 / 8, "▌": 4 / 8, "▋": 5 / 8, "▊": 6 / 8, "▉": 7 / 8, "█": 1,
    ]

    var lineThickness: CGFloat { max(1, (fontSize / 13).rounded()) }

    /// The rectangles of a box-drawing glyph: a horizontal and a vertical bar through the centre,
    /// each reaching the cell edges on the sides it connects to.
    static func lineRects(_ sides: Sides, in rect: NSRect, thickness t: CGFloat) -> [NSRect] {
        let cx = (rect.midX - t / 2).rounded()
        let cy = (rect.midY - t / 2).rounded()
        return [horizontalBar(sides, rect, cx, cy, t), verticalBar(sides, rect, cx, cy, t)].compactMap { $0 }
    }

    private static func horizontalBar(_ sides: Sides, _ rect: NSRect, _ cx: CGFloat, _ cy: CGFloat, _ t: CGFloat) -> NSRect? {
        guard sides.left || sides.right else { return nil }
        let x0 = sides.left ? rect.minX : cx
        return NSRect(x: x0, y: cy, width: (sides.right ? rect.maxX : cx + t) - x0, height: t)
    }

    private static func verticalBar(_ sides: Sides, _ rect: NSRect, _ cx: CGFloat, _ cy: CGFloat, _ t: CGFloat) -> NSRect? {
        guard sides.up || sides.down else { return nil }
        let y0 = sides.up ? rect.minY : cy
        return NSRect(x: cx, y: y0, width: t, height: (sides.down ? rect.maxY : cy + t) - y0)
    }

    private static func drawLines(_ sides: Sides, in rect: NSRect, thickness: CGFloat) {
        lineRects(sides, in: rect, thickness: thickness).forEach { $0.fill() }
    }

    private static func drawBlock(_ fraction: CGFloat, in rect: NSRect) {
        NSRect(x: rect.minX, y: rect.minY, width: (rect.width * fraction).rounded(), height: rect.height).fill()
    }

    static func nsColor(_ c: RGBColor) -> NSColor {
        NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
    }

    /// The view drawn into a bitmap (tests and visual checks; nothing is shown on screen).
    /// Rendered at 1 pixel per point into an sRGB bitmap, so pixel values equal the theme's colours.
    func snapshot() -> NSBitmapImageRep? {
        let (w, h) = (Int(bounds.width), Int(bounds.height))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(bounds)
        NSGraphicsContext.current = previous
        return ctx.makeImage().map { NSBitmapImageRep(cgImage: $0) }
    }

    // MARK: Keys

    private static let keyCodes: [UInt16: Key] = [
        126: .up, 125: .down, 123: .left, 124: .right, 36: .enter, 76: .enter, 51: .backspace,
        53: .escape, 116: .pageUp, 121: .pageDown, 115: .home, 119: .end,
    ]

    /// ⌘ belongs to the menus and ⌃/⌥ are not used, so those give nil.
    static func translate(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> Key? {
        if !modifiers.intersection([.command, .control, .option]).isEmpty { return nil }
        if let key = keyCodes[keyCode] { return key }
        return characters?.first.map(Key.char)
    }

    // MARK: Mouse

    /// The screen row at `y` (the view is flipped, so row 0 is at the top).
    static func row(at y: CGFloat, cell: NSSize) -> Int {
        Int((y / cell.height).rounded(.down))
    }

    static func column(at x: CGFloat, cell: NSSize) -> Int {
        Int((x / cell.width).rounded(.down))
    }

    /// Whole lines in a scroll delta. Trackpads report points, so they count in cell heights;
    /// the remainder carries over to the next event.
    static func scrollLines(_ delta: CGFloat, precise: Bool, cellHeight: CGFloat, carry: inout CGFloat) -> Int {
        carry += precise ? delta / cellHeight : delta
        let lines = Int(carry)
        carry -= CGFloat(lines)
        return lines
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onClick?(Self.row(at: point.y, cell: cellSize), Self.column(at: point.x, cell: cellSize), event.clickCount >= 2)
    }

    override func scrollWheel(with event: NSEvent) {
        let lines = Self.scrollLines(event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                     cellHeight: cellSize.height, carry: &scrollCarry)
        if lines != 0 { onScroll?(lines) }
    }

    override func keyDown(with event: NSEvent) {
        guard let key = Self.translate(keyCode: event.keyCode, characters: event.characters,
                                       modifiers: event.modifierFlags) else { return super.keyDown(with: event) }
        onKey?(key)
    }
}
