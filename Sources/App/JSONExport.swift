import Darwin
import Foundation

// ncdu JSON export, format 1.2 (SPEC.md §8.1).

struct ExportError: Error, Equatable, CustomStringConvertible {
    let message: String
    var description: String { message }
}

/// Buffered writer on a POSIX file descriptor.
final class OutputBuffer {
    private let fd: Int32
    private let ownsFD: Bool
    private var buffer: [UInt8] = []
    private static let capacity = 64 * 1024

    init(fd: Int32, ownsFD: Bool) {
        self.fd = fd
        self.ownsFD = ownsFD
        buffer.reserveCapacity(Self.capacity)
    }

    /// "-" is standard output; anything else is created or truncated.
    static func open(_ path: String) throws -> OutputBuffer {
        if path == "-" { return OutputBuffer(fd: STDOUT_FILENO, ownsFD: false) }
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
        guard fd >= 0 else {
            throw ExportError(message: "Error opening export file: \(String(cString: strerror(errno))).")
        }
        return OutputBuffer(fd: fd, ownsFD: true)
    }

    func write(_ s: String) throws {
        buffer.append(contentsOf: s.utf8)
        if buffer.count >= Self.capacity { try flush() }
    }

    func flush() throws {
        var offset = 0
        while offset < buffer.count {
            let n = buffer[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            guard n > 0 else { throw ExportError(message: "Error writing to file: \(String(cString: strerror(errno))).") }
            offset += n
        }
        buffer.removeAll(keepingCapacity: true)
    }

    func close() throws {
        try flush()
        if ownsFD { Darwin.close(fd) }
    }
}

enum JSONExport {
    /// Writes `root` as an ncdu JSON export.
    static func write(_ root: Node, to out: OutputBuffer, extended: Bool,
                      version: String = AppConfig.version, timestamp: Int = Int(time(nil))) throws {
        try out.write("[1,2,{\"progname\":\"mcdu\",\"progver\":\"\(version)\",\"timestamp\":\(timestamp)},\n")
        try writeDir(root, parentDev: nil, out, extended)
        try out.write("]\n")
    }

    /// The whole export as a string (tests and small trees).
    static func string(_ root: Node, extended: Bool, version: String, timestamp: Int) throws -> String {
        var result = ""
        try withTempOutput { out in
            try write(root, to: out, extended: extended, version: version, timestamp: timestamp)
        } read: { result = $0 }
        return result
    }

    private static func withTempOutput(_ body: (OutputBuffer) throws -> Void, read: (String) -> Void) throws {
        let path = NSTemporaryDirectory() + "mcdu-export-\(UUID().uuidString).json"
        defer { unlink(path) }
        let out = try OutputBuffer.open(path)
        try body(out)
        try out.close()
        read((try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
    }

    private static func writeDir(_ dir: Node, parentDev: UInt64?, _ out: OutputBuffer, _ extended: Bool) throws {
        try out.write("[" + info(dir, parentDev: parentDev, extended: extended))
        for child in dir.children {
            try out.write(",\n")
            try writeEntry(child, parentDev: dir.dev, out, extended)
        }
        try out.write("]")
    }

    private static func writeEntry(_ node: Node, parentDev: UInt64, _ out: OutputBuffer, _ extended: Bool) throws {
        if node.etype == .dir { return try writeDir(node, parentDev: parentDev, out, extended) }
        let text = info(node, parentDev: parentDev, extended: extended)
        try out.write(node.etype.isDirectory ? "[" + text + "]" : text)
    }

    private static let excludedNames: [EType: String] = [.pattern: "pattern", .otherfs: "otherfs", .kernfs: "kernfs"]

    /// The info object of one entry, keys in ncdu's order, each only when it applies.
    static func info(_ n: Node, parentDev: UInt64?, extended: Bool) -> String {
        let s = "{\"name\":\"" + escape(n.name) + "\""
        if let excluded = excludedNames[n.etype] { return s + ",\"excluded\":\"\(excluded)\"}" }
        if n.etype == .err { return s + ",\"read_error\":true}" }
        return s + sizes(n) + identity(n, parentDev: parentDev) + extFields(extended ? n.ext : nil) + closing(n)
    }

    /// A directory that could not be read keeps its sizes and gets read_error.
    private static func closing(_ n: Node) -> String {
        n.etype == .dir && n.err ? ",\"read_error\":true}" : "}"
    }

    private static func sizes(_ n: Node) -> String {
        var s = n.ownSize > 0 ? ",\"asize\":\(n.ownSize)" : ""
        let dsize = n.ownBlocks.multipliedReportingOverflow(by: 512).partialValue
        if dsize > 0 { s += ",\"dsize\":\(dsize)" }
        return s
    }

    private static func identity(_ n: Node, parentDev: UInt64?) -> String {
        if n.etype == .dir { return n.dev != parentDev ? ",\"dev\":\(n.dev)" : "" }
        if n.etype == .link { return ",\"ino\":\(n.ino),\"hlnkc\":true,\"nlink\":\(n.nlink)" }
        return n.etype == .nonreg ? ",\"notreg\":true" : ""
    }

    private static func extFields(_ ext: Ext?) -> String {
        guard let e = ext else { return "" }
        var s = ""
        if let v = e.uid { s += ",\"uid\":\(v)" }
        if let v = e.gid { s += ",\"gid\":\(v)" }
        if let v = e.mode { s += ",\"mode\":\(v)" }
        if let v = e.mtime { s += ",\"mtime\":\(v)" }
        return s
    }

    private static let shortEscapes: [UInt8: String] = [
        0x0A: "\\n", 0x0D: "\\r", 0x08: "\\b", 0x09: "\\t", 0x0C: "\\f", 0x5C: "\\\\", 0x22: "\\\"",
    ]

    /// ncdu's string escaping: raw bytes except quotes, backslash, control bytes and 0x7F.
    static func escape(_ s: String) -> String {
        guard s.utf8.contains(where: needsEscape) else { return s }
        var out = [UInt8]()
        for byte in s.utf8 {
            if !needsEscape(byte) { out.append(byte); continue }
            out.append(contentsOf: (shortEscapes[byte] ?? String(format: "\\u00%02x", byte)).utf8)
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func needsEscape(_ byte: UInt8) -> Bool {
        byte < 0x20 || byte == 0x22 || byte == 0x5C || byte == 0x7F
    }
}
