import Foundation

// The scanned tree and its size accounting (SPEC.md §4).

enum EType: Equatable {
    case dir, reg, nonreg, link, err, pattern, otherfs, kernfs

    /// Shown with a "/" prefix and sorted with directories.
    var isDirectory: Bool { self == .dir || self == .otherfs || self == .kernfs }

    /// Adds its own sizes to its parent directory (links are added once per directory instead).
    var contributesSize: Bool { self == .dir || self == .reg || self == .nonreg }
}

/// Extended information (-e): each field is present only when it was recorded.
struct Ext: Equatable {
    var mtime: UInt64?
    var uid: UInt32?
    var gid: UInt32?
    var mode: UInt16?
}

struct InodeKey: Hashable {
    let dev: UInt64
    let ino: UInt64
}

final class Node {
    var name: String
    weak var parent: Node?
    var etype: EType
    var children: [Node] = []
    var ownBlocks: UInt64 = 0
    var ownSize: UInt64 = 0
    var blocks: UInt64 = 0
    var size: UInt64 = 0
    var sharedBlocks: UInt64 = 0
    var sharedSize: UInt64 = 0
    var items: UInt64 = 0
    var err = false
    var suberr = false
    var dev: UInt64 = 0
    var ino: UInt64 = 0
    var nlink: UInt32 = 0
    var ext: Ext?
    /// Latest mtime of this entry and everything below it (directories), or its own mtime.
    var latestMtime: UInt64?

    init(name: String, etype: EType, ownBlocks: UInt64 = 0, ownSize: UInt64 = 0) {
        self.name = name
        self.etype = etype
        self.ownBlocks = ownBlocks
        self.ownSize = ownSize
        blocks = ownBlocks
        size = ownSize
    }

    func add(_ child: Node) {
        child.parent = self
        children.append(child)
    }

    /// Disk usage in bytes.
    var diskUsage: UInt64 { blocks.multipliedReportingOverflow(by: 512).overflow ? .max : blocks * 512 }

    var hasError: Bool { etype == .dir ? err || suberr : etype == .err }

    /// The "/"-joined path; the root's name is already absolute. Without the root: relative to it.
    func path(withRoot: Bool = true) -> String {
        var parts: [String] = []
        var node: Node? = self
        while let n = node {
            if withRoot || n.parent != nil { parts.append(n.name) }
            node = n.parent
        }
        return Self.join(parts.reversed())
    }

    private static func join(_ parts: [String]) -> String {
        var out = ""
        for part in parts {
            if !out.isEmpty && !out.hasSuffix("/") { out += "/" }
            out += part
        }
        return out
    }

    private static let flags: [EType: Character] = [
        .link: "H", .pattern: "<", .otherfs: ">", .kernfs: "^", .nonreg: "@",
    ]

    /// The one-character flag in front of a row (SPEC.md §4.3).
    var flag: Character {
        guard etype == .dir else { return Self.flags[etype] ?? " " }
        if err { return "!" }
        if suberr { return "." }
        return children.isEmpty ? "e" : " "
    }

    /// Removes this node from its parent and subtracts its totals from every ancestor.
    func detach() {
        guard let p = parent else { return }
        p.children.removeAll { $0 === self }
        parent = nil
        var ancestor: Node? = p
        while let a = ancestor {
            subtractTotals(from: a)
            ancestor = a.parent
        }
    }

    private func subtractTotals(from a: Node) {
        if etype.contributesSize {
            a.blocks -= min(a.blocks, blocks)
            a.size -= min(a.size, size)
        }
        a.items -= min(a.items, 1 + items)
    }
}

/// Nodes are compared by identity: two entries are the same only if they are the same object.
extension Node: Hashable {
    static func == (a: Node, b: Node) -> Bool { a === b }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

infix operator +|: AdditionPrecedence

/// Saturating addition for size sums.
func +| (a: UInt64, b: UInt64) -> UInt64 { Format.saturatingAdd(a, b) }

enum Totals {
    /// Recomputes every cumulative field below `root` (SPEC.md §4.2).
    static func recompute(_ root: Node) {
        var links: [InodeKey: [Node]] = [:]
        sum(root, &links)
        for group in links.values { addHardLinks(group) }
    }

    /// Post-order pass: own sizes plus children, items, sub-errors and latest mtime.
    private static func sum(_ dir: Node, _ links: inout [InodeKey: [Node]]) {
        reset(dir)
        for child in dir.children {
            prepare(child, &links)
            accumulate(child, into: dir)
        }
    }

    private static func reset(_ dir: Node) {
        dir.blocks = dir.ownBlocks
        dir.size = dir.ownSize
        dir.items = 0
        dir.suberr = false
        dir.sharedBlocks = 0
        dir.sharedSize = 0
        dir.latestMtime = dir.ext?.mtime
    }

    private static func prepare(_ child: Node, _ links: inout [InodeKey: [Node]]) {
        if child.etype == .dir { return sum(child, &links) }
        child.blocks = child.ownBlocks
        child.size = child.ownSize
        child.latestMtime = child.ext?.mtime
        if child.etype == .link, let dev = child.parent?.dev {
            links[InodeKey(dev: dev, ino: child.ino), default: []].append(child)
        }
    }

    private static func accumulate(_ child: Node, into dir: Node) {
        dir.items = dir.items +| (1 +| child.items)
        if child.etype.contributesSize {
            dir.blocks = dir.blocks +| child.blocks
            dir.size = dir.size +| child.size
        }
        if child.hasError { dir.suberr = true }
        dir.latestMtime = later(dir.latestMtime, child.latestMtime)
    }

    static func later(_ a: UInt64?, _ b: UInt64?) -> UInt64? {
        guard let a = a else { return b }
        guard let b = b else { return a }
        return max(a, b)
    }

    /// Adds one inode's size once to each directory above its links; shared where links live outside.
    static func addHardLinks(_ group: [Node]) {
        let first = group[0]
        let nlink = effectiveLinkCount(group)
        for (dir, count) in linkCounts(group) {
            dir.blocks = dir.blocks +| first.ownBlocks
            dir.size = dir.size +| first.ownSize
            if count < nlink {
                dir.sharedBlocks = dir.sharedBlocks +| first.ownBlocks
                dir.sharedSize = dir.sharedSize +| first.ownSize
            }
        }
    }

    /// The recorded link count when every link agrees and it covers what was found, else the number found.
    static func effectiveLinkCount(_ group: [Node]) -> Int {
        let recorded = Int(group[0].nlink)
        let consistent = group.allSatisfy { $0.nlink == group[0].nlink }
        return consistent && recorded >= group.count ? recorded : group.count
    }

    /// For every ancestor directory: how many of the group's links are below it.
    static func linkCounts(_ group: [Node]) -> [(Node, Int)] {
        var counts: [ObjectIdentifier: (Node, Int)] = [:]
        for link in group {
            var dir = link.parent
            while let d = dir {
                counts[ObjectIdentifier(d), default: (d, 0)].1 += 1
                dir = d.parent
            }
        }
        return Array(counts.values)
    }

    /// All nodes sharing `node`'s inode (for the info box's links tab), sorted by path.
    static func links(of node: Node, in root: Node) -> [Node] {
        guard node.etype == .link, let dev = node.parent?.dev else { return [] }
        var found: [Node] = []
        collectLinks(root, key: InodeKey(dev: dev, ino: node.ino), into: &found)
        return found.sorted { $0.path(withRoot: false) < $1.path(withRoot: false) }
    }

    private static func collectLinks(_ dir: Node, key: InodeKey, into found: inout [Node]) {
        for child in dir.children {
            if child.etype == .dir { collectLinks(child, key: key, into: &found) }
            if child.etype == .link && child.ino == key.ino && dir.dev == key.dev { found.append(child) }
        }
    }
}
