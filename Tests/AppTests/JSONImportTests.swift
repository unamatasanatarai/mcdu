import Darwin
import Foundation

enum JSONImportTests {
    static func parse(_ json: String, extended: Bool = false) throws -> Node {
        try JSONImport.parse(JSONParser(fd: -1, head: Array(json.utf8)), extended: extended)
    }

    /// The error message for `json`, or "<no error>".
    static func error(_ json: String) -> String {
        do {
            _ = try parse(json)
            return "<no error>"
        } catch {
            return "\(error)"
        }
    }

    static func wrap(_ items: String) -> String { "[1,2,{},[{\"name\":\"/r\"}" + items + "]]" }

    static func run(_ t: TestRunner) {
        mapping(t)
        strings(t)
        errors(t)
        files(t)
    }

    static func mapping(_ t: TestRunner) {
        t("round trip through export and import is lossless") {
            let original = try JSONExport.string(JSONExportTests.sample(), extended: true, version: "1", timestamp: 0)
            let body = String(original.drop { $0 != "\n" })
            let again = try JSONExport.string(try parse("[1,2,{}," + body, extended: true), extended: true, version: "1", timestamp: 0)
            try expectEqual(again, original)
        }
        t("keys map to entry types like ncdu") {
            let root = try parse(wrap("""
            ,{"name":"o1","excluded":"otherfs"},{"name":"o2","excluded":"othfs"},[{"name":"k","excluded":"kernfs"}],
            {"name":"f","excluded":"frmlnk"},{"name":"p","excluded":"pattern"},{"name":"h","hlnkc":true,"ino":3},
            {"name":"n","nlink":3},{"name":"s","notreg":true},{"name":"e","read_error":true},
            [{"name":"d","nlink":5,"read_error":true}],{"name":"plain","hlnkc":false,"notreg":false,"read_error":false}
            """))
            let types = root.children.map { $0.etype }
            try expectEqual(types, [.otherfs, .otherfs, .kernfs, .pattern, .pattern, .link, .link, .nonreg, .err, .dir, .reg])
            try expectEqual(root.children[5].nlink, 0)
            try expectEqual(root.children[5].ino, 3)
            try expect(root.children[9].err && root.suberr)
        }
        t("sizes, devices and extended fields") {
            let json = """
            [1,0,{"progname":"x","nested":{"a":[1,{"b":null}]}},
            [{"name":"/r","dev":7,"asize":10,"dsize":1023,"mtime":5},
             {"name":"f","asize":100,"dsize":4096,"uid":1,"gid":2,"mode":33188,"mtime":99.75},
             [{"name":"sub"},{"name":"l","hlnkc":true,"ino":1,"nlink":2,"dsize":512}],
             [{"name":"mnt","dev":8}]],
            "trailing",[1,2]]
            """
            let root = try parse(json, extended: true)
            try expectEqual(root.ownBlocks, 1)
            try expectEqual(root.ownSize, 10)
            try expectEqual(root.children[1].dev, 7)
            try expectEqual(root.children[1].children[0].dev, 7)
            try expectEqual(root.children[2].dev, 8)
            try expectEqual(root.children[0].ext, Ext(mtime: 99, uid: 1, gid: 2, mode: 33188))
            try expectEqual(root.latestMtime, 99)
            try expectEqual(root.blocks, 1 + 8 + 1)
            try expect(try parse(json).children[0].ext == nil)
            try expect(try parse(wrap(",{\"name\":\"x\"}"), extended: true).children[0].ext == nil)
        }
        t("whitespace, key order and unknown keys") {
            let root = try parse(" [ 1 ,\n 2 , { } ,\r\n\t[ { \"dsize\" : 512 , \"zz\" : -1.5e+3 , \"name\" : \"/r\" } ,\n { \"x\":true,\"y\":false,\"name\":\"a\",\"z\":\"s\" } ] ] \n")
            try expectEqual(root.ownBlocks, 1)
            try expectEqual(root.children.map { $0.name }, ["a"])
            try expectEqual(JSONImport.excludedType(Array("othfs".utf8)), .otherfs)
        }
    }

    static func strings(_ t: TestRunner) {
        t("string escapes, unicode and surrogate pairs") {
            let root = try parse(wrap(#",{"name":"q\"\\\/\b\f\n\r\t\u0041\u017c\uD83D\uDE00 raw ż\u007f"}"#))
            try expectEqual(root.children[0].name, "q\"\\/\u{8}\u{C}\n\r\tAż😀 raw ż\u{7F}")
        }
        t("string errors") {
            try expectEqual(error(wrap(#",{"name":"\uDC00"}"#)), "Error importing file on line 1:39: Unexpected low surrogate.")
            try expectEqual(error(wrap(#",{"name":"\uD800\u0041"}"#)), "Error importing file on line 1:45: Invalid low surrogate.")
            try expectEqual(error(wrap(#",{"name":"\uD800x"}"#)), "Error importing file on line 1:40: invalid JSON.")
            try expectEqual(error(wrap(#",{"name":"\u00G0"}"#)), "Error importing file on line 1:38: invalid hex digit.")
            try expectEqual(error(wrap(",{\"name\":\"a\tb\"}")), "Error importing file on line 1:35: invalid character in string.")
            try expectEqual(error(wrap(",{\"name\":1}")), "Error importing file on line 1:33: expected string.")
            let long = String(repeating: "x", count: 32 * 1024)
            try expectEqual(error(wrap(",{\"name\":\"\(long)\"}")), "Error importing file on line 1:32802: too long file name.")
        }
    }

    static func errors(_ t: TestRunner) {
        t("structure errors with ncdu's positions") {
            let cases: [(String, String)] = [
                ("{       ", "1:2: expected array"),
                ("[x      ", "1:3: expected number"),
                ("[2,0,{},[{\"name\":\"/\"}]]", "1:3: incompatible major format version"),
                ("[1]     ", "1:4: expected array element"),
                ("[1,0,[]]", "1:7: expected object"),
                ("[1,0,{},{\"name\":\"/\"}]", "1:10: parent item must be a directory"),
                ("[1,0,{},3]", "1:10: expected object or array"),
                ("[1,0,{},[{\"asize\":1}]]", "1:21: missing \"name\" field"),
                ("[1,0,{},[{\"name\":\"/\",\"name\":\"b\"}]]", "1:29: duplicate key"),
                ("[1,0,{},[{\"name\":\"/\"}]] x", "1:26: trailing garbage"),
                ("[1,0,{},[{\"name\":\"/\"},[{\"name\":\"p\",\"excluded\":\"pattern\"},{\"name\":\"x\"}]]]", "1:58: unexpected contents in an excluded directory"),
                ("[1,0,{},[{\"name\":\"/\",\"asize\":99999999999999999999}]]", "1:50: integer out of range"),
                ("[1,0,{},[{\"name\":\"/\",\"mode\":65536}]]", "1:34: integer out of range"),
                ("[1,0,{},[{\"name\":\"/\",\"hlnkc\":1}]]", "1:31: expected boolean"),
                ("[1,0,{},[{\"name\":\"/\",\"hlnkc\":tru}]]", "1:34: invalid JSON"),
                ("[1,0,{},[{\"name\":\"/\" \"a\":1}]]", "1:23: invalid JSON"),
                ("[1,0,{},[{,\"name\":\"/\"}]]", "1:12: invalid JSON"),
                ("[1,0,{},[{\"name\" \"/\"}]]", "1:19: invalid JSON"),
                ("[1,0,{},[{\"name\":\"/\",\"x\":@}]]", "1:27: invalid JSON"),
                ("[1,0,{},[{\"name\":\"/\"}{\"name\":\"a\"}]]", "1:23: invalid JSON"),
                ("[1,0,{},[{\"name\":\"/\"},,]]", "1:24: expected object or array"),
                ("[1,0,{},\n\n  [{\"name\":\"/\",\"x\":[1 2]}]]", "3:24: invalid JSON"),
                ("[1,0,{\"a\":1", "1:11: invalid JSON")  // ncdu itself crashes here,
            ]
            for (json, expected) in cases {
                try expectEqual(error(json), "Error importing file on line " + expected + ".", json)
            }
            try expectEqual(error("[1,0,{},[{\"name\":\"/\"}],0]"), "<no error>")
        }
    }

    static func files(_ t: TestRunner) {
        t("load reads files and standard-input style streams in chunks") {
            try withTempDir { dir in
                let root = dirNode("/big")
                for i in 0..<5000 { root.add(fileNode("entry-\(i)-\(String(repeating: "n", count: 20))", blocks: UInt64(i))) }
                let path = dir.appendingPathComponent("big.json").path
                let out = try OutputBuffer.open(path)
                try JSONExport.write(tree(root), to: out, extended: false)
                try out.close()
                let loaded = try JSONImport.load(path, extended: false)
                try expectEqual(loaded.children.count, 5000)
                try expectEqual(loaded.blocks, root.blocks)
            }
        }
        t("load errors") {
            try withTempDir { dir in
                func loadError(_ path: String) -> String {
                    do { _ = try JSONImport.load(path, extended: false); return "<no error>" } catch { return "\(error)" }
                }
                let missing = dir.appendingPathComponent("missing").path
                try expectEqual(loadError(missing), "Error reading file '\(missing)': No such file or directory.")
                let short = dir.appendingPathComponent("short")
                try Data("[1]".utf8).write(to: short)
                try expectEqual(loadError(short.path), "Error reading file '\(short.path)': Unexpected end of file.")
                let binary = dir.appendingPathComponent("bin")
                try Data(JSONImport.binarySignature + [0, 0]).write(to: binary)
                try expectEqual(loadError(binary.path), "Error reading file '\(binary.path)': binary and zstd-compressed exports are not supported.")
                let zstd = dir.appendingPathComponent("zst")
                try Data(JSONImport.zstdMagic + [0, 0, 0, 0, 0]).write(to: zstd)
                try expect(loadError(zstd.path).hasSuffix("not supported."))
                try expectEqual(loadError(dir.path), "Error reading file '\(dir.path)': Is a directory.")
                try expectEqual(try JSONImport.openInput("-"), STDIN_FILENO)
                JSONImport.closeInput(STDIN_FILENO)
                try expectEqual(fcntl(STDIN_FILENO, F_GETFD), 0, "stdin stays open")
                let fd = open(dir.path, O_RDONLY)
                defer { close(fd) }
                do {
                    _ = try JSONImport.parse(JSONParser(fd: fd, head: []), extended: false)
                    try expect(false, "should throw")
                } catch let e as ImportError {
                    try expectEqual(e.message, "Error importing file on line 1:1: not a file.")
                }
            }
        }
    }
}
