import Darwin
import Foundation

enum HeadlessTests {
    static func invocation(_ argv: [String]) throws -> Invocation {
        try OptionParser.parse(argv: ["--ignore-config"] + argv, environment: OptionsTests.env())
    }

    /// Runs `body` with a file descriptor whose output is returned as text.
    static func capture(_ body: (Int32) -> Void) -> String {
        let path = NSTemporaryDirectory() + "mcdu-capture-\(UUID().uuidString)"
        defer { unlink(path) }
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        body(fd)
        close(fd)
        return (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    static func run(_ t: TestRunner) {
        t("feedback defaults: none for stdout or non-terminals, line otherwise") {
            try expectEqual(Headless.feedback(for: try invocation(["-o", "-"]), file: "-", stdoutIsTTY: true), ScanUI.none)
            try expectEqual(Headless.feedback(for: try invocation(["-o", "f"]), file: "f", stdoutIsTTY: true), .line)
            try expectEqual(Headless.feedback(for: try invocation(["-o", "f"]), file: "f", stdoutIsTTY: false), ScanUI.none)
            try expectEqual(Headless.feedback(for: try invocation(["-1", "-o", "-"]), file: "-", stdoutIsTTY: false), .line)
        }
        t("headless export writes JSON and exits 0, with and without progress") {
            try withTempDir { dir in
                try Data(count: 100).write(to: dir.appendingPathComponent("f"))
                for flag in ["-0", "-1"] {
                    let out = dir.appendingPathComponent("out\(flag).json").path
                    var code: Int32 = -1
                    let progress = capture { fd in
                        code = Headless.run(try! invocation([flag, "-o", out, dir.path]), errorOutput: fd)
                    }
                    try expectEqual(code, 0, flag)
                    let json = try String(contentsOfFile: out, encoding: .utf8)
                    try expect(json.hasPrefix("[1,2,{\"progname\":\"mcdu\"") && json.contains("{\"name\":\"f\",\"asize\":100"))
                    try expect(flag == "-0" ? progress.isEmpty : true, progress)
                }
            }
        }
        t("headless errors exit 1 with a message") {
            var code: Int32 = 0
            let message = capture { fd in
                code = Headless.run(try! invocation(["-o", "/nonexistent-dir/x.json", "/nonexistent-dir"]), errorOutput: fd)
            }
            try expectEqual(code, 1)
            try expectEqual(message, "Error opening export file: No such file or directory.\n")
            let missing = capture { fd in code = Headless.run(try! invocation(["-o", "-", "/nonexistent-\(UUID())"]), errorOutput: fd) }
            try expectEqual(missing, "Error opening directory: No such file or directory.\n")
            let imported = capture { fd in code = Headless.run(try! invocation(["-f", "/nonexistent-x", "-o", "-"]), errorOutput: fd) }
            try expectEqual(imported, "Error reading file '/nonexistent-x': No such file or directory.\n")
            try expectEqual(Headless.run(try invocation([])), 1)
        }
        t("progress printer lines and ANSI redraw") {
            var s = ScanProgress.Snapshot()
            s.files = 1234
            s.bytes = 2048
            s.currentPaths = ["/a/b", nil]
            try expectEqual(ProgressPrinter.lines(s, si: false), ["1234 files /   2.0 KiB", "  #1: /a/b", "  #2: (waiting)"])
            var p = ProgressPrinter(fd: -1, ansi: true)
            try expectEqual(p.frame(s, si: true), "1234 files /   2.0 kB\n  #1: /a/b\n  #2: (waiting)\n")
            try expect(p.frame(s, si: true).hasPrefix(String(repeating: "\u{1B}[1F\u{1B}[2K", count: 3)))
            var plain = ProgressPrinter(fd: -1, ansi: false)
            _ = plain.frame(s, si: false)
            try expect(!plain.frame(s, si: false).contains("\u{1B}"))
            p.draw(s, si: false)
            try expectEqual(p.linesWritten, 3)
        }
    }
}
