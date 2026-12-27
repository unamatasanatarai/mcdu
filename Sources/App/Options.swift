import Foundation

// Options, command line and config file (SPEC.md §7). Defaults are ncdu 2.9.2's.

enum SortCol: Equatable { case name, blocks, size, items, mtime }
enum SortOrder: Equatable { case asc, desc }
enum ScanUI: Equatable { case none, line, full }
enum GraphStyle: Equatable { case hash, half, eighth }
enum SharedColumn: Equatable { case off, shared, unique }

enum ColorTheme: String, Equatable, CaseIterable {
    case classicBlueCyan = "classic-blue-cyan"
    case classicBlue = "classic-blue"
    case totalCommander = "total-commander"
    case darkMode = "dark-mode"
}

struct Options: Equatable {
    // Scan
    var sameFS = false
    var extended = false
    var followSymlinks = false
    var excludeCaches = false
    var threads = 1
    var excludePatterns: [String] = []
    // Interface
    var updateDelay: TimeInterval = 0.1
    var scanUI: ScanUI?
    var si = false
    var color = ColorTheme.classicBlueCyan
    var showHidden = true
    var showBlocks = true
    var showShared = SharedColumn.shared
    var showItems = false
    var showMtime = false
    var showGraph = true
    var showPercent = false
    var graphStyle = GraphStyle.hash
    var sortCol = SortCol.blocks
    var sortOrder = SortOrder.desc
    var sortDirsFirst = false
    var sortNatural = true
    var canDelete: Bool?
    var canShell: Bool?
    var canRefresh: Bool?
    var confirmQuit = false
    var confirmDelete = true
    var deleteCommand = ""
    var terminalApp = "Terminal"
}

/// What the command line asks for.
struct Invocation: Equatable {
    enum Action: Equatable { case help, version, run }

    var action = Action.run
    var options = Options()
    var scanDir: String?
    var importFile: String?
    var exportFile: String?
}

struct OptionError: Error, Equatable, CustomStringConvertible {
    let message: String
    var description: String { message }
}

/// Everything the parser needs from the outside world, so tests can fake it.
struct OptionEnvironment {
    var home: String
    var xdgConfigHome: String?
    var cpuCount: Int
    /// File contents, nil if the file does not exist; throws a reason string if it cannot be read.
    var readFile: (String) throws -> String?

    static var live: OptionEnvironment {
        let env = ProcessInfo.processInfo.environment
        return OptionEnvironment(home: env["HOME"] ?? NSHomeDirectory(), xdgConfigHome: env["XDG_CONFIG_HOME"],
                                 cpuCount: ProcessInfo.processInfo.activeProcessorCount, readFile: readLiveFile)
    }

    static func readLiveFile(_ path: String) throws -> String? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let data = FileManager.default.contents(atPath: path) else {
            throw OptionError(message: Format.errorString(EACCES))
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Config files in load order: system, then user.
    var configPaths: [String] {
        let user = xdgConfigHome.map { "\($0)/mcdu/config" } ?? "\(home)/.config/mcdu/config"
        return ["/etc/mcdu.conf", user]
    }
}

// MARK: - Argument reader (getopt_long style)

enum Arg: Equatable {
    case option(String)
    case positional(String)
}

struct ArgReader {
    private var args: [String]
    private var index = 0
    private var pendingShort = ""
    private var pendingValue: String?
    private var onlyPositional = false

    init(_ args: [String]) {
        self.args = args.filter { !$0.hasPrefix("-psn_") }
    }

    mutating func next() -> Arg? {
        if let flag = pendingShort.first {
            pendingShort.removeFirst()
            return .option("-\(flag)")
        }
        guard index < args.count else { return nil }
        let arg = args[index]
        index += 1
        return classify(arg)
    }

    private mutating func classify(_ arg: String) -> Arg? {
        if onlyPositional || arg == "-" || !arg.hasPrefix("-") { return .positional(arg) }
        if arg == "--" {
            onlyPositional = true
            return next()
        }
        if arg.hasPrefix("--") { return long(arg) }
        pendingShort = String(arg.dropFirst())
        return next()
    }

    private mutating func long(_ arg: String) -> Arg {
        guard let eq = arg.firstIndex(of: "=") else { return .option(arg) }
        pendingValue = String(arg[arg.index(after: eq)...])
        return .option(String(arg[..<eq]))
    }

    /// The value of an option that takes one: "--opt=v", the rest of "-ov", or the next argument.
    mutating func value(for option: String) throws -> String {
        if let v = pendingValue {
            pendingValue = nil
            return v
        }
        if !pendingShort.isEmpty {
            defer { pendingShort = "" }
            return pendingShort
        }
        guard index < args.count else { throw OptionError(message: "Option '\(option)' requires an argument.") }
        index += 1
        return args[index - 1]
    }

    /// Fails for "--flag=value" when the flag takes no value.
    mutating func rejectValue(for option: String) throws {
        guard pendingValue != nil else { return }
        throw OptionError(message: "Option '\(option)' does not take an argument.")
    }
}

// MARK: - Option tables

enum OptionTable {
    typealias Flag = (inout Options) -> Void
    typealias Valued = (inout Options, String, OptionEnvironment) throws -> Void

    static let flags: [String: Flag] = {
        var t: [String: Flag] = [:]
        func add(_ names: [String], _ f: @escaping Flag) { for n in names { t[n] = f } }
        add(["-q", "--slow-ui-updates"]) { $0.updateDelay = 2 }
        add(["--fast-ui-updates"]) { $0.updateDelay = 0.1 }
        add(["-x", "--one-file-system"]) { $0.sameFS = true }
        add(["--cross-file-system"]) { $0.sameFS = false }
        add(["-e", "--extended"]) { $0.extended = true }
        add(["--no-extended"]) { $0.extended = false }
        add(["-r"], readOnly)
        add(["--enable-shell"]) { $0.canShell = true }
        add(["--disable-shell"]) { $0.canShell = false }
        add(["--enable-delete"]) { $0.canDelete = true }
        add(["--disable-delete"]) { $0.canDelete = false }
        add(["--enable-refresh"]) { $0.canRefresh = true }
        add(["--disable-refresh"]) { $0.canRefresh = false }
        add(["--show-hidden"]) { $0.showHidden = true }
        add(["--hide-hidden"]) { $0.showHidden = false }
        add(["--show-itemcount"]) { $0.showItems = true }
        add(["--hide-itemcount"]) { $0.showItems = false }
        add(["--show-mtime"]) { $0.showMtime = true }
        add(["--hide-mtime"]) { $0.showMtime = false }
        add(["--show-graph"]) { $0.showGraph = true }
        add(["--hide-graph"]) { $0.showGraph = false }
        add(["--show-percent"]) { $0.showPercent = true }
        add(["--hide-percent"]) { $0.showPercent = false }
        add(["--group-directories-first"]) { $0.sortDirsFirst = true }
        add(["--no-group-directories-first"]) { $0.sortDirsFirst = false }
        add(["--enable-natsort"]) { $0.sortNatural = true }
        add(["--disable-natsort"]) { $0.sortNatural = false }
        add(["--apparent-size"]) { $0.showBlocks = false }
        add(["--disk-usage"]) { $0.showBlocks = true }
        add(["-0"]) { $0.scanUI = ScanUI.none }
        add(["-1", "-2"]) { $0.scanUI = .line }
        add(["--si"]) { $0.si = true }
        add(["--no-si"]) { $0.si = false }
        add(["-L", "--follow-symlinks"]) { $0.followSymlinks = true }
        add(["--no-follow-symlinks"]) { $0.followSymlinks = false }
        add(["--exclude-caches"]) { $0.excludeCaches = true }
        add(["--include-caches"]) { $0.excludeCaches = false }
        add(["--include-kernfs"]) { _ in }
        add(["--confirm-quit"]) { $0.confirmQuit = true }
        add(["--no-confirm-quit"]) { $0.confirmQuit = false }
        add(["--confirm-delete"]) { $0.confirmDelete = true }
        add(["--no-confirm-delete"]) { $0.confirmDelete = false }
        return t
    }()

    /// `-r` once disables deletion; again (with deletion already off) also disables the shell.
    static func readOnly(_ o: inout Options) {
        if o.canDelete == false { o.canShell = false } else { o.canDelete = false }
    }

    static let valued: [String: Valued] = {
        var t: [String: Valued] = [:]
        func add(_ names: [String], _ f: @escaping Valued) { for n in names { t[n] = f } }
        add(["--exclude"]) { o, v, _ in o.excludePatterns.append(v) }
        add(["-X", "--exclude-from"]) { o, v, env in o.excludePatterns += try excludeFile(v, env) }
        add(["-t", "--threads"]) { o, v, env in o.threads = try threads(v, env) }
        add(["--graph-style"]) { o, v, _ in o.graphStyle = try pick(graphStyles, v, "--graph-style") }
        add(["--shared-column"]) { o, v, _ in o.showShared = try pick(sharedColumns, v, "--shared-column") }
        add(["--color"]) { o, v, _ in o.color = try pick(colors, v, "--color") }
        add(["--sort"]) { o, v, _ in try sort(&o, v) }
        add(["--delete-command"]) { o, v, _ in o.deleteCommand = v }
        add(["--terminal-app"]) { o, v, _ in o.terminalApp = v }
        return t
    }()

    /// Options of ncdu that mcdu does not support (binary/zstd export, Linux pseudo filesystems).
    static let unsupported: [String: String] = [
        "-O": "mcdu: -O is not supported (binary/zstd export).",
        "-c": "mcdu: -c is not supported (binary/zstd export).",
        "--compress": "mcdu: --compress is not supported (binary/zstd export).",
        "--no-compress": "mcdu: --no-compress is not supported (binary/zstd export).",
        "--compress-level": "mcdu: --compress-level is not supported (binary/zstd export).",
        "--export-block-size": "mcdu: --export-block-size is not supported (binary/zstd export).",
        "--exclude-kernfs": "The --exclude-kernfs flag is currently only supported on Linux.",
    ]

    static let graphStyles: [String: GraphStyle] =
        ["hash": .hash, "half-block": .half, "eighth-block": .eighth, "eigth-block": .eighth]
    static let sharedColumns: [String: SharedColumn] = ["off": .off, "shared": .shared, "unique": .unique]
    static let colors: [String: ColorTheme] = {
        var t = Dictionary(uniqueKeysWithValues: ColorTheme.allCases.map { ($0.rawValue, $0) })
        for alias in ["off", "dark", "dark-bg"] { t[alias] = .classicBlueCyan }
        return t
    }()

    static func pick<T>(_ table: [String: T], _ value: String, _ option: String) throws -> T {
        guard let v = table[value] else { throw OptionError(message: "Unknown \(option) option: \(value).") }
        return v
    }

    private static let sortColumns: [String: (SortCol, SortOrder)] = [
        "name": (.name, .asc), "disk-usage": (.blocks, .desc), "apparent-size": (.size, .desc),
        "itemcount": (.items, .desc), "mtime": (.mtime, .asc),
    ]

    /// `--sort COLUMN[-asc|-desc]`; without a suffix each column has its own default order.
    static func sort(_ o: inout Options, _ value: String) throws {
        let (column, order) = splitOrder(value)
        let (col, defaultOrder) = try pick(sortColumns, column, "--sort")
        o.sortCol = col
        o.sortOrder = order ?? defaultOrder
    }

    static func splitOrder(_ value: String) -> (String, SortOrder?) {
        if value.hasSuffix("-asc") { return (String(value.dropLast(4)), .asc) }
        if value.hasSuffix("-desc") { return (String(value.dropLast(5)), .desc) }
        return (value, nil)
    }

    static func threads(_ value: String, _ env: OptionEnvironment) throws -> Int {
        // ncdu parses a u8: 0–255, where 0 means one thread per CPU.
        guard let n = UInt8(value) else { throw OptionError(message: "Invalid number of --threads: \(value).") }
        return n == 0 ? max(1, env.cpuCount) : Int(n)
    }

    /// Patterns from an exclude file: one per line, empty lines ignored.
    static func excludeFile(_ path: String, _ env: OptionEnvironment) throws -> [String] {
        let text: String?
        do { text = try env.readFile(path) } catch { throw OptionError(message: "Error reading excludes from \(path): \(error).") }
        guard let contents = text else {
            throw OptionError(message: "Error reading excludes from \(path): \(Format.errorString(ENOENT)).")
        }
        return contents.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
    }
}

// MARK: - Parsing

enum OptionParser {
    /// Config files (unless --ignore-config), then the command line (SPEC.md §7.1).
    static func parse(argv: [String], environment env: OptionEnvironment) throws -> Invocation {
        var cl = Invocation()
        if !argv.contains("--ignore-config") {
            for path in env.configPaths { try loadConfig(path, into: &cl.options, env) }
        }
        try parseArguments(argv, into: &cl, env)
        return cl
    }

    static func loadConfig(_ path: String, into options: inout Options, _ env: OptionEnvironment) throws {
        let text: String?
        do { text = try env.readFile(path) } catch {
            throw OptionError(message: "Error opening \(path): \(error)\nRun with --ignore-config to skip reading config files.")
        }
        for line in (text ?? "").split(whereSeparator: \.isNewline) {
            try applyConfigLine(String(line), path: path, into: &options, env)
        }
    }

    /// One config line: an option and an optional value; "#" comments; "@" silences errors.
    static func applyConfigLine(_ raw: String, path: String, into options: inout Options, _ env: OptionEnvironment) throws {
        var line = raw.trimmingCharacters(in: .whitespaces)
        let silent = line.hasPrefix("@")
        if silent { line.removeFirst() }
        if line.isEmpty || line.hasPrefix("#") { return }
        do {
            try applyConfigArgs(configArgs(line, home: env.home), into: &options, env)
        } catch let error as OptionError where !silent {
            throw OptionError(message: configMessage(error, line: line, path: path))
        } catch {}
    }

    private static func configMessage(_ error: OptionError, line: String, path: String) -> String {
        let suffix = "\nRun with --ignore-config to skip reading config files."
        guard error.message.hasPrefix("Unrecognized option") else { return error.message + suffix }
        let option = String(line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" }).first ?? "")
        return "Unrecognized option in config file '\(path)': \(option).\(suffix)"
    }

    /// Splits "--opt value" / "--opt=value" / "-x" into arguments, expanding a leading "~/" in the value.
    static func configArgs(_ line: String, home: String) -> [String] {
        guard let space = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else { return [line] }
        let value = line[space...].trimmingCharacters(in: .whitespaces)
        let expanded = value.hasPrefix("~/") ? home + value.dropFirst() : value
        return [String(line[..<space]), expanded]
    }

    private static func applyConfigArgs(_ args: [String], into options: inout Options, _ env: OptionEnvironment) throws {
        var reader = ArgReader(args)
        while let arg = reader.next() {
            guard case .option(let name) = arg else { throw unrecognized(args[0]) }
            try applyOption(name, &reader, &options, env)
        }
    }

    static func unrecognized(_ option: String) -> OptionError {
        OptionError(message: "Unrecognized option '\(option)'.")
    }

    /// An option allowed both in config files and on the command line.
    static func applyOption(_ name: String, _ reader: inout ArgReader, _ options: inout Options,
                            _ env: OptionEnvironment) throws {
        if let message = OptionTable.unsupported[name] { throw OptionError(message: message) }
        if let flag = OptionTable.flags[name] {
            try reader.rejectValue(for: name)
            return flag(&options)
        }
        guard let handler = OptionTable.valued[name] else { throw unrecognized(name) }
        try handler(&options, try reader.value(for: name), env)
    }

    static func parseArguments(_ argv: [String], into cl: inout Invocation, _ env: OptionEnvironment) throws {
        var reader = ArgReader(argv)
        while let arg = reader.next(), cl.action == .run {
            switch arg {
            case .positional(let dir): try setScanDir(dir, &cl)
            case .option(let name): try applyCommandLineOption(name, &reader, &cl, env)
            }
        }
    }

    private static func setScanDir(_ dir: String, _ cl: inout Invocation) throws {
        guard cl.scanDir == nil else {
            throw OptionError(message: "Multiple directories given, see mcdu -h for help.")
        }
        cl.scanDir = dir
    }

    private typealias ModeHandler = (inout ArgReader, inout Invocation) throws -> Void

    /// Options only valid on the command line (mode selection).
    private static let modeHandlers: [String: ModeHandler] = {
        var t: [String: ModeHandler] = [:]
        for name in ["-h", "-?", "--help"] { t[name] = { _, cl in cl.action = .help } }
        for name in ["-v", "-V", "--version"] { t[name] = { _, cl in cl.action = .version } }
        t["--ignore-config"] = { _, _ in }
        t["-o"] = { r, cl in cl.exportFile = try once(cl.exportFile, try r.value(for: "-o"), "-o") }
        t["-f"] = { r, cl in cl.importFile = try once(cl.importFile, try r.value(for: "-f"), "-f") }
        return t
    }()

    /// Mode-selection options (command line only), then the shared table.
    private static func applyCommandLineOption(_ name: String, _ reader: inout ArgReader, _ cl: inout Invocation,
                                               _ env: OptionEnvironment) throws {
        if let handler = modeHandlers[name] { return try handler(&reader, &cl) }
        try applyOption(name, &reader, &cl.options, env)
    }

    private static func once(_ current: String?, _ value: String, _ flag: String) throws -> String {
        guard current == nil else { throw OptionError(message: "The \(flag) flag can only be given once.") }
        return value
    }
}

// MARK: - Help and version text

enum HelpText {
    static func version(_ v: String = AppConfig.version) -> String { "mcdu \(v)\n" }

    static let usage = """
    mcdu <options> <directory>

    Mode selection:
      -h, --help                 This help message
      -v, -V, --version          Print version
      -f FILE                    Import scanned directory from FILE
      -o FILE                    Export scanned directory to FILE in JSON format
      -e, --extended             Enable extended information
      --ignore-config            Don't load config files

    Scan options:
      -x, --one-file-system      Stay on the same filesystem
      --exclude PATTERN          Exclude files that match PATTERN
      -X, --exclude-from FILE    Exclude files that match any pattern in FILE
      --exclude-caches           Exclude directories containing CACHEDIR.TAG
      -L, --follow-symlinks      Follow symbolic links (excluding directories)
      -t NUM                     Scan with NUM threads

    Interface options:
      -0, -1, -2                 Feedback when exporting (0=none, 1 and 2=progress line)
      -q, --slow-ui-updates      "Quiet" mode, refresh interval 2 seconds
      --enable-shell             Enable/disable opening a Terminal here (b)
      --enable-delete            Enable/disable file deletion feature
      --enable-refresh           Enable/disable directory refresh feature
      -r                         Read only (--disable-delete)
      -rr                        Read only++ (--disable-delete & --disable-shell)
      --si                       Use base 10 (SI) prefixes instead of base 2
      --apparent-size            Show apparent size instead of disk usage by default
      --hide-hidden              Hide "hidden" or excluded files by default
      --show-itemcount           Show item count column by default
      --show-mtime               Show mtime column by default (requires `-e`)
      --show-graph               Show graph column by default
      --show-percent             Show percent column by default
      --graph-style STYLE        hash / half-block / eighth-block
      --shared-column            off / shared / unique
      --sort COLUMN-(asc/desc)   disk-usage / name / apparent-size / itemcount / mtime
      --enable-natsort           Use natural order when sorting by name
      --group-directories-first  Sort directories before files
      --confirm-quit             Ask confirmation before quitting mcdu
      --no-confirm-delete        Don't ask confirmation before deletion
      --delete-command CMD       Command to run for file deletion
      --color SCHEME             classic-blue-cyan / classic-blue / total-commander / dark-mode
      --terminal-app NAME        Application opened by the b key (default: Terminal)

    Refer to SPEC.md for more information.

    """
}
