import Darwin

// Exclude patterns, ncdu ≥ 2.2 semantics (SPEC.md §6).

/// One path component of a pattern; `next` is the component below it.
final class PatternNode {
    let text: String
    let literal: Bool
    /// The component is followed by "/" (more components or a trailing slash): it only matches directories.
    let isDir: Bool
    let next: PatternNode?

    init(text: String, isDir: Bool, next: PatternNode?) {
        self.text = text
        self.isDir = isDir
        self.next = next
        literal = !text.contains { "[*?\\".contains($0) }
    }

    func matches(_ name: String) -> Bool {
        literal ? text == name : fnmatch(text, name, 0) == 0
    }

    /// Builds the component chain of `pattern` (leading "/"s already handled by the caller).
    static func chain(_ pattern: String) -> PatternNode? {
        let parts = pattern.split(separator: "/").map(String.init)
        let trailing = pattern.hasSuffix("/")
        var next: PatternNode?
        for (i, part) in parts.enumerated().reversed() {
            next = PatternNode(text: part, isDir: i < parts.count - 1 || trailing, next: next)
        }
        return next
    }
}

enum ExcludeMatch: Equatable {
    /// Excluded only if the entry is a directory.
    case dirOnly
    /// Excluded whatever it is.
    case always
}

/// The pattern components to try against the entries of one directory.
struct ExcludeLevel {
    var nodes: [PatternNode] = []
}

struct ExcludeRules {
    private var anchored: [PatternNode] = []
    private var unanchored: [PatternNode] = []

    init(_ patterns: [String]) {
        for pattern in patterns {
            let isAnchored = pattern.hasPrefix("/")
            guard let node = PatternNode.chain(String(pattern.drop { $0 == "/" })) else { continue }
            if isAnchored { anchored.append(node) } else { unanchored.append(node) }
        }
    }

    var isEmpty: Bool { anchored.isEmpty && unanchored.isEmpty }

    /// The level for the entries of the directory at absolute `path`.
    func level(forRoot path: String) -> ExcludeLevel {
        var level = ExcludeLevel(nodes: anchored)
        for component in path.split(separator: "/") {
            level = enter(String(component), from: level)
        }
        return level
    }

    /// Whether `name` (an entry of the directory `level` belongs to) is excluded.
    func match(_ name: String, in level: ExcludeLevel) -> ExcludeMatch? {
        var result: ExcludeMatch?
        for node in level.nodes + unanchored where node.next == nil && node.matches(name) {
            if !node.isDir { return .always }
            result = .dirOnly
        }
        return result
    }

    /// The level for the entries of subdirectory `name`.
    func enter(_ name: String, from level: ExcludeLevel) -> ExcludeLevel {
        var nodes: [PatternNode] = []
        for node in level.nodes + unanchored {
            if let next = node.next, node.matches(name) { nodes.append(next) }
        }
        return ExcludeLevel(nodes: nodes)
    }
}
