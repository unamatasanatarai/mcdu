import Foundation

enum ModelTests {
    static func run(_ t: TestRunner) {
        totals(t)
        flags(t)
        hardLinks(t)
        misc(t)
    }

    static func demo() -> Node {
        tree(dirNode("/tmp/demo", [
            dirNode("big", [fileNode("x.bin", blocks: 4096)]),
            fileNode("a.bin", blocks: 2048),
            dirNode("empty"),
        ]))
    }

    static func totals(_ t: TestRunner) {
        t("totals sum own sizes, children and items") {
            let root = demo()
            try expectEqual(root.blocks, 6144)
            try expectEqual(root.size, 6144 * 512)
            try expectEqual(root.diskUsage, 3 * 1024 * 1024)
            try expectEqual(root.items, 4)
            try expectEqual(root.children[0].items, 1)
            try expectEqual(root.children[0].blocks, 4096)
        }
        t("specials count as items but add no size; nonreg adds size") {
            let root = tree(dirNode("/r", own: 1, [
                Node(name: "p", etype: .pattern), Node(name: "o", etype: .otherfs),
                Node(name: "k", etype: .kernfs), Node(name: "e", etype: .err),
                fileNode("sock", blocks: 2, .nonreg),
            ]))
            try expectEqual(root.blocks, 3)
            try expectEqual(root.items, 5)
        }
        t("recompute is idempotent and resets stale values") {
            let root = demo()
            root.blocks = 1
            root.sharedBlocks = 9
            Totals.recompute(root)
            Totals.recompute(root)
            try expectEqual(root.blocks, 6144)
            try expectEqual(root.sharedBlocks, 0)
        }
        t("latest mtime propagates up from files and dirs") {
            let f = fileNode("f", blocks: 1)
            f.ext = Ext(mtime: 500)
            let sub = dirNode("sub", [f])
            sub.ext = Ext(mtime: 100)
            let root = dirNode("/r", [sub, fileNode("g", blocks: 1)])
            root.ext = Ext(mtime: 200)
            _ = tree(root)
            try expectEqual(root.latestMtime, 500)
            try expectEqual(sub.latestMtime, 500)
            try expectEqual(Totals.later(nil, 3), 3)
            try expectEqual(Totals.later(4, nil), 4)
            try expectEqual(Totals.later(nil, nil), nil)
        }
    }

    static func flags(_ t: TestRunner) {
        t("flag characters follow SPEC §4.3") {
            let errDir = dirNode("bad", [fileNode("x", blocks: 1)])
            errDir.err = true
            let root = tree(dirNode("/r", [
                dirNode("parent", [errDir]), dirNode("empty"), dirNode("full", [fileNode("f", blocks: 1)]),
                linkNode("l", ino: 1, nlink: 2, blocks: 1), Node(name: "p", etype: .pattern),
                Node(name: "o", etype: .otherfs), Node(name: "k", etype: .kernfs), fileNode("s", blocks: 0, .nonreg),
                fileNode("f", blocks: 1), Node(name: "e", etype: .err),
            ]))
            try expectEqual(root.children.map { $0.flag }, [".", "e", " ", "H", "<", ">", "^", "@", " ", " "])
            try expectEqual(errDir.flag, "!")
            try expect(root.suberr && root.children[0].suberr)
        }
        t("an err entry marks its parent with a sub-error") {
            let root = tree(dirNode("/r", [dirNode("d", [Node(name: "e", etype: .err)])]))
            try expectEqual(root.children[0].flag, ".")
            try expect(root.suberr)
        }
        t("EType helpers") {
            try expect(EType.dir.isDirectory && EType.otherfs.isDirectory && EType.kernfs.isDirectory)
            try expect(!EType.reg.isDirectory && !EType.pattern.isDirectory)
            try expect(EType.nonreg.contributesSize && !EType.link.contributesSize && !EType.err.contributesSize)
        }
    }

    static func hardLinks(_ t: TestRunner) {
        t("links inside one dir count once, no shared size") {
            let d1 = dirNode("d1", [linkNode("a", ino: 7, nlink: 2, blocks: 100), linkNode("b", ino: 7, nlink: 2, blocks: 100)])
            let root = tree(dirNode("/r", [d1]))
            try expectEqual(d1.blocks, 100)
            try expectEqual(d1.sharedBlocks, 0)
            try expectEqual(root.blocks, 100)
            try expectEqual(root.items, 3)
        }
        t("links across dirs are shared in each dir, unique at the common parent") {
            let d1 = dirNode("d1", [linkNode("a", ino: 7, nlink: 2, blocks: 100)])
            let d2 = dirNode("d2", [linkNode("b", ino: 7, nlink: 2, blocks: 100)])
            let root = tree(dirNode("/r", [d1, d2]))
            try expectEqual(d1.blocks, 100)
            try expectEqual(d1.sharedBlocks, 100)
            try expectEqual(d2.sharedSize, 100 * 512)
            try expectEqual(root.blocks, 100)
            try expectEqual(root.sharedBlocks, 0)
        }
        t("links outside the tree make the root share the size") {
            let root = tree(dirNode("/r", [linkNode("a", ino: 7, nlink: 3, blocks: 10), linkNode("b", ino: 7, nlink: 3, blocks: 10)]))
            try expectEqual(root.blocks, 10)
            try expectEqual(root.sharedBlocks, 10)
        }
        t("inconsistent or too small link counts fall back to the number found") {
            let group = [linkNode("a", ino: 1, nlink: 2, blocks: 1), linkNode("b", ino: 1, nlink: 5, blocks: 1)]
            try expectEqual(Totals.effectiveLinkCount(group), 2)
            let small = [linkNode("a", ino: 1, nlink: 1, blocks: 1), linkNode("b", ino: 1, nlink: 1, blocks: 1)]
            try expectEqual(Totals.effectiveLinkCount(small), 2)
            let ok = [linkNode("a", ino: 1, nlink: 4, blocks: 1)]
            try expectEqual(Totals.effectiveLinkCount(ok), 4)
        }
        t("different devices keep same inode numbers apart") {
            let d1 = dirNode("d1", dev: 1, [linkNode("a", ino: 7, nlink: 2, blocks: 100)])
            let d2 = dirNode("d2", dev: 2, [linkNode("b", ino: 7, nlink: 2, blocks: 100)])
            let root = tree(dirNode("/r", [d1, d2]))
            try expectEqual(root.blocks, 200)
        }
        t("links(of:) lists every link of the inode sorted by path") {
            let b = linkNode("b", ino: 7, nlink: 3, blocks: 1)
            let a = linkNode("a", ino: 7, nlink: 3, blocks: 1)
            let root = tree(dirNode("/r", [dirNode("z", [b]), a, linkNode("other", ino: 8, nlink: 2, blocks: 1)]))
            try expectEqual(Totals.links(of: b, in: root).map { $0.path(withRoot: false) }, ["a", "z/b"])
            try expectEqual(Totals.links(of: root, in: root).count, 0)
        }
    }

    static func misc(_ t: TestRunner) {
        t("paths with and without the root") {
            let f = fileNode("f", blocks: 1)
            let slashRoot = dirNode("/", [dirNode("usr", [f])])
            try expectEqual(f.path(), "/usr/f")
            try expectEqual(f.path(withRoot: false), "usr/f")
            let g = fileNode("g", blocks: 1)
            let tmpRoot = dirNode("/tmp/x", [g])
            try expectEqual(g.path(), "/tmp/x/g")
            try expectEqual(slashRoot.path(), "/")
            try expectEqual(tmpRoot.path(withRoot: false), "")
        }
        t("detach removes a node and subtracts its totals") {
            let root = demo()
            let big = root.children[0]
            big.children[0].detach()
            try expectEqual(big.blocks, 0)
            try expectEqual(root.blocks, 2048)
            try expectEqual(root.items, 3)
            root.children[1].detach()
            try expectEqual(root.blocks, 0)
            try expectEqual(root.children.map { $0.name }, ["big", "empty"])
            root.detach()
            let link = linkNode("l", ino: 1, nlink: 2, blocks: 5)
            let holder = tree(dirNode("/h", [link]))
            link.detach()
            try expectEqual(holder.items, 0)
        }
        t("disk usage saturates") {
            let n = fileNode("huge", blocks: .max, size: 0)
            try expectEqual(n.diskUsage, .max)
            try expectEqual(UInt64.max +| 1, .max)
        }
    }
}
