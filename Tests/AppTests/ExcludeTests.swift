import Foundation

enum ExcludeTests {
    static let rules = ExcludeRules(["/foo/bar", "/foo/qoo/", "/foo/qoo", "/foo/qoo/", "/f??/xyz", "/f??/xyz/",
                                     "/*o/somefile", "/a??/okay", "/roo?", "/root/", "excluded", "somefile/",
                                     "o*y/not[o]kay", "/", ""])

    static func check(_ level: ExcludeLevel, _ expected: [(String, ExcludeMatch?)]) throws {
        for (name, result) in expected { try expectEqual(rules.match(name, in: level), result, name) }
    }

    static func run(_ t: TestRunner) {
        t("SPEC §6 vectors at /") {
            try check(rules.level(forRoot: "/"), [("a", nil), ("excluded", .always), ("somefile", .dirOnly), ("root", .always)])
        }
        t("SPEC §6 vectors at /foo and /foo/okay") {
            let foo: [(String, ExcludeMatch?)] = [("root", nil), ("bar", .always), ("qoo", .always), ("xyz", .always),
                                                  ("okay", nil), ("somefile", .always)]
            try check(rules.level(forRoot: "/foo"), foo)
            try check(rules.level(forRoot: "/foo/"), foo)
            let okay = rules.enter("okay", from: rules.level(forRoot: "/foo"))
            try check(okay, [("bar", nil), ("xyz", nil), ("notokay", .always)])
        }
        t("SPEC §6 vectors at /somedir/somewhere(/okay)") {
            let b0 = rules.level(forRoot: "/somedir/somewhere")
            try check(b0, [("a", nil), ("excluded", .always), ("root", nil), ("okay", nil)])
            try check(rules.enter("okay", from: b0), [("excluded", .always), ("okay", nil), ("notokay", .always)])
        }
        t("pattern parsing") {
            let n = try PatternNode.chain("foo*/bar.zig").unwrap()
            try expect(n.isDir && !n.literal && n.text == "foo*")
            let sub = try n.next.unwrap()
            try expect(!sub.isDir && sub.literal && sub.next == nil)
            try expect(try PatternNode.chain("a/").unwrap().isDir)
            try expect(PatternNode.chain("") == nil)
            try expect(!PatternNode(text: "a\\*", isDir: false, next: nil).literal)
            try expect(ExcludeRules([]).isEmpty && !rules.isEmpty)
        }
        t("wildcards never cross a slash") {
            let r = ExcludeRules(["a*b"])
            try expectEqual(r.match("axxb", in: r.level(forRoot: "/x")), .always)
            let inside = r.enter("a", from: r.level(forRoot: "/x"))
            try expect(inside.nodes.isEmpty)
            try expectEqual(r.match("b", in: inside), nil)
        }
    }
}
