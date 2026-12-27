import Darwin
import Foundation

/// Text formatting shared by every screen (SPEC.md §9.1–§9.2).
enum Format {
    // MARK: Numbers

    /// `n` tenths (0…9999) as 5 characters, e.g. 0 → "  0.0", 9999 → "999.9".
    static func fmt5dec(_ n: UInt64) -> String {
        let v = min(n, 9999)
        return String(format: "%3d.%d", Int(v / 10), Int(v % 10))
    }

    private struct SizeStep {
        let limit: UInt64
        let unit: String
        let mul: UInt64
        let div: UInt64
    }

    private static let base2Steps: [SizeStep] = [
        SizeStep(limit: 1000, unit: "   B", mul: 10, div: 1),
        SizeStep(limit: 1_023_949, unit: " KiB", mul: 10, div: 1 << 10),
        SizeStep(limit: 1_048_523_572, unit: " MiB", mul: 10, div: 1 << 20),
        SizeStep(limit: 1_073_688_136_909, unit: " GiB", mul: 10, div: 1 << 30),
        SizeStep(limit: 1_099_456_652_194_612, unit: " TiB", mul: 10, div: 1 << 40),
        SizeStep(limit: 1_125_843_611_847_281_869, unit: " PiB", mul: 10, div: 1 << 50),
        SizeStep(limit: .max, unit: " EiB", mul: 1, div: (1 << 60) / 10),
    ]

    private static let base10Steps: [SizeStep] = [
        SizeStep(limit: 1000, unit: "  B", mul: 10, div: 1),
        SizeStep(limit: 999_950, unit: " kB", mul: 1, div: 100),
        SizeStep(limit: 999_950_000, unit: " MB", mul: 1, div: 100_000),
        SizeStep(limit: 999_950_000_000, unit: " GB", mul: 1, div: 100_000_000),
        SizeStep(limit: 999_950_000_000_000, unit: " TB", mul: 1, div: 100_000_000_000),
        SizeStep(limit: 999_950_000_000_000_000, unit: " PB", mul: 1, div: 100_000_000_000_000),
        SizeStep(limit: .max, unit: " EB", mul: 1, div: 100_000_000_000_000_000),
    ]

    /// A size as ncdu shows it: a 5-character number and a unit ("  1.0", " KiB").
    static func size(_ v: UInt64, si: Bool) -> (number: String, unit: String) {
        let steps = si ? base10Steps : base2Steps
        let step = steps.first { v < $0.limit } ?? steps[steps.count - 1]
        let scaled = saturatingAdd(v &* step.mul, step.div / 2) / step.div
        return (fmt5dec(scaled), step.unit)
    }

    /// `size` as one string, e.g. "  1.0 KiB".
    static func sizeString(_ v: UInt64, si: Bool) -> String {
        let s = size(v, si: si)
        return s.number + s.unit
    }

    static func saturatingAdd(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? .max : sum
    }

    /// Decimal with a separator every three digits ("1,234,567").
    static func number(_ v: UInt64, separator: String = groupingSeparator) -> String {
        let digits = Array(String(v))
        var out = ""
        for (i, d) in digits.enumerated() {
            if i != 0 && (digits.count - i) % 3 == 0 { out += separator }
            out.append(d)
        }
        return out
    }

    static let groupingSeparator: String = {
        let sep = Locale.current.groupingSeparator ?? ""
        return sep.isEmpty ? "," : sep
    }()

    /// `num` as a share of `den` in tenths of a percent, written "%5.1f%%" ("100.0%").
    static func percent(_ num: UInt64, of den: UInt64) -> String {
        var (n, d) = (num, den)
        if n > (1 << 54) { (n, d) = (n >> 10, d >> 10) }
        let tenths = min(1000, saturatingAdd(n &* 1000, d / 2) / max(1, d))
        return fmt5dec(tenths) + "%"
    }

    /// Item count column (7 cells wide when shown; SPEC.md §10.3).
    static func itemCount(_ n: UInt64, separator: String = groupingSeparator) -> String {
        if n < 1000 { return "  " + String(format: "%4d", Int(n)) }
        if n < 100_000 { return pad(number(n, separator: separator), 6) }
        if n < 999_950 { return fmt5dec((n + 50) / 100) + "k" }
        if n < 999_950_000 { return fmt5dec((n + 50_000) / 100_000) + "M" }
        return "  > 1G"
    }

    /// Left-pads with spaces to `width` characters.
    static func pad(_ s: String, _ width: Int) -> String {
        String(repeating: " ", count: max(0, width - s.count)) + s
    }

    // MARK: Time and mode

    static let noMTime = "                 no mtime"

    /// "%Y-%m-%d %H:%M:%S %z" in local time (25 characters), or `noMTime`.
    static func mtime(_ t: UInt64?) -> String {
        guard let t = t else { return noMTime }
        var time = time_t(clamping: t)
        var tm = tm()
        localtime_r(&time, &tm)
        var buf = [Int8](repeating: 0, count: 64)
        let len = strftime(&buf, buf.count, "%Y-%m-%d %H:%M:%S %z", &tm)
        return len > 0 ? String(cString: buf) : "            invalid mtime"
    }

    private static let typeChars: [UInt16: Character] = [
        0o040000: "d", 0o100000: "-", 0o120000: "l", 0o010000: "p",
        0o140000: "s", 0o020000: "c", 0o060000: "b",
    ]

    /// `ls -l` style mode string, e.g. "drwxr-xr-x".
    static func mode(_ m: UInt16) -> String {
        var s = String(typeChars[m & 0o170000] ?? "?")
        s += permTriplet(m >> 6, special: m & 0o4000 != 0, specialChar: "s")
        s += permTriplet(m >> 3, special: m & 0o2000 != 0, specialChar: "s")
        let sticky: Character = (m & 0o170000) == 0o040000 ? "t" : "T"
        s += permTriplet(m, special: m & 0o1000 != 0, specialChar: sticky)
        return s
    }

    /// One rwx group; ncdu shows the special bit's letter whether or not x is set.
    private static func permTriplet(_ bits: UInt16, special: Bool, specialChar: Character) -> String {
        let r: Character = bits & 4 != 0 ? "r" : "-"
        let w: Character = bits & 2 != 0 ? "w" : "-"
        let x: Character = special ? specialChar : (bits & 1 != 0 ? "x" : "-")
        return String([r, w, x])
    }

    // MARK: Width and shortening

    private static let localeReady: Bool = {
        setlocale(LC_CTYPE, "UTF-8")
        return true
    }()

    /// Terminal cells taken by one scalar (`wcwidth`, negative counted as 0).
    static func width(_ scalar: Unicode.Scalar) -> Int {
        _ = localeReady
        return max(0, Int(wcwidth(wchar_t(bitPattern: scalar.value))))
    }

    static func width(_ s: String) -> Int {
        s.unicodeScalars.reduce(0) { $0 + width($1) }
    }

    /// Control characters (0x00–0x1F, 0x7F) shown as `\xHH`, like ncdu's toUtf8().
    static func display(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: isControl) else { return s }
        var out = ""
        for scalar in s.unicodeScalars {
            out += isControl(scalar) ? String(format: "\\x%02X", scalar.value) : String(scalar)
        }
        return out
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || scalar.value == 0x7F
    }

    /// ncdu's middle ellipsis: fits `s` into `maxWidth` cells as prefix + "..." + suffix.
    static func shorten(_ s: String, _ maxWidth: Int) -> String {
        if maxWidth < 4 { return "..." }
        let scalars = Array(s.unicodeScalars)
        let widths = scalars.map(width)
        let total = widths.reduce(0, +)
        if total <= maxWidth { return s }
        let (prefixEnd, prefixWidth) = prefixFit(widths, limit: (maxWidth - 1) / 2 - 1)
        let suffixStart = suffixStart(widths, from: prefixEnd, used: prefixWidth, total: total,
                                      room: maxWidth - prefixWidth - 3)
        return scalarString(scalars[..<prefixEnd]) + "..." + scalarString(scalars[suffixStart...])
    }

    /// Longest run of leading scalars whose width stays within `limit`.
    private static func prefixFit(_ widths: [Int], limit: Int) -> (end: Int, width: Int) {
        var end = 0
        var used = 0
        while end < widths.count && used + widths[end] <= limit {
            used += widths[end]
            end += 1
        }
        return (end, used)
    }

    /// First scalar index of the shortest suffix that fits in `room` cells (ncdu's scan order).
    private static func suffixStart(_ widths: [Int], from start: Int, used: Int, total: Int, room: Int) -> Int {
        var consumed = used
        var index = start
        while index < widths.count {
            consumed += widths[index]
            index += 1
            if total - consumed <= room { break }
        }
        return index
    }

    private static func scalarString(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }
}

/// Port of strnatcmp() (sourcefrog/natsort), as used by ncdu to sort names naturally.
struct NaturalOrder {
    private let a: [UInt8]
    private let b: [UInt8]
    private var i = 0
    private var j = 0

    static func compare(_ x: String, _ y: String) -> ComparisonResult {
        var scanner = NaturalOrder(a: Array(x.utf8) + [0], b: Array(y.utf8) + [0])
        return scanner.run()
    }

    private init(a: [UInt8], b: [UInt8]) {
        self.a = a
        self.b = b
    }

    private static func isDigit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || (c >= 9 && c <= 13) }

    private mutating func run() -> ComparisonResult {
        while true {
            if let result = step() { return result }
            i += 1
            j += 1
        }
    }

    /// One position of the main loop; nil means "equal so far, advance".
    private mutating func step() -> ComparisonResult? {
        while Self.isSpace(a[i]) { i += 1 }
        while Self.isSpace(b[j]) { j += 1 }
        if Self.isDigit(a[i]) && Self.isDigit(b[j]), let result = numeric() { return result }
        return compareBytes()
    }

    private func compareBytes() -> ComparisonResult? {
        if a[i] == 0 && b[j] == 0 { return .orderedSame }
        return differing()
    }

    private mutating func numeric() -> ComparisonResult? {
        a[i] == 48 || b[j] == 48 ? compareLeft() : compareRight()
    }

    /// Digit runs with a leading zero compare as fractions (left-aligned).
    private mutating func compareLeft() -> ComparisonResult? {
        while anyDigit() {
            if let result = digitPresence() ?? differing() { return result }
            i += 1
            j += 1
        }
        return nil
    }

    /// Other digit runs compare as integers (right-aligned): longer wins, else the first difference.
    private mutating func compareRight() -> ComparisonResult? {
        var bias = ComparisonResult.orderedSame
        while anyDigit() {
            if let result = digitPresence() { return result }
            if bias == .orderedSame { bias = differing() ?? .orderedSame }
            i += 1
            j += 1
        }
        return endOfRun(bias)
    }

    /// After a right-aligned run: a difference decides; equal runs at the end of both strings are equal.
    private func endOfRun(_ bias: ComparisonResult) -> ComparisonResult? {
        if bias != .orderedSame { return bias }
        return a[i] == 0 && b[j] == 0 ? .orderedSame : nil
    }

    private func anyDigit() -> Bool {
        Self.isDigit(a[i]) || Self.isDigit(b[j])
    }

    /// The order of the current bytes, or nil when they are equal.
    private func differing() -> ComparisonResult? {
        if a[i] == b[j] { return nil }
        return a[i] < b[j] ? .orderedAscending : .orderedDescending
    }

    /// When only one side still has a digit, that side's run is longer.
    private func digitPresence() -> ComparisonResult? {
        if !Self.isDigit(a[i]) { return .orderedAscending }
        if !Self.isDigit(b[j]) { return .orderedDescending }
        return nil
    }
}

extension Format {
    /// ncdu's wording for common errno values; strerror(3) for the rest.
    private static let errorStrings: [Int32: String] = [
        EACCES: "Access denied", EPERM: "Access denied", ENOTEMPTY: "Directory not empty",
        EDQUOT: "Disk quota exceeded", EBUSY: "File is busy", ETXTBSY: "File is busy",
        ENOENT: "No such file or directory", EIO: "I/O error", EFBIG: "File too big",
        EISDIR: "Is a directory", ENAMETOOLONG: "Filename too long", ENOSPC: "No space left on device",
        ENOTDIR: "Not a directory", ENOMEM: "Out of memory", EMFILE: "Process file descriptor limit exceeded",
        EROFS: "Read-only filesystem", ELOOP: "Symlink loop", ENFILE: "System file descriptor limit exceeded",
    ]

    static func errorString(_ code: Int32) -> String {
        errorStrings[code] ?? String(cString: strerror(code))
    }
}
