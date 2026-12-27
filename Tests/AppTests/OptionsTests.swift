import Foundation

enum OptionsTests {
    static func env(_ files: [String: String] = [:], unreadable: Set<String> = [], xdg: String? = nil) -> OptionEnvironment {
        OptionEnvironment(home: "/Users/me", xdgConfigHome: xdg, cpuCount: 8) { path in
            if unreadable.contains(path) { throw OptionError(message: "Access denied") }
            return files[path]
        }
    }

    static func parse(_ argv: [String], _ e: OptionEnvironment = env()) throws -> Invocation {
        try OptionParser.parse(argv: argv, environment: e)
    }

    static func options(_ argv: [String]) throws -> Options { try parse(argv).options }

    static func error(_ argv: [String], _ e: OptionEnvironment = env()) -> String {
        do {
            _ = try parse(argv, e)
            return "<no error>"
        } catch {
            return "\(error)"
        }
    }

    static func run(_ t: TestRunner) {
        defaults(t)
        flags(t)
        valued(t)
        syntax(t)
        modes(t)
        config(t)
        errors(t)
        help(t)
    }

    static func defaults(_ t: TestRunner) {
        t("defaults match ncdu 2.9.2") {
            let o = Options()
            try expect(!o.sameFS && !o.extended && !o.followSymlinks && !o.excludeCaches)
            try expectEqual(o.threads, 1)
            try expectEqual(o.updateDelay, 0.1)
            try expect(o.showHidden && o.showBlocks && o.showGraph && !o.showPercent && !o.showItems && !o.showMtime)
            try expectEqual(o.showShared, .shared)
            try expectEqual(o.graphStyle, .hash)
            try expectEqual(o.sortCol, .blocks)
            try expectEqual(o.sortOrder, .desc)
            try expect(!o.sortDirsFirst && o.sortNatural && !o.confirmQuit && o.confirmDelete)
            try expect(o.canDelete == nil && o.canShell == nil && o.canRefresh == nil)
            try expectEqual(o.color, .classicBlueCyan)
            try expectEqual(o.terminalApp, "Terminal")
            try expectEqual(try parse([]), Invocation())
        }
    }

    static func flags(_ t: TestRunner) {
        t("boolean flags set and reset their option") {
            let pairs: [(String, String, WritableKeyPath<Options, Bool>)] = [
                ("-x", "--cross-file-system", \.sameFS), ("--one-file-system", "--cross-file-system", \.sameFS),
                ("-e", "--no-extended", \.extended), ("--extended", "--no-extended", \.extended),
                ("--show-itemcount", "--hide-itemcount", \.showItems), ("--show-mtime", "--hide-mtime", \.showMtime),
                ("--show-percent", "--hide-percent", \.showPercent), ("--si", "--no-si", \.si),
                ("--group-directories-first", "--no-group-directories-first", \.sortDirsFirst),
                ("-L", "--no-follow-symlinks", \.followSymlinks), ("--follow-symlinks", "--no-follow-symlinks", \.followSymlinks),
                ("--exclude-caches", "--include-caches", \.excludeCaches), ("--confirm-quit", "--no-confirm-quit", \.confirmQuit),
            ]
            for (on, off, key) in pairs {
                try expectEqual(try options([on])[keyPath: key], true, on)
                try expectEqual(try options([on, off])[keyPath: key], false, off)
            }
            let inverse: [(String, String, WritableKeyPath<Options, Bool>)] = [
                ("--hide-hidden", "--show-hidden", \.showHidden), ("--hide-graph", "--show-graph", \.showGraph),
                ("--disable-natsort", "--enable-natsort", \.sortNatural), ("--apparent-size", "--disk-usage", \.showBlocks),
                ("--no-confirm-delete", "--confirm-delete", \.confirmDelete),
            ]
            for (off, on, key) in inverse {
                try expectEqual(try options([off])[keyPath: key], false, off)
                try expectEqual(try options([off, on])[keyPath: key], true, on)
            }
        }
        t("feature switches and -r / -rr") {
            try expectEqual(try options(["--disable-shell"]).canShell, false)
            try expectEqual(try options(["--enable-shell"]).canShell, true)
            try expectEqual(try options(["--disable-delete"]).canDelete, false)
            try expectEqual(try options(["--enable-delete"]).canDelete, true)
            try expectEqual(try options(["--disable-refresh"]).canRefresh, false)
            try expectEqual(try options(["--enable-refresh"]).canRefresh, true)
            let r = try options(["-r"])
            try expect(r.canDelete == false && r.canShell == nil)
            let rr = try options(["-rr"])
            try expect(rr.canDelete == false && rr.canShell == false)
            try expectEqual(try options(["-r", "-r"]).canShell, false)
        }
        t("UI update speed and scan feedback") {
            try expectEqual(try options(["-q"]).updateDelay, 2)
            try expectEqual(try options(["--slow-ui-updates", "--fast-ui-updates"]).updateDelay, 0.1)
            try expectEqual(try options(["-0"]).scanUI, ScanUI.none)
            try expectEqual(try options(["-1"]).scanUI, .line)
            try expectEqual(try options(["-2"]).scanUI, .line)
            try expectEqual(try options(["--include-kernfs"]), Options())
        }
    }

    static func valued(_ t: TestRunner) {
        t("valued options") {
            try expectEqual(try options(["--exclude", "a", "--exclude=b"]).excludePatterns, ["a", "b"])
            try expectEqual(try options(["-t", "4"]).threads, 4)
            try expectEqual(try options(["--threads=0"]).threads, 8)
            try expectEqual(try options(["--graph-style", "half-block"]).graphStyle, .half)
            try expectEqual(try options(["--graph-style", "eigth-block"]).graphStyle, .eighth)
            try expectEqual(try options(["--shared-column", "unique"]).showShared, .unique)
            try expectEqual(try options(["--delete-command", "trash --"]).deleteCommand, "trash --")
            try expectEqual(try options(["--terminal-app", "iTerm"]).terminalApp, "iTerm")
        }
        t("--color takes ClassicCommander presets; ncdu names select the default") {
            try expectEqual(try options(["--color", "dark-mode"]).color, .darkMode)
            try expectEqual(try options(["--color", "total-commander"]).color, .totalCommander)
            try expectEqual(try options(["--color", "classic-blue"]).color, .classicBlue)
            for alias in ["off", "dark", "dark-bg"] {
                try expectEqual(try options(["--color", "dark-mode", "--color", alias]).color, .classicBlueCyan)
            }
        }
        t("--sort columns with default and explicit order") {
            let cases: [(String, SortCol, SortOrder)] = [
                ("name", .name, .asc), ("name-desc", .name, .desc), ("disk-usage", .blocks, .desc),
                ("apparent-size-asc", .size, .asc), ("apparent-size", .size, .desc),
                ("itemcount", .items, .desc), ("mtime", .mtime, .asc), ("mtime-desc", .mtime, .desc),
            ]
            for (v, col, order) in cases {
                let o = try options(["--sort", v])
                try expectEqual(o.sortCol, col, v)
                try expectEqual(o.sortOrder, order, v)
            }
        }
        t("-X reads patterns from a file, skipping empty lines") {
            let e = env(["/p": "*.o\n\n.git/\n"])
            try expectEqual(try parse(["-X", "/p"], e).options.excludePatterns, ["*.o", ".git/"])
            try expectEqual(try parse(["--exclude-from=/p"], e).options.excludePatterns, ["*.o", ".git/"])
            try expectEqual(error(["-X", "/missing"]), "Error reading excludes from /missing: No such file or directory.")
            try expectEqual(error(["-X", "/p"], env(unreadable: ["/p"])), "Error reading excludes from /p: Access denied.")
        }
    }

    static func syntax(_ t: TestRunner) {
        t("grouped short flags, attached values, -- and -psn_") {
            let cl = try parse(["-xe1o", "out.json", "-psn_0_123", "--", "-dir"])
            try expect(cl.options.sameFS && cl.options.extended)
            try expectEqual(cl.options.scanUI, .line)
            try expectEqual(cl.exportFile, "out.json")
            try expectEqual(cl.scanDir, "-dir")
            try expectEqual(try parse(["-oexport.json"]).exportFile, "export.json")
            try expectEqual(try parse(["-t2"]).options.threads, 2)
            try expectEqual(try parse(["-"]).scanDir, "-")
        }
        t("ArgReader classifies arguments") {
            var r = ArgReader(["-ab", "--long=v", "pos"])
            try expectEqual(r.next(), .option("-a"))
            try expectEqual(r.next(), .option("-b"))
            try expectEqual(r.next(), .option("--long"))
            try expectEqual(try r.value(for: "--long"), "v")
            try expectEqual(r.next(), .positional("pos"))
            try expectEqual(r.next(), nil)
        }
    }

    static func modes(_ t: TestRunner) {
        t("mode selection") {
            try expectEqual(try parse(["-h"]).action, .help)
            try expectEqual(try parse(["-?"]).action, .help)
            try expectEqual(try parse(["--help", "--bogus"]).action, .help)
            try expectEqual(try parse(["-V"]).action, .version)
            try expectEqual(try parse(["--version"]).action, .version)
            let cl = try parse(["-f", "in.json", "-o", "-", "--ignore-config"])
            try expectEqual(cl.importFile, "in.json")
            try expectEqual(cl.exportFile, "-")
            try expectEqual(try parse(["/tmp"]).scanDir, "/tmp")
            try expectEqual(HelpText.version("1.2.3"), "mcdu 1.2.3\n")
        }
    }

    static func config(_ t: TestRunner) {
        t("config files load system then user, command line wins") {
            let e = env(["/etc/mcdu.conf": "-x\n--color dark-mode\n", "/Users/me/.config/mcdu/config": "--color=classic-blue\n-e\n"])
            let o = try parse([], e).options
            try expect(o.sameFS && o.extended)
            try expectEqual(o.color, .classicBlue)
            try expectEqual(try parse(["--cross-file-system"], e).options.sameFS, false)
            try expectEqual(try parse(["--ignore-config"], e).options, Options())
        }
        t("config honours XDG_CONFIG_HOME, comments, @ and ~ expansion") {
            let e = env(["/x/mcdu/config": "  # comment\n\n@--bogus\n--exclude-from ~/ex\n--exclude  two words \n",
                         "/Users/me/ex": "a\n"], xdg: "/x")
            try expectEqual(e.configPaths, ["/etc/mcdu.conf", "/x/mcdu/config"])
            try expectEqual(try parse([], e).options.excludePatterns, ["a", "two words"])
            try expectEqual(OptionParser.configArgs("-e", home: "/h"), ["-e"])
            try expectEqual(OptionParser.configArgs("--exclude ~/x", home: "/h"), ["--exclude", "/h/x"])
        }
        t("config errors") {
            let hint = "\nRun with --ignore-config to skip reading config files."
            let user = "/Users/me/.config/mcdu/config"
            try expectEqual(error([], env([user: "--bogus\n"])),
                            "Unrecognized option in config file '\(user)': --bogus.\(hint)")
            try expectEqual(error([], env([user: "-f x\n"])), "Unrecognized option in config file '\(user)': -f.\(hint)")
            try expectEqual(error([], env([user: "--sort size\n"])), "Unknown --sort option: size.\(hint)")
            try expectEqual(error([], env(unreadable: ["/etc/mcdu.conf"])),
                            "Error opening /etc/mcdu.conf: Access denied\(hint)")
            try expectEqual(error(["--ignore-config"], env(unreadable: ["/etc/mcdu.conf"])), "<no error>")
            try expectEqual(error([], env([user: "dir\n"])), "Unrecognized option in config file '\(user)': dir.\(hint)")
        }
        t("live environment reads files and reports missing ones") {
            try withTempDir { dir in
                let f = dir.appendingPathComponent("c").path
                try "x".write(toFile: f, atomically: true, encoding: .utf8)
                try expectEqual(try OptionEnvironment.readLiveFile(f), "x")
                try expectEqual(try OptionEnvironment.readLiveFile(f + "nope"), nil)
                try expect(OptionEnvironment.live.cpuCount > 0)
            }
        }
    }

    static func errors(_ t: TestRunner) {
        t("command line errors") {
            try expectEqual(error(["--bogus"]), "Unrecognized option '--bogus'.")
            try expectEqual(error(["-Z"]), "Unrecognized option '-Z'.")
            try expectEqual(error(["a", "b"]), "Multiple directories given, see mcdu -h for help.")
            try expectEqual(error(["-o", "a", "-o", "b"]), "The -o flag can only be given once.")
            try expectEqual(error(["-f", "a", "-f", "b"]), "The -f flag can only be given once.")
            try expectEqual(error(["--sort", "bogus"]), "Unknown --sort option: bogus.")
            try expectEqual(error(["--graph-style", "x"]), "Unknown --graph-style option: x.")
            try expectEqual(error(["--shared-column", "x"]), "Unknown --shared-column option: x.")
            try expectEqual(error(["--color", "x"]), "Unknown --color option: x.")
            try expectEqual(error(["-t", "x"]), "Invalid number of --threads: x.")
            try expectEqual(error(["-t", "256"]), "Invalid number of --threads: 256.")
            try expectEqual(error(["-t", "-1"]), "Invalid number of --threads: -1.")
            try expectEqual(error(["--exclude"]), "Option '--exclude' requires an argument.")
            try expectEqual(error(["--extended=1"]), "Option '--extended' does not take an argument.")
            try expectEqual(error(["-O", "f"]), "mcdu: -O is not supported (binary/zstd export).")
            try expectEqual(error(["-c"]), "mcdu: -c is not supported (binary/zstd export).")
            try expectEqual(error(["--exclude-kernfs"]), "The --exclude-kernfs flag is currently only supported on Linux.")
        }
    }

    static func help(_ t: TestRunner) {
        t("help text lists mcdu's options and leaves out unsupported ones") {
            let h = HelpText.usage
            try expect(h.hasPrefix("mcdu <options> <directory>\n\nMode selection:\n"))
            for option in ["--terminal-app", "--color SCHEME", "--delete-command", "-t NUM", "--exclude-caches"] {
                try expect(h.contains(option), option)
            }
            for option in ["-O FILE", "--compress", "--export-block-size", "--exclude-kernfs", "ncdu"] {
                try expect(!h.contains(option), option)
            }
        }
    }
}
