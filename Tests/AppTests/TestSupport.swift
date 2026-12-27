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
