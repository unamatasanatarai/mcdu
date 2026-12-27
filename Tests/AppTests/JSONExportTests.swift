import Darwin
import Foundation

enum JSONExportTests {
    static func sample() -> Node {
        let link = linkNode("l", ino: 9, nlink: 2, blocks: 8)
        let sock = fileNode("s", blocks: 0, size: 0, .nonreg)
        let bad = dirNode("bad", own: 1)
        bad.err = true
        let other = dirNode("mnt", dev: 2)
        let file = fileNode("q\"\n\u{1}", blocks: 8, size: 4000)
        file.ext = Ext(mtime: 7, uid: 501, gid: 20, mode: 0o100644)
        return tree(dirNode("/r", own: 0, dev: 1, [
            file, link, sock, bad, other, Node(name: "p", etype: .pattern), Node(name: "o", etype: .otherfs),
            Node(name: "k", etype: .kernfs), Node(name: "e", etype: .err),
        ]))
    }

    static func run(_ t: TestRunner) {
        t("export matches ncdu's layout and key order") {
            let s = try JSONExport.string(sample(), extended: false, version: "9.9", timestamp: 5)
            let expected = """
            [1,2,{"progname":"mcdu","progver":"9.9","timestamp":5},
            [{"name":"/r","dev":1},
            {"name":"q\\"\\n\\u0001","asize":4000,"dsize":4096},
            {"name":"l","asize":4096,"dsize":4096,"ino":9,"hlnkc":true,"nlink":2},
            {"name":"s","notreg":true},
            [{"name":"bad","asize":512,"dsize":512,"read_error":true}],
            [{"name":"mnt","dev":2}],
            {"name":"p","excluded":"pattern"},
            [{"name":"o","excluded":"otherfs"}],
            [{"name":"k","excluded":"kernfs"}],
            {"name":"e","read_error":true}]]

            """
            try expectEqual(s, expected)
        }
        t("extended export adds uid, gid, mode and mtime") {
            let s = try JSONExport.string(sample(), extended: true, version: "1", timestamp: 0)
            try expect(s.contains("\"dsize\":4096,\"uid\":501,\"gid\":20,\"mode\":33188,\"mtime\":7}"))
        }
        t("escaping and open errors") {
            try expectEqual(JSONExport.escape("plain ż"), "plain ż")
            try expectEqual(JSONExport.escape("\\\t\r\u{8}\u{C}\u{7F}"), "\\\\\\t\\r\\b\\f\\u007f")
            do {
                _ = try OutputBuffer.open("/nonexistent-dir/x.json")
                try expect(false, "should throw")
            } catch let e as ExportError {
                try expectEqual(e.description, "Error opening export file: No such file or directory.")
            }
        }
        t("large exports flush in chunks") {
            let root = dirNode("/big")
            for i in 0..<3000 { root.add(fileNode("file-number-\(i)-with-a-long-name", blocks: 1)) }
            let s = try JSONExport.string(tree(root), extended: false, version: "1", timestamp: 0)
            try expect(s.count > 64 * 1024 && s.hasSuffix("]]\n"))
        }
        t("write errors are reported") {
            let out = OutputBuffer(fd: -1, ownsFD: false)
            try out.write("x")
            do {
                try out.flush()
                try expect(false, "should throw")
            } catch let e as ExportError {
                try expect(e.message.hasPrefix("Error writing to file: "))
            }
        }
    }
}
