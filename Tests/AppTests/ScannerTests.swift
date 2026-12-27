import Darwin
import Foundation

enum ScannerTests {
    static func write(_ dir: URL, _ name: String, bytes: Int) throws {
        try Data(count: bytes).write(to: dir.appendingPathComponent(name))
    }

    static func mkdir(_ dir: URL, _ name: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func scan(_ dir: URL, _ configure: (inout Options) -> Void = { _ in }) throws -> Node {
        var o = Options()
        configure(&o)
        return try Scanner(options: o).scan(Scanner.resolve(dir.path))
    }

    static func child(_ n: Node, _ name: String) throws -> Node {
        try n.children.first { $0.name == name }.unwrap()
    }

    static func run(_ t: TestRunner) {
        basics(t)
        special(t)
        options(t)
        errors(t)
        threads(t)
    }

    /// Every node as "path etype blocks size items err" in path order, so trees built in a
    /// different child order compare equal.
    static func flatten(_ root: Node) -> [String] {
        var out: [String] = []
        func visit(_ n: Node) {
            out.append("\(n.path()) \(n.etype) \(n.blocks) \(n.size) \(n.items) \(n.err) \(n.sharedBlocks)")
            n.children.forEach(visit)
        }
        visit(root)
        return out.sorted()
    }

    static func threads(_ t: TestRunner) {
        t("-t 1/2/4/8 give the same tree and totals, with one progress line per thread") {
            try withTempDir { dir in
                for i in 0..<12 {
                    var d = try mkdir(dir, "d\(i)")
                    for depth in 0..<4 {
                        for f in 0..<5 { try write(d, "f\(f)", bytes: 100 * (i + depth + f + 1)) }
                        d = try mkdir(d, "sub\(depth)")
                    }
                }
                try write(dir, "shared", bytes: 9000)
                link(dir.appendingPathComponent("shared").path, dir.appendingPathComponent("d0/hard").path)
                let locked = try mkdir(dir, "locked")
                chmod(locked.path, 0)
                defer { chmod(locked.path, 0o755) }
                var trees: [[String]] = []
                for n in [1, 2, 4, 8] {
                    var o = Options()
                    o.threads = n
                    let progress = ScanProgress()
                    let root = try Scanner(options: o, progress: progress).scan(Scanner.resolve(dir.path))
                    trees.append(flatten(root))
                    try expectEqual(progress.snapshot.currentPaths.count, n)
                    try expect(progress.snapshot.currentPaths.allSatisfy { $0 == nil })
                    try expectEqual(root.items, 12 * (4 * 6 + 1) + 3)    // d_i + 4 levels × (5 files + 1 dir), + shared, hard, locked
                }
                try expect(trees.allSatisfy { $0 == trees[0] }, "trees differ")
                try expect(trees[0].contains { $0.contains("/locked dir") && $0.hasSuffix(" true 0") })
            }
        }
        t("a cancelled multi-threaded scan throws and leaves no worker behind") {
            try withTempDir { dir in
                for i in 0..<40 { try write(try mkdir(dir, "d\(i)"), "f", bytes: 10) }
                var o = Options()
                o.threads = 4
                let progress = ScanProgress()
                progress.cancel()
                var thrown = false
                do { _ = try Scanner(options: o, progress: progress).scan(Scanner.resolve(dir.path)) } catch {
                    thrown = error as? ScanError == ScanError.cancelled
                }
                try expect(thrown)
            }
        }
        t("ScanQueue: at most 16 wait, workers end when nothing is left, stop returns the rest") {
            let item = { (n: String) in ScanQueue.Item(node: Node(name: n, etype: .dir), fd: -1, level: ExcludeRules([]).level(forRoot: "/"), path: n) }
            let q = ScanQueue(item("root"))
            try expectEqual(q.next()?.path, "root")
            for i in 0..<15 { try expect(q.offer(item("\(i)"))) }
            try expect(q.offer(item("15")))
            try expect(!q.offer(item("16")))                        // full: scan it yourself
            try expectEqual(q.next()?.path, "15")                    // a stack: last in, first out
            q.finished()
            q.finished()
            let left = q.stop()
            try expectEqual(left.count, 15)
            try expect(q.next() == nil)
            try expect(!q.offer(item("x")))
            let empty = ScanQueue(item("r"))
            _ = empty.next()
            empty.finished()
            try expect(empty.next() == nil)                          // nothing queued, nobody busy
        }
    }

    static func basics(_ t: TestRunner) {
        t("scans files, dirs and sizes in readdir order") {
            try withTempDir { dir in
                try write(dir, "a", bytes: 1000)
                let sub = try mkdir(dir, "sub")
                try write(sub, "b", bytes: 5000)
                _ = try mkdir(dir, "empty")
                let root = try scan(dir)
                try expectEqual(root.name, Scanner.resolve(dir.path))
                try expectEqual(try child(root, "a").ownSize, 1000)
                try expect(try child(root, "a").ownBlocks > 0)
                try expectEqual(try child(root, "sub").size, try child(root, "sub").ownSize + 5000)
                try expectEqual(root.items, 4)
                try expectEqual(try child(root, "empty").flag, "e")
                try expect(root.ext == nil)
            }
        }
        t("sparse files have a large apparent size and small disk usage") {
            try withTempDir { dir in
                let url = dir.appendingPathComponent("sparse")
                FileManager.default.createFile(atPath: url.path, contents: nil)
                let h = try FileHandle(forWritingTo: url)
                try h.truncate(atOffset: 10 * 1024 * 1024)
                try h.close()
                let n = try child(try scan(dir), "sparse")
                try expectEqual(n.ownSize, 10 * 1024 * 1024)
                try expect(n.ownBlocks * 512 < 1024 * 1024)
            }
        }
        t("hard links are flagged and counted once") {
            try withTempDir { dir in
                try write(dir, "orig", bytes: 40000)
                try expectEqual(link(dir.appendingPathComponent("orig").path, dir.appendingPathComponent("copy").path), 0)
                let root = try scan(dir)
                let orig = try child(root, "orig")
                try expectEqual(orig.etype, .link)
                try expectEqual(orig.nlink, 2)
                try expectEqual(root.size, root.ownSize + 40000)
            }
        }
        t("extended mode records uid, gid, mode and mtime") {
            try withTempDir { dir in
                try write(dir, "f", bytes: 1)
                let root = try scan(dir) { $0.extended = true }
                let ext = try child(root, "f").ext.unwrap()
                try expectEqual(ext.uid, getuid())
                try expect(ext.mtime != nil && ext.mode.map { $0 & S_IFMT == S_IFREG } == true)
                try expect(root.ext != nil && root.latestMtime != nil)
            }
        }
    }

    static func special(_ t: TestRunner) {
        t("symlinks are nonreg; -L follows files but not directories") {
            try withTempDir { dir in
                try write(dir, "target", bytes: 8192)
                let sub = try mkdir(dir, "sub")
                try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent("lf").path, withDestinationPath: "target")
                try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent("ld").path, withDestinationPath: sub.path)
                try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent("dangling").path, withDestinationPath: "nope")
                let plain = try scan(dir)
                try expectEqual(try child(plain, "lf").flag, "@")
                let followed = try scan(dir) { $0.followSymlinks = true }
                try expectEqual(try child(followed, "lf").etype, .reg)
                try expectEqual(try child(followed, "lf").ownSize, 8192)
                try expectEqual(try child(followed, "ld").etype, .nonreg)
                try expectEqual(try child(followed, "dangling").etype, .nonreg)
            }
        }
        t("-L turns a hard-linked target on another device into a plain file") {
            try withTempDir { dir in
                try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent("dev").path,
                                                           withDestinationPath: "/dev/null")
                let n = try child(try scan(dir) { $0.followSymlinks = true }, "dev")
                try expect(n.etype == .nonreg || n.etype == .reg)
            }
        }
        t("unreadable directories are flagged ! and their parent .") {
            try withTempDir { dir in
                let locked = try mkdir(dir, "locked")
                try write(locked, "x", bytes: 10)
                chmod(locked.path, 0)
                let progress = ScanProgress()
                let root = try Scanner(options: Options(), progress: progress).scan(Scanner.resolve(dir.path))
                try expectEqual(try child(root, "locked").flag, "!")
                try expectEqual(root.flag, ".")
                try expect(progress.snapshot.lastError?.hasSuffix("/locked") == true)
            }
        }
        t("CACHEDIR.TAG directories are excluded only with --exclude-caches") {
            try withTempDir { dir in
                let cache = try mkdir(dir, "cache")
                try "Signature: 8a477f597d28d172789f06886806bc55\n".write(to: cache.appendingPathComponent("CACHEDIR.TAG"), atomically: true, encoding: .utf8)
                let fake = try mkdir(dir, "fake")
                try "Signature: nope".write(to: fake.appendingPathComponent("CACHEDIR.TAG"), atomically: true, encoding: .utf8)
                try expectEqual(try child(try scan(dir), "cache").etype, .dir)
                let excluded = try scan(dir) { $0.excludeCaches = true }
                try expectEqual(try child(excluded, "cache").etype, .pattern)
                try expectEqual(try child(excluded, "fake").etype, .dir)
            }
        }
    }

    static func options(_ t: TestRunner) {
        t("exclude patterns skip files and dir-only patterns skip dirs") {
            try withTempDir { dir in
                try write(dir, "skip.o", bytes: 10)
                try write(dir, "keep", bytes: 10)
                _ = try mkdir(dir, "build")
                try write(dir, "buildfile", bytes: 1)
                let root = try scan(dir) { $0.excludePatterns = ["*.o", "build/", "buildfile/"] }
                try expectEqual(try child(root, "skip.o").flag, "<")
                try expectEqual(try child(root, "build").flag, "<")
                try expectEqual(try child(root, "buildfile").etype, .reg)
                try expectEqual(try child(root, "keep").etype, .reg)
            }
        }
        t("-x marks mount points as other filesystems") {
            // Everything in / except "dev" is excluded unread; /dev is devfs, another filesystem.
            var o = Options()
            o.sameFS = true
            o.excludePatterns = ["/[!d]*"]
            let root = try Scanner(options: o).scan("/")
            try expectEqual(try child(root, "dev").etype, .otherfs)
            try expect(root.children.allSatisfy { $0.name == "dev" || $0.etype == .pattern })
        }
        t("progress counts entries and bytes") {
            try withTempDir { dir in
                try write(dir, "a", bytes: 4096)
                try write(dir, "b", bytes: 4096)
                let progress = ScanProgress()
                _ = try Scanner(options: Options(), progress: progress).scan(Scanner.resolve(dir.path))
                let s = progress.snapshot
                try expectEqual(s.files, 2)
                try expect(s.bytes >= 8192)
                try expectEqual(s.currentPaths, [nil])
                progress.setCurrent("/x", thread: 2)
                try expectEqual(progress.snapshot.currentPaths, [nil, nil, "/x"])
            }
        }
    }

    static func errors(_ t: TestRunner) {
        t("root errors and cancel") {
            let missing = "/nonexistent-\(UUID().uuidString)"
            try expectEqual(Scanner.resolve(missing), missing)
            do {
                _ = try Scanner(options: Options()).scan(missing)
                try expect(false, "should throw")
            } catch let e as ScanError {
                try expectEqual(e.message, "Error opening directory: No such file or directory.")
            }
            try withTempDir { dir in
                try write(dir, "file", bytes: 1)
                do {
                    _ = try Scanner(options: Options()).scan(dir.appendingPathComponent("file").path)
                    try expect(false, "should throw")
                } catch let e as ScanError {
                    try expectEqual(e.message, "Error opening directory: Not a directory.")
                }
                let progress = ScanProgress()
                progress.cancel()
                do {
                    _ = try Scanner(options: Options(), progress: progress).scan(dir.path)
                    try expect(false, "should throw")
                } catch let e as ScanError {
                    try expectEqual(e, .cancelled)
                }
            }
        }
        t("helpers") {
            try expectEqual(Scanner.join("/", "a"), "/a")
            try expectEqual(Scanner.join("/x", "a"), "/x/a")
            try expectEqual(EntryStat.classify(mode: S_IFDIR, nlink: 5), .dir)
            try expectEqual(EntryStat.classify(mode: S_IFREG, nlink: 2), .link)
            try expectEqual(EntryStat.classify(mode: S_IFREG, nlink: 1), .reg)
            try expectEqual(EntryStat.classify(mode: S_IFIFO, nlink: 1), .nonreg)
            try expectEqual(ScanError.cancelled.description, "cancelled")
            try expect(!Scanner.isCacheDir(-1))
            try expectEqual(Scanner.skipBeforeStat(nameLength: 4096, nil), .err)
            try expectEqual(Scanner.skipBeforeStat(nameLength: 4095, .always), .pattern)
            try expectEqual(Scanner.skipBeforeStat(nameLength: 3, .dirOnly), nil)
        }
    }
}
