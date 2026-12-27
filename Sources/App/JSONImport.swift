import Darwin
import Foundation

// ncdu JSON import (SPEC.md §8.2): a streaming byte parser with ncdu's error messages and
// line:column positions, so huge exports never have to fit in memory as text.

struct ImportError: Error, Equatable, CustomStringConvertible {
    let message: String
    var description: String { message }
}

/// The byte-level JSON reader. `line`/`column` count exactly like ncdu (column = bytes read on
/// the current line + 1, newlines counted only between tokens).
final class JSONParser {
    private let fd: Int32
    private var buf: [UInt8]
    private var off = 0
    private var size: Int
    private(set) var line = 1
    private(set) var column = 1
    private static let capacity = 128 * 1024

    /// `head` holds bytes already read from `fd`; `fd` -1 means "no more input after `head`".
    init(fd: Int32, head: [UInt8]) {
        self.fd = fd
        buf = head + [UInt8](repeating: 0, count: max(0, Self.capacity - head.count))
        size = head.count
    }

    func fail(_ reason: String) -> ImportError {
        ImportError(message: "Error importing file on line \(line):\(column): \(reason).")
    }

    private func fill() throws {
        off = 0
        size = fd < 0 ? 0 : buf.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        if size < 0 {
            let reason = errno == EISDIR ? "not a file" : "I/O error"
            size = 0
            throw fail(reason)
        }
    }

    /// The next byte, or 0 at the end of the input.
    func nextByte() throws -> UInt8 {
        if off == size {
            try fill()
            if size == 0 { return 0 }
        }
        column += 1
        off += 1
        return buf[off - 1]
    }

    /// Feeds back the byte just returned by nextByte().
    func undo(_ b: UInt8) {
        column -= 1
        guard size > 0 else { return }
        off -= 1
        buf[off] = b
    }

    /// The next byte that is not whitespace.
    func nextChr() throws -> UInt8 {
        while true {
            let b = try nextByte()
            if b == 0x0A {
                line += 1
                column = 1
            } else if !Self.isBlank(b) {
                return b
            }
        }
    }

    private static func isBlank(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0D }

    static func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }

    func expectLiteral(_ literal: String) throws {
        for expected in literal.utf8 {
            if try nextByte() != expected { throw fail("invalid JSON") }
        }
    }

    // MARK: Strings

    private static let simpleEscapes: [UInt8: UInt8] = [
        0x22: 0x22, 0x5C: 0x5C, 0x2F: 0x2F, 0x62: 0x08, 0x66: 0x0C, 0x6E: 0x0A, 0x72: 0x0D, 0x74: 0x09,
    ]

    /// A string after its opening quote; bytes beyond `limit` are read but dropped.
    func stringContent(limit: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        while true {
            let b = try nextByte()
            if b == 0x22 { return out }
            if b == 0x5C { try escape(&out, limit) } else { try plain(b, &out, limit) }
        }
    }

    private func plain(_ b: UInt8, _ out: inout [UInt8], _ limit: Int) throws {
        guard b >= 0x20 else { throw fail("invalid character in string") }
        if out.count < limit { out.append(b) }
    }

    private func escape(_ out: inout [UInt8], _ limit: Int) throws {
        let b = try nextByte()
        if b == 0x75 { return try unicodeEscape(&out, limit) }
        guard let decoded = Self.simpleEscapes[b] else { throw fail("invalid escape sequence") }
        if out.count < limit { out.append(decoded) }
    }

    private func unicodeEscape(_ out: inout [UInt8], _ limit: Int) throws {
        let first = try hex4()
        if (0xDC00...0xDFFF).contains(first) { throw fail("Unexpected low surrogate") }
        let scalar = (0xD800...0xDBFF).contains(first) ? try lowSurrogate(after: first) : first
        let utf8 = Array(String(Character(Unicode.Scalar(scalar)!)).utf8)
        if out.count + utf8.count <= limit { out += utf8 }
    }

    private func lowSurrogate(after high: UInt32) throws -> UInt32 {
        try expectLiteral("\\u")
        let low = try hex4()
        guard (0xDC00...0xDFFF).contains(low) else { throw fail("Invalid low surrogate") }
        return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
    }

    private func hex4() throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 { value = value << 4 + (try hexDigit()) }
        return value
    }

    private func hexDigit() throws -> UInt32 {
        let b = try nextByte()
        guard let v = Int(String(UnicodeScalar(b)), radix: 16) else {
            throw fail("invalid hex digit")
        }
        return UInt32(v)
    }

    func string(limit: Int) throws -> [UInt8] {
        guard try nextChr() == 0x22 else { throw fail("expected string") }
        return try stringContent(limit: limit)
    }

    // MARK: Numbers and booleans

    /// An unsigned integer of at most `max`.
    func uint(max: UInt64) throws -> UInt64 {
        let head = try nextChr()
        guard Self.isDigit(head) else { throw fail("expected number") }
        if head == 0x30 { return 0 }
        var value = UInt64(head - 0x30)
        while true {
            let b = try nextByte()
            guard Self.isDigit(b) else {
                undo(b)
                return value
            }
            value = try appendDigit(value, b, max)
        }
    }

    private func appendDigit(_ value: UInt64, _ b: UInt8, _ max: UInt64) throws -> UInt64 {
        let (times10, o1) = value.multipliedReportingOverflow(by: 10)
        let (sum, o2) = times10.addingReportingOverflow(UInt64(b - 0x30))
        if o1 || o2 || sum > max { throw fail("integer out of range") }
        return sum
    }

    /// Skips a fractional part like ".25" right after a number.
    func skipFraction() throws {
        var b = try nextByte()
        if b == 0x2E {
            repeat { b = try nextByte() } while Self.isDigit(b)
        }
        undo(b)
    }

    func boolean() throws -> Bool {
        let head = try nextChr()
        guard head == 0x74 || head == 0x66 else { throw fail("expected boolean") }
        try expectLiteral(head == 0x74 ? "rue" : "alse")
        return head == 0x74
    }

    // MARK: Structure

    func expect(_ byte: UInt8, _ reason: String) throws {
        guard try nextChr() == byte else { throw fail(reason) }
    }

    /// The next key of an object (nil at its end); keys longer than 32 bytes are cut.
    func key(first: Bool) throws -> [UInt8]? {
        let c = try nextChr()
        if c == 0x7D { return nil }
        guard (c == 0x2C) != first, c == 0x2C || c == 0x22 else { throw fail("invalid JSON") }
        let k = first ? try stringContent(limit: 32) : try string(limit: 32)
        try expect(0x3A, "invalid JSON")
        return k
    }

    /// Whether another array element follows (consumes the "," before it).
    func element(first: Bool) throws -> Bool {
        let c = try nextChr()
        if c == 0x5D { return false }
        guard (c == 0x2C) != first else { throw fail("invalid JSON") }
        if first { undo(c) }
        return true
    }

    func requireElement() throws {
        guard try element(first: false) else { throw fail("expected array element") }
    }

    private static let literals: [UInt8: String] = [0x74: "rue", 0x66: "alse", 0x6E: "ull"]

    func skip() throws { try skipValue(try nextChr()) }

    /// Skips the value that starts with `head`.
    func skipValue(_ head: UInt8) throws {
        if let rest = Self.literals[head] { return try expectLiteral(rest) }
        if head == 0x2D || Self.isDigit(head) { return try skipNumber() }
        if head == 0x22 { return _ = try stringContent(limit: 0) }
        try skipContainer(head)
    }

    private static let numberBytes = Set("-+eE.0123456789".utf8)

    private func skipNumber() throws {
        var b = try nextByte()
        while Self.numberBytes.contains(b) { b = try nextByte() }
        undo(b)
    }

    private func skipContainer(_ head: UInt8) throws {
        if head == 0x5B { return try skipArray() }
        guard head == 0x7B else { throw fail("invalid JSON") }
        var first = true
        while try key(first: first) != nil {
            first = false
            try skip()
        }
    }

    private func skipArray() throws {
        var first = true
        while try element(first: first) {
            first = false
            try skip()
        }
    }

    func expectEnd() throws {
        guard try nextChr() == 0 else { throw fail("trailing garbage") }
    }
}

/// What one item's keys said, before it becomes a Node.
struct ImportedItem {
    var etype: EType = .reg
    var size: UInt64 = 0
    var blocks: UInt64 = 0
    var dev: UInt64
    var ino: UInt64 = 0
    var nlink: UInt32 = 0
    var ext = Ext()
    var name: [UInt8] = []
    var readError = false

    static let specials: Set<EType> = [.err, .pattern, .otherfs, .kernfs]

    func node(extended: Bool) -> Node {
        let name = String(decoding: self.name, as: UTF8.self)
        if Self.specials.contains(etype) { return Node(name: name, etype: etype) }
        let n = Node(name: name, etype: etype, ownBlocks: blocks, ownSize: size)
        n.dev = dev
        n.ino = ino
        n.nlink = nlink
        n.err = readError
        n.ext = extended && ext != Ext() ? ext : nil
        return n
    }
}

enum JSONImport {
    static let binarySignature = Array("\u{BF}ncduEX1".unicodeScalars.map { UInt8($0.value) })
    static let zstdMagic: [UInt8] = [0x28, 0xB5, 0x2F, 0xFD]

    /// Reads an export file ("-" = standard input) into a tree with totals computed.
    static func load(_ path: String, extended: Bool) throws -> Node {
        let fd = try openInput(path)
        defer { closeInput(fd) }
        let head = try readHead(fd, path)
        try checkFormat(head, path)
        return try parse(JSONParser(fd: fd, head: head), extended: extended)
    }

    static func openInput(_ path: String) throws -> Int32 {
        let fd = path == "-" ? STDIN_FILENO : open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw readError(path, Format.errorString(errno)) }
        return fd
    }

    static func closeInput(_ fd: Int32) {
        if fd != STDIN_FILENO { close(fd) }
    }

    /// Binary (`-O`) and zstd-compressed exports start with their own signatures.
    static func checkFormat(_ head: [UInt8], _ path: String) throws {
        if head == binarySignature || Array(head.prefix(4)) == zstdMagic {
            throw readError(path, "binary and zstd-compressed exports are not supported")
        }
    }

    static func readError(_ path: String, _ reason: String) -> ImportError {
        ImportError(message: "Error reading file '\(path)': \(reason).")
    }

    /// The first 8 bytes, which tell a JSON export from a binary or compressed one.
    private static func readHead(_ fd: Int32, _ path: String) throws -> [UInt8] {
        var head = [UInt8](repeating: 0, count: 8)
        var got = 0
        while got < 8 {
            let n = head[got...].withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 { throw readError(path, Format.errorString(errno)) }
            if n == 0 { throw readError(path, "Unexpected end of file") }
            got += n
        }
        return head
    }

    /// Parses a whole export: `[1, minor, {metadata}, root, ...]`.
    static func parse(_ p: JSONParser, extended: Bool) throws -> Node {
        try p.expect(0x5B, "expected array")
        if try p.uint(max: 0xFFFF) != 1 { throw p.fail("incompatible major format version") }
        try p.requireElement()
        _ = try p.uint(max: 0xFFFF)
        try p.requireElement()
        try p.expect(0x7B, "expected object")
        try p.skipValue(0x7B)
        try p.requireElement()
        let root = try item(p, parent: nil, dev: 0, extended: extended)
        while try p.element(first: false) { try p.skip() }
        try p.expectEnd()
        Totals.recompute(root)
        return root
    }

    /// One item and, for a directory, everything inside it.
    @discardableResult
    static func item(_ p: JSONParser, parent: Node?, dev: UInt64, extended: Bool) throws -> Node {
        let isArray = try openItem(p, isRoot: parent == nil)
        var info = ImportedItem(etype: isArray ? .dir : .reg, dev: dev)
        try readKeys(p, &info)
        let node = info.node(extended: extended)
        parent?.add(node)
        try readContents(p, of: node, info, isArray: isArray, extended: extended)
        return node
    }

    /// Consumes "[{" (a directory) or "{" and says which it was.
    private static func openItem(_ p: JSONParser, isRoot: Bool) throws -> Bool {
        let c = try p.nextChr()
        guard c == 0x5B || c == 0x7B else { throw p.fail("expected object or array") }
        if isRoot && c == 0x7B { throw p.fail("parent item must be a directory") }
        if c == 0x5B { try p.expect(0x7B, "expected object") }
        return c == 0x5B
    }

    private static func readKeys(_ p: JSONParser, _ info: inout ImportedItem) throws {
        var first = true
        while let k = try p.key(first: first) {
            first = false
            try readKey(String(decoding: k, as: UTF8.self), p, &info)
        }
        if info.name.isEmpty { throw p.fail("missing \"name\" field") }
    }

    private static func readContents(_ p: JSONParser, of node: Node, _ info: ImportedItem,
                                     isArray: Bool, extended: Bool) throws {
        if info.etype == .dir {
            while try p.element(first: false) { try item(p, parent: node, dev: info.dev, extended: extended) }
        } else if isArray, try p.element(first: false) {
            throw p.fail("unexpected contents in an excluded directory")
        }
    }

    typealias KeyReader = (JSONParser, inout ImportedItem) throws -> Void

    private static let keyReaders: [String: KeyReader] = [
        "asize": { p, i in i.size = try p.uint(max: .max) },
        "dsize": { p, i in i.blocks = try p.uint(max: .max) >> 9 },
        "dev": { p, i in i.dev = try p.uint(max: .max) },
        "excluded": { p, i in i.etype = excludedType(try p.string(limit: 32)) },
        "uid": { p, i in i.ext.uid = UInt32(try p.uint(max: UInt64(UInt32.max))) },
        "gid": { p, i in i.ext.gid = UInt32(try p.uint(max: UInt64(UInt32.max))) },
        "mode": { p, i in i.ext.mode = UInt16(try p.uint(max: UInt64(UInt16.max))) },
        "mtime": { p, i in i.ext.mtime = try p.uint(max: .max); try p.skipFraction() },
        "ino": { p, i in i.ino = try p.uint(max: .max) },
        "hlnkc": { p, i in if try p.boolean() { i.etype = .link } },
        "notreg": { p, i in if try p.boolean() { i.etype = .nonreg } },
        "nlink": readNlink,
        "name": readName,
        "read_error": readReadError,
    ]

    private static func readKey(_ key: String, _ p: JSONParser, _ info: inout ImportedItem) throws {
        guard let reader = keyReaders[key] else { return try p.skip() }
        try reader(p, &info)
    }

    static func excludedType(_ value: [UInt8]) -> EType {
        let s = String(decoding: value, as: UTF8.self)
        if s == "otherfs" || s == "othfs" { return .otherfs }
        return s == "kernfs" ? .kernfs : .pattern
    }

    private static func readNlink(_ p: JSONParser, _ info: inout ImportedItem) throws {
        info.nlink = UInt32(try p.uint(max: UInt64(Int32.max)))
        if info.etype != .dir && info.nlink > 1 { info.etype = .link }
    }

    private static let nameLimit = 32 * 1024

    private static func readName(_ p: JSONParser, _ info: inout ImportedItem) throws {
        if !info.name.isEmpty { throw p.fail("duplicate key") }
        info.name = try p.string(limit: nameLimit)
        if info.name.count > nameLimit - 5 { throw p.fail("too long file name") }
    }

    private static func readReadError(_ p: JSONParser, _ info: inout ImportedItem) throws {
        guard try p.boolean() else { return }
        if info.etype == .dir { info.readError = true } else { info.etype = .err }
    }
}
