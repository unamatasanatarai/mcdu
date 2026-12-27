import Foundation

typealias TestRunner = (String, () throws -> Void) -> Void

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func expect(_ condition: Bool, _ message: @autoclosure () -> String = "expectation failed",
            file: StaticString = #file, line: UInt = #line) throws {
    if !condition { throw TestFailure(description: "\(message()) (\(file):\(line))") }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "",
                               file: StaticString = #file, line: UInt = #line) throws {
    if actual != expected {
        throw TestFailure(description: "\(message) expected <\(expected)> got <\(actual)> (\(file):\(line))")
    }
}

/// A fresh empty directory under the temp dir, removed (after restoring permissions) when `body` returns.
func withTempDir(_ body: (URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcdu-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer {
        _ = try? Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: ["-R", "u+rwx", dir.path]).waitUntilExit()
        try? FileManager.default.removeItem(at: dir)
    }
    try body(dir)
}

// MARK: In-memory tree builders

func dirNode(_ name: String, own: UInt64 = 0, dev: UInt64 = 1, _ children: [Node] = []) -> Node {
    let d = Node(name: name, etype: .dir, ownBlocks: own, ownSize: own * 512)
    d.dev = dev
    for c in children { d.add(c) }
    return d
}

func fileNode(_ name: String, blocks: UInt64, size: UInt64? = nil, _ etype: EType = .reg) -> Node {
    Node(name: name, etype: etype, ownBlocks: blocks, ownSize: size ?? blocks * 512)
}

func linkNode(_ name: String, ino: UInt64, nlink: UInt32, blocks: UInt64) -> Node {
    let n = Node(name: name, etype: .link, ownBlocks: blocks, ownSize: blocks * 512)
    n.ino = ino
    n.nlink = nlink
    return n
}

func tree(_ root: Node) -> Node {
    Totals.recompute(root)
    return root
}
