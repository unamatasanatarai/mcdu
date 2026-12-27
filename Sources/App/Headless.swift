import Darwin
import Foundation

/// `mcdu -o FILE`: scan (or import) and export without any GUI (SPEC.md §12.1 step 3).
enum Headless {
    /// Runs the export and returns the process exit code; errors go to `errorOutput`.
    static func run(_ inv: Invocation, errorOutput: Int32 = STDERR_FILENO) -> Int32 {
        guard let file = inv.exportFile else { return 1 }
        do {
            let out = try OutputBuffer.open(file)
            let root = try load(inv, feedback: feedback(for: inv, file: file), errorOutput: errorOutput)
            try JSONExport.write(root, to: out, extended: inv.options.extended)
            try out.close()
            return 0
        } catch {
            writeAll("\(error)\n", to: errorOutput)
            return 1
        }
    }

    /// -0 when exporting to stdout or a non-terminal, else -1, unless given explicitly.
    static func feedback(for inv: Invocation, file: String, stdoutIsTTY: Bool = isatty(STDOUT_FILENO) != 0) -> ScanUI {
        if let ui = inv.options.scanUI { return ui }
        return file == "-" || !stdoutIsTTY ? .none : .line
    }

    private static func load(_ inv: Invocation, feedback: ScanUI, errorOutput: Int32) throws -> Node {
        if let file = inv.importFile { return try JSONImport.load(file, extended: inv.options.extended) }
        let scanner = Scanner(options: inv.options)
        let path = Scanner.resolve(inv.scanDir ?? ".")
        if feedback == .none { return try scanner.scan(path) }
        return try scanWithProgress(scanner, path, errorOutput)
    }

    /// Scans on a background thread while the progress lines are redrawn every update interval.
    private static func scanWithProgress(_ scanner: Scanner, _ path: String, _ fd: Int32) throws -> Node {
        var result: Result<Node, Error>?
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            result = Result { try scanner.scan(path) }
            done.signal()
        }
        var printer = ProgressPrinter(fd: fd, ansi: isatty(fd) != 0)
        while done.wait(timeout: .now() + scanner.options.updateDelay) == .timedOut {
            printer.draw(scanner.progress.snapshot, si: scanner.options.si)
        }
        return try result!.get()
    }

    static func writeAll(_ s: String, to fd: Int32) {
        let bytes = Array(s.utf8)
        var offset = 0
        while offset < bytes.count {
            let n = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n <= 0 { return }
            offset += n
        }
    }
}

/// The -1 console feedback: "<files> files / <size>" and one line per scan thread.
struct ProgressPrinter {
    let fd: Int32
    let ansi: Bool
    private(set) var linesWritten = 0

    init(fd: Int32, ansi: Bool) {
        self.fd = fd
        self.ansi = ansi
    }

    static func lines(_ s: ScanProgress.Snapshot, si: Bool) -> [String] {
        var out = ["\(s.files) files / \(Format.sizeString(s.bytes, si: si))"]
        for (i, path) in s.currentPaths.enumerated() {
            out.append("  #\(i + 1): " + Format.shorten(Format.display(path ?? "(waiting)"), 73))
        }
        return out
    }

    /// The text for one redraw: erase what was written before (on a terminal), then the new lines.
    mutating func frame(_ s: ScanProgress.Snapshot, si: Bool) -> String {
        let erase = ansi ? String(repeating: "\u{1B}[1F\u{1B}[2K", count: linesWritten) : ""
        let lines = Self.lines(s, si: si)
        linesWritten = lines.count
        return erase + lines.map { $0 + "\n" }.joined()
    }

    mutating func draw(_ s: ScanProgress.Snapshot, si: Bool) {
        Headless.writeAll(frame(s, si: si), to: fd)
    }
}
