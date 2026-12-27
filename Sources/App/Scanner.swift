import Darwin
import Foundation

// Filesystem scanner (SPEC.md §5).

struct ScanError: Error, Equatable, CustomStringConvertible {
    let message: String
    var description: String { message }

    static let cancelled = ScanError(message: "cancelled")
}

/// Live counters read by the UI while a scan runs.
final class ScanProgress {
    struct Snapshot: Equatable {
        var files: UInt64 = 0
        var bytes: UInt64 = 0
        var currentPaths: [String?] = [nil]
        var lastError: String?
        /// Counting hard links after the walk (the "Finalizing" box).
        var finalizing = false
    }

    private let lock = NSLock()
    private var state = Snapshot()
    private var cancelled = false

    var snapshot: Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    func count(bytes: UInt64) {
        lock.lock()
        state.files += 1
        state.bytes = state.bytes +| bytes
        lock.unlock()
    }

    func setCurrent(_ path: String?, thread: Int = 0) {
        lock.lock()
        while state.currentPaths.count <= thread { state.currentPaths.append(nil) }
        state.currentPaths[thread] = path
        lock.unlock()
    }

    func setFinalizing() {
        lock.lock()
        state.finalizing = true
        lock.unlock()
    }

    func setError(_ path: String) {
        lock.lock()
        state.lastError = path
        lock.unlock()
    }
}

/// The result of stat'ing one directory entry.
struct EntryStat: Equatable {
    var etype: EType
    var blocks: UInt64
    var size: UInt64
    var dev: UInt64
    var ino: UInt64
    var nlink: UInt32
    var ext: Ext

    init(_ st: stat) {
        etype = Self.classify(mode: st.st_mode, nlink: st.st_nlink)
        blocks = UInt64(clamping: st.st_blocks)
        size = UInt64(clamping: st.st_size)
        dev = UInt64(UInt32(bitPattern: st.st_dev))
        ino = st.st_ino
        nlink = UInt32(st.st_nlink)
        ext = Ext(mtime: UInt64(clamping: st.st_mtimespec.tv_sec), uid: st.st_uid, gid: st.st_gid, mode: st.st_mode)
    }

    static func classify(mode: mode_t, nlink: nlink_t) -> EType {
        let type = mode & S_IFMT
        if type == S_IFDIR { return .dir }
        if nlink > 1 { return .link }
        return type == S_IFREG ? .reg : .nonreg
    }

    var isSymlink: Bool { (ext.mode ?? 0) & S_IFMT == S_IFLNK }

    /// A node for this entry; `extended` keeps uid/gid/mode/mtime.
    func node(named name: String, extended: Bool) -> Node {
        let n = Node(name: name, etype: etype, ownBlocks: blocks, ownSize: size)
        n.dev = dev
        n.ino = ino
        n.nlink = nlink
        n.ext = extended ? ext : nil
        return n
    }
}

final class Scanner {
    static let cacheSignature = Array("Signature: 8a477f597d28d172789f06886806bc55".utf8)

    let options: Options
    let rules: ExcludeRules
    let progress: ScanProgress
    /// Directories waiting for a worker while a multi-threaded scan runs.
    private var queue: ScanQueue?

    init(options: Options, progress: ScanProgress = ScanProgress()) {
        self.options = options
        self.rules = ExcludeRules(options.excludePatterns)
        self.progress = progress
    }

    /// realpath(3) of `path`, or `path` itself when that fails.
    static func resolve(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Scans the directory at `path` (already resolved) and returns the root with totals computed.
    func scan(_ path: String) throws -> Node {
        Self.raiseFileLimit()
        var st = stat()
        guard stat(path, &st) == 0 else { throw Self.openError(errno) }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw Self.openError(errno) }
        let root = EntryStat(st).node(named: path, extended: options.extended)
        let item = ScanQueue.Item(node: root, fd: fd, level: rules.level(forRoot: path), path: path)
        if options.threads > 1 {
            try scanParallel(item, threads: options.threads)
        } else {
            try scanDirectory(root, fd: fd, level: item.level, path: path, thread: 0)
        }
        progress.setCurrent(nil)
        progress.setFinalizing()
        Totals.recompute(root)
        return root
    }

    /// -t N: N workers take directories from a shared queue until none are left (SPEC.md §5).
    private func scanParallel(_ root: ScanQueue.Item, threads: Int) throws {
        let queue = ScanQueue(root)
        self.queue = queue
        defer { self.queue = nil }
        progress.setCurrent(nil, thread: threads - 1)           // one "(waiting)" line per thread
        DispatchQueue.concurrentPerform(iterations: threads) { work(queue, thread: $0) }
        if progress.isCancelled { throw ScanError.cancelled }
    }

    private func work(_ queue: ScanQueue, thread: Int) {
        while let item = queue.next() {
            do {
                try scanDirectory(item.node, fd: item.fd, level: item.level, path: item.path, thread: thread)
            } catch {
                queue.stop().forEach { close($0.fd) }                // cancelled: drop what's left
            }
            progress.setCurrent(nil, thread: thread)
            queue.finished()
        }
    }

    static func openError(_ code: Int32) -> ScanError {
        ScanError(message: "Error opening directory: \(Format.errorString(code)).")
    }

    /// One open file descriptor per directory level is kept while descending; allow deep trees.
    static func raiseFileLimit() {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
        limit.rlim_cur = min(limit.rlim_max, rlim_t(OPEN_MAX))
        setrlimit(RLIMIT_NOFILE, &limit)
    }

    /// Reads `fd` (owned and closed here) and adds every entry to `dir`, depth first.
    private func scanDirectory(_ dir: Node, fd: Int32, level: ExcludeLevel, path: String, thread: Int) throws {
        guard let dirp = fdopendir(fd) else {
            close(fd)
            return markReadError(dir, path)
        }
        defer { closedir(dirp) }
        progress.setCurrent(path, thread: thread)
        let parent = DirContext(node: dir, fd: dirfd(dirp), level: level, path: path, thread: thread)
        while let name = try nextName(dirp, dir, path) {
            try scanEntry(name, in: parent)
        }
    }

    /// The next entry name, skipping "." and ".."; nil at the end.
    private func nextName(_ dirp: UnsafeMutablePointer<DIR>, _ dir: Node, _ path: String) throws -> [CChar]? {
        while let name = try readEntry(dirp, dir, path) {
            if !Self.isDotOrDotDot(name) { return name }
        }
        return nil
    }

    /// One readdir(3) call; nil at the end, and a read error marks `dir`.
    private func readEntry(_ dirp: UnsafeMutablePointer<DIR>, _ dir: Node, _ path: String) throws -> [CChar]? {
        if progress.isCancelled { throw ScanError.cancelled }
        errno = 0
        guard let entry = readdir(dirp) else {
            if errno != 0 { markReadError(dir, path) }
            return nil
        }
        return Self.name(of: entry)
    }

    private static func name(of entry: UnsafeMutablePointer<dirent>) -> [CChar] {
        let length = Int(entry.pointee.d_namlen)
        return withUnsafeBytes(of: entry.pointee.d_name) { raw in
            Array(raw.bindMemory(to: CChar.self).prefix(length)) + [0]
        }
    }

    private static func isDotOrDotDot(_ name: [CChar]) -> Bool {
        name == [46, 0] || name == [46, 46, 0]
    }

    private func markReadError(_ dir: Node, _ path: String) {
        dir.err = true
        progress.setError(path)
    }

    struct DirContext {
        let node: Node
        let fd: Int32
        let level: ExcludeLevel
        let path: String
        let thread: Int
    }

    /// What one directory entry turns into.
    enum Inspected {
        /// An entry without sizes (error, excluded, other filesystem).
        case special(EType)
        case entry(EntryStat)
    }

    /// SPEC.md §5 steps 1–10 for one name.
    private func scanEntry(_ cname: [CChar], in parent: DirContext) throws {
        let name = String(cString: cname)
        switch inspect(cname, rules.match(name, in: parent.level), parent) {
        case .special(let etype): addSpecial(name, etype, to: parent)
        case .entry(let st):
            st.etype == .dir ? try descend(name, cname, st, parent)
                             : addEntry(st.node(named: name, extended: options.extended), st, parent)
        }
    }

    private func inspect(_ cname: [CChar], _ excluded: ExcludeMatch?, _ parent: DirContext) -> Inspected {
        if let etype = Self.skipBeforeStat(nameLength: cname.count - 1, excluded) { return .special(etype) }
        guard let st = statForScan(cname, parent) else { return .special(.err) }
        return afterStat(st, excluded, parent)
    }

    /// Names that are not even stat'ed: overlong ones are errors, excluded ones patterns.
    static func skipBeforeStat(nameLength: Int, _ excluded: ExcludeMatch?) -> EType? {
        if nameLength >= 4096 { return .err }
        return excluded == .always ? .pattern : nil
    }

    private func statForScan(_ cname: [CChar], _ parent: DirContext) -> EntryStat? {
        guard let st = lstatEntry(cname, parent.fd) else { return nil }
        return options.followSymlinks && st.isSymlink ? followed(st, cname, parent) : st
    }

    private func afterStat(_ st: EntryStat, _ excluded: ExcludeMatch?, _ parent: DirContext) -> Inspected {
        if options.sameFS && st.dev != parent.node.dev { return .special(.otherfs) }
        if st.etype == .dir && excluded == .dirOnly { return .special(.pattern) }
        return .entry(st)
    }

    private func lstatEntry(_ name: [CChar], _ fd: Int32, follow: Bool = false) -> EntryStat? {
        var st = stat()
        guard fstatat(fd, name, &st, follow ? 0 : AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return EntryStat(st)
    }

    /// -L: a symlink to a non-directory counts as its target; a hard-linked target elsewhere is a plain file.
    private func followed(_ st: EntryStat, _ name: [CChar], _ parent: DirContext) -> EntryStat {
        guard var target = lstatEntry(name, parent.fd, follow: true), target.etype != .dir else { return st }
        if target.etype == .link && target.dev != parent.node.dev {
            target.etype = .reg
            target.nlink = 1
        }
        return target
    }

    private func descend(_ name: String, _ cname: [CChar], _ st: EntryStat, _ parent: DirContext) throws {
        let child = st.node(named: name, extended: options.extended)
        let path = Self.join(parent.path, name)
        let fd = openat(parent.fd, cname, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            addEntry(child, st, parent)
            return markReadError(child, path)
        }
        if options.excludeCaches && Self.isCacheDir(fd) {
            close(fd)
            return addSpecial(name, .pattern, to: parent)
        }
        addEntry(child, st, parent)
        let level = rules.enter(name, from: parent.level)
        // With threads, an idle worker may take the directory; otherwise scan it here.
        if queue?.offer(ScanQueue.Item(node: child, fd: fd, level: level, path: path)) == true { return }
        try scanDirectory(child, fd: fd, level: level, path: path, thread: parent.thread)
    }

    static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }

    /// The directory holds a CACHEDIR.TAG starting with the standard signature.
    static func isCacheDir(_ dirfd: Int32) -> Bool {
        let fd = openat(dirfd, "CACHEDIR.TAG", O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var buf = [UInt8](repeating: 0, count: cacheSignature.count)
        let n = read(fd, &buf, buf.count)
        return n == buf.count && buf == cacheSignature
    }

    private func addSpecial(_ name: String, _ etype: EType, to parent: DirContext) {
        parent.node.add(Node(name: name, etype: etype))
        progress.count(bytes: 0)
    }

    private func addEntry(_ node: Node, _ st: EntryStat, _ parent: DirContext) {
        parent.node.add(node)
        let bytes = st.blocks.multipliedReportingOverflow(by: 512).partialValue
        progress.count(bytes: st.etype == .link ? bytes / UInt64(max(1, st.nlink)) : bytes)
    }
}

/// The shared stack of directories waiting for a scan worker (`-t`). At most 16 wait; a worker
/// that finds it full scans the directory itself. Each directory is read by exactly one worker,
/// which alone appends to its children, so the tree itself needs no lock.
final class ScanQueue {
    struct Item {
        let node: Node
        /// The open directory, closed by whoever scans it.
        let fd: Int32
        let level: ExcludeLevel
        let path: String
    }

    static let capacity = 16

    private let condition = NSCondition()
    private var items: [Item]
    /// Workers scanning an item; while any are, more items may arrive.
    private var busy = 0
    private var stopped = false

    init(_ root: Item) {
        items = [root]
    }

    /// Hands a directory to an idle worker when there's room; false means scan it yourself.
    func offer(_ item: Item) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard !stopped && items.count < Self.capacity else { return false }
        items.append(item)
        condition.signal()
        return true
    }

    /// The next directory, waiting while other workers may still add some; nil when all are done.
    func next() -> Item? {
        condition.lock()
        defer { condition.unlock() }
        while items.isEmpty && busy > 0 && !stopped { condition.wait() }
        guard !stopped, let item = items.popLast() else { return nil }
        busy += 1
        return item
    }

    /// The worker has finished its item; the last one out wakes everybody to end.
    func finished() {
        condition.lock()
        busy -= 1
        if busy == 0 && items.isEmpty { condition.broadcast() }
        condition.unlock()
    }

    /// Ends the scan (cancelled) and returns the items nobody will scan.
    func stop() -> [Item] {
        condition.lock()
        defer { condition.unlock() }
        stopped = true
        let left = items
        items = []
        condition.broadcast()
        return left
    }
}
