import Darwin
import Foundation

/// Scan progress, refresh, deletion, --delete-command and `b` (SPEC.md §11.5–§11.7, §12.3).
/// Screen layouts follow ncdu 2.9.2's sink.zig and delete.zig; the confirm box is also checked
/// against the real ncdu by scripts/screen_parity.sh.
enum TaskTests {
    static func run(_ t: TestRunner) {
        progressScreens(t)
        scanning(t)
        confirming(t)
        deleter(t)
        finishing(t)
        commands(t)
        controller(t)
    }

    static func trimmed(_ s: Screen, _ range: ClosedRange<Int>) -> [String] {
        range.map { s.lines[$0].replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
    }

    static func snapshot() -> ScanProgress.Snapshot {
        var p = ScanProgress.Snapshot()
        p.files = 12345
        p.bytes = 5_000_000
        p.currentPaths = ["/Users/me/Library/Caches"]
        return p
    }

    static func progressScreens(_ t: TestRunner) {
        t("scan progress golden: totals, path, prompt, animation (80×24)") {
            var s = Screen(rows: 24, cols: 80)
            ScanScreen(frame: 4).render(&s, snapshot(), threads: 1, animate: true, si: false, separator: ",")
            // Box 9 × 75 centred: rows 8–16, columns 3–77. "Press q to abort" at box column 75 − 18.
            try expectEqual(trimmed(s, 7...17), [
                "",
                "   ┌── Scanning... ──────────────────────────────────────────────────────────┐",
                "   │                                                                         │",
                "   │ Total items: 12,345         size:   4.8 MiB                             │",
                "   │   /Users/me/Library/Caches                                              │",
                "   │                                                                         │",
                "   │                                                                         │",
                "   │                                                                         │",
                "   │ Scann                                                  Press q to abort │",
                "   └─────────────────────────────────────────────────────────────────────────┘",
                "",
            ])
            try expectEqual(s[15, 66].style, .key)
        }
        t("scan progress: warning, confirm prompt, erasing animation, no animation when slow") {
            var p = snapshot()
            p.lastError = "/private/var/db"
            var s = Screen(rows: 24, cols: 80)
            ScanScreen(confirmQuit: true, frame: 15).render(&s, p, threads: 1, animate: true, si: false, separator: ",")
            try expectEqual(trimmed(s, 13...15), [
                "   │ Warning: error scanning /private/var/db                                 │",
                "   │  some directory sizes may not be correct.                               │",
                "   │      ing...                                          Press y to confirm │",
            ])
            try expectEqual(s[13, 5].style, .bold)
            var still = Screen(rows: 24, cols: 80)
            ScanScreen(frame: 4).render(&still, p, threads: 1, animate: false, si: false, separator: ",")
            try expect(!still.lines[15].contains("Scann"))
        }
        t("scan progress: narrow window hides size, thread rows clamp to rows − 10") {
            var s = Screen(rows: 12, cols: 50)
            ScanScreen().render(&s, snapshot(), threads: 4, animate: true, si: false, separator: ",")
            try expectEqual(trimmed(s, 1...6), [
                "   ┌── Scanning... ────────────────────────────┐",
                "   │                                           │",
                "   │ Total items: 12,345                       │",
                "   │   /Users/me/Library/Caches                │",
                "   │   (waiting)                               │",
                "   │                                           │",
            ])
        }
        t("scan error and finalizing boxes") {
            var s = Screen(rows: 24, cols: 80)
            ScanScreen(error: "/tmp/gone").render(&s, snapshot(), threads: 1, animate: true, si: false, separator: ",")
            try expectEqual(trimmed(s, 9...14), [
                "   ┌── Scan error ───────────────────────────────────────────────────────────┐",
                "   │                                                                         │",
                "   │ Unable to open directory:                                               │",
                "   │   /tmp/gone                                                             │",
                "   │                                               Press any key to continue │",
                "   └─────────────────────────────────────────────────────────────────────────┘",
            ])
            var p = snapshot()
            p.finalizing = true
            var f = Screen(rows: 24, cols: 80)
            ScanScreen().render(&f, p, threads: 1, animate: true, si: false, separator: ",")
            try expectEqual(trimmed(f, 10...12), [
                "   ┌── Finalizing ───────────────────────────────────────────────────────────┐",
                "   │                                                                         │",
                "   │ Counting hardlinks...                                                   │",
            ])
        }
        t("deleting and delete error boxes") {
            var s = Screen(rows: 24, cols: 80)
            DeletingOverlay.render(&s, "/big")
            try expectEqual(trimmed(s, 11...13), [
                "          │ /big                                                     │",
                "          │                                                          │",
                "          │                                        Press q to abort  │",
            ])
            var e = Screen(rows: 24, cols: 80)
            DeleteError(path: "big/x.bin", code: EACCES).render(&e)
            try expectEqual(trimmed(e, 9...14), [
                "          ┌── Error ─────────────────────────────────────────────────┐",
                "          │ Error deleting big/x.bin                                 │",
                "          │   Access denied                                          │",
                "          │                                                          │",
                "          │             abort    ignore    ignore all                │",
                "          └──────────────────────────────────────────────────────────┘",
            ])
            try expectEqual(e[13, 24].style, .sel)                 // "abort" is selected
            try expectEqual(e[13, 33].style, .default)
        }
        t("the animation cycles over 22 frames like ncdu") {
            var screen = ScanScreen()
            try expectEqual(screen.frame, 1)
            for _ in 0..<20 { screen.tick() }
            try expectEqual(screen.frame, 21)
            screen.tick()
            try expectEqual(screen.frame, 0)
        }
    }

    static func scanning(_ t: TestRunner) {
        t("initial scan: q closes, confirm-quit asks, other keys clear the prompt") {
            var s = Session.scanning("/x", options: Options())
            try expectEqual(s.handle(.char("q"), rows: 24), .close)
            var o = Options()
            o.confirmQuit = true
            var c = Session.scanning("/x", options: o)
            try expectEqual(c.handle(.char("y"), rows: 24), nil)
            try expectEqual(c.handle(.char("q"), rows: 24), nil)
            try expectEqual(c.mode, .scanning(ScanScreen(confirmQuit: true)))
            try expectEqual(c.handle(.char("x"), rows: 24), nil)
            try expectEqual(c.mode, .scanning(ScanScreen()))
            _ = c.handle(.char("q"), rows: 24)
            try expectEqual(c.handle(.char("q"), rows: 24), nil)    // q again withdraws the prompt
            _ = c.handle(.char("q"), rows: 24)
            try expectEqual(c.handle(.char("Y"), rows: 24), .close)
        }
        t("initial scan: success shows the tree, failure shows the error and any key closes") {
            var s = Session.scanning("/tmp/demo", options: Options())
            s.tick()
            try expectEqual(s.mode, .scanning(ScanScreen(frame: 2)))
            s.scanFinished(.success(BrowserTests.demo()), path: "/tmp/demo")
            try expectEqual(s.mode, .browser)
            try expectEqual(s.browser.items.compactMap { $0?.name }, ["big", "a.bin", "empty"])
            s.tick()                                                // nothing to animate
            var f = Session.scanning("/gone", options: Options())
            f.scanFinished(.failure(ScanError.cancelled), path: "/gone")
            try expectEqual(f.mode, .scanning(ScanScreen(error: "/gone")))
            try expect(f.render(rows: 24, cols: 80).lines.contains { $0.contains("/gone") })
            try expectEqual(f.handle(.char("x"), rows: 24), .close)
        }
        t("refresh replaces the directory's contents and keeps the selection by name") {
            var s = SessionTests.session(BrowserTests.demo())
            _ = s.handle(.enter, rows: 24)                           // into big/
            _ = s.handle(.down, rows: 24)                            // x.bin
            let big = s.browser.dir
            try expectEqual(s.handle(.char("r"), rows: 24), .refresh(big))
            let fresh = tree(dirNode("big", [fileNode("x.bin", blocks: 8), fileNode("new", blocks: 16)]))
            s.scanFinished(.success(fresh), path: "/tmp/demo/big")
            try expectEqual(s.mode, .browser)
            try expect(s.browser.dir === big)
            try expectEqual(s.browser.items.map { $0?.name }, [nil, "new", "x.bin"])
            try expectEqual(s.browser.selected?.name, "x.bin")
            try expectEqual(s.browser.root.blocks, 2048 + 24)       // totals recomputed
            try expect(fresh.children.isEmpty)
            s.scanFinished(.success(fresh), path: "x")               // not scanning: ignored
            try expectEqual(s.mode, .browser)
        }
    }

    static func confirming(_ t: TestRunner) {
        t("confirm box: starts on no, h/l move, Enter on no and q cancel, yes deletes") {
            var s = SessionTests.session(BrowserTests.demo())
            let big = s.browser.selected!
            let next = s.browser.items[1]
            _ = s.handle(.char("d"), rows: 24)
            try expectEqual(s.mode, .confirmDelete(DeleteConfirm(node: big, next: next)))
            _ = s.handle(.enter, rows: 24)
            try expectEqual(s.mode, .browser)
            _ = s.handle(.char("d"), rows: 24)
            _ = s.handle(.char("q"), rows: 24)
            try expectEqual(s.mode, .browser)
            _ = s.handle(.char("d"), rows: 24)
            _ = s.handle(.char("x"), rows: 24)                       // other keys do nothing
            _ = s.handle(.right, rows: 24)
            _ = s.handle(.right, rows: 24)
            try expectEqual(s.mode, .confirmDelete(DeleteConfirm(node: big, next: next, buttons: Buttons(selected: 2))))
            _ = s.handle(.left, rows: 24)
            _ = s.handle(.char("h"), rows: 24)
            _ = s.handle(.char("h"), rows: 24)
            try expectEqual(s.handle(.enter, rows: 24), .delete(big, next: next))
            try expectEqual(s.browser.options.confirmDelete, true)
        }
        t("confirm box: don't ask again turns confirmation off; --no-confirm-delete skips it") {
            var s = SessionTests.session(BrowserTests.demo())
            let big = s.browser.selected!
            _ = s.handle(.char("d"), rows: 24)
            _ = s.handle(.char("l"), rows: 24)
            try expectEqual(s.handle(.enter, rows: 24), .delete(big, next: s.browser.items[1]))
            try expectEqual(s.browser.options.confirmDelete, false)
            try expectEqual(s.handle(.char("q"), rows: 24), .cancelDelete)
            s.tick(deleting: "/big/x")
            try expectEqual(s.mode, .deleting("/big/x"))
            s.tick(deleting: nil)
            try expectEqual(s.mode, .deleting("/big/x"))
            try expectEqual(s.handle(.char("x"), rows: 24), nil)
            var n = SessionTests.session(BrowserTests.demo()) { $0.confirmDelete = false }
            try expectEqual(n.handle(.char("d"), rows: 24), .delete(n.browser.selected!, next: n.browser.items[1]))
        }
        t("confirm box text for files and for --delete-command") {
            var s = SessionTests.session(BrowserTests.demo())
            _ = s.handle(.down, rows: 24)
            _ = s.handle(.char("d"), rows: 24)
            let lines = trimmed(s.render(rows: 24, cols: 80, separator: ","), 9...14)
            try expectEqual(lines[1], "          │ Are you sure you want to delete \"a.bin\"?                 │")
            try expectEqual(lines[4], "          │              yes       no    don't ask me again          │")
            var c = SessionTests.session(BrowserTests.demo()) { $0.deleteCommand = "trash -F" }
            _ = c.handle(.char("d"), rows: 24)
            let cmd = trimmed(c.render(rows: 24, cols: 80, separator: ","), 10...11)
            try expectEqual(cmd, ["          │ Are you sure you want to run \"trash -F\"                  │",
                                  "          │   on \"big\"                                               │"])
        }
        t("error box: h/l choose, Enter answers, q aborts, ignore all is remembered") {
            var s = SessionTests.session(BrowserTests.demo()) { $0.confirmDelete = false }
            _ = s.handle(.char("d"), rows: 24)
            s.showDeleteError(path: "/big", code: EACCES)
            try expectEqual(s.handle(.char("x"), rows: 24), nil)
            try expectEqual(s.handle(.enter, rows: 24), .deleteDecision(.abort))
            try expectEqual(s.mode, .deleting("/big"))
            s.showDeleting("/big/x.bin")
            try expectEqual(s.mode, .deleting("/big/x.bin"))
            s.showDeleteError(path: "/big", code: EACCES)
            _ = s.handle(.char("l"), rows: 24)
            try expectEqual(s.handle(.enter, rows: 24), .deleteDecision(.ignore))
            s.showDeleteError(path: "/big", code: EACCES)
            try expectEqual(s.handle(.char("q"), rows: 24), .deleteDecision(.abort))
            s.showDeleteError(path: "/big", code: EACCES)
            _ = s.handle(.right, rows: 24)
            _ = s.handle(.right, rows: 24)
            try expectEqual(s.ignoreDeleteErrors, false)
            try expectEqual(s.handle(.enter, rows: 24), .deleteDecision(.ignoreAll))
            try expectEqual(s.ignoreDeleteErrors, true)
            s.deleteFinished(s.browser.selected!, next: nil)
            s.showDeleting("x")                                     // only while deleting
            try expectEqual(s.mode, .browser)
        }
    }

    /// A Deleter over an in-memory filesystem: `fail` maps absolute paths to errnos.
    static func fakeFS(_ fail: [String: Int32], _ calls: Box<[String]>) -> DeleteFS {
        DeleteFS(openDir: { p in calls.value.append("open " + p); return fail["open " + p] ?? 0 },
                 unlink: { p in calls.value.append("unlink " + p); return fail[p] ?? 0 },
                 rmdir: { p in calls.value.append("rmdir " + p); return fail[p] ?? 0 })
    }

    final class Box<T> {
        var value: T
        init(_ v: T) { value = v }
    }

    static func deleter(_ t: TestRunner) {
        t("Deleter: depth first, detaching what it deleted, on the real filesystem") {
            try withTempDir { dir in
                let fm = FileManager.default
                let sub = dir.appendingPathComponent("sub")
                try fm.createDirectory(at: sub.appendingPathComponent("deep"), withIntermediateDirectories: true)
                try Data([1]).write(to: sub.appendingPathComponent("deep/f"))
                try Data([2]).write(to: sub.appendingPathComponent("g"))
                let root = try Scanner(options: Options()).scan(Scanner.resolve(dir.path))
                let node = root.children[0]
                var seen: [String] = []
                var d = Deleter()
                d.proceed = { seen.append(Deleter.shownPath($0)); return true }
                try expectEqual(d.delete(node, at: node.path()), false)
                try expect(!fm.fileExists(atPath: sub.path))
                try expect(root.children.isEmpty && node.parent == nil)
                try expectEqual(seen.sorted(), ["/sub", "sub/deep", "sub/deep/f", "sub/g"])
            }
        }
        t("Deleter: errors ask; abort stops, ignore goes on, ENOTEMPTY after a failure is expected") {
            let calls = Box<[String]>([])
            let root = tree(dirNode("/r", [dirNode("d", [fileNode("a", blocks: 1), fileNode("b", blocks: 1)])]))
            let d = root.children[0]
            var asked: [String] = []
            var deleter = Deleter(fs: fakeFS(["/r/d/a": EACCES, "/r/d": ENOTEMPTY], calls))
            deleter.ask = { path, code in asked.append("\(path) \(code)"); return .ignore }
            try expectEqual(deleter.delete(d, at: "/r/d"), false)
            try expectEqual(calls.value, ["open /r/d", "unlink /r/d/a", "unlink /r/d/b", "rmdir /r/d"])
            try expectEqual(asked, ["d/a \(EACCES)"])
            try expectEqual(d.children.map { $0.name }, ["a"])      // a stays, b is gone
            try expect(d.parent === root)
            var abort = Deleter(fs: fakeFS(["/r/d/a": EPERM], Box([])))
            try expectEqual(abort.delete(d, at: "/r/d"), true)
        }
        t("Deleter: ignore all and ignoreErrors stop asking; a stop request ends at the next item") {
            let root = tree(dirNode("/r", [fileNode("a", blocks: 1), fileNode("b", blocks: 1)]))
            var asked = 0
            var d = Deleter(fs: fakeFS(["/r/a": EACCES, "/r/b": EACCES], Box([])))
            d.ask = { _, _ in asked += 1; return .ignoreAll }
            for n in root.children { _ = d.delete(n, at: "/r/" + n.name) }
            try expectEqual(asked, 1)
            try expect(d.ignoreErrors)
            let open = tree(dirNode("/r", [dirNode("d")]))
            var o = Deleter(fs: fakeFS(["open /r/d": EACCES], Box([])))
            o.ask = { path, _ in path == "/d" ? .abort : .ignore }
            try expectEqual(o.delete(open.children[0], at: "/r/d"), true)
            let calls = Box<[String]>([])
            var stop = Deleter(fs: fakeFS([:], calls))
            stop.proceed = { _ in false }
            try expectEqual(stop.delete(root.children[0], at: "/r/a"), true)
            try expect(calls.value.isEmpty)
            try expectEqual(Deleter.join("/", "x"), "/x")
        }
    }

    static func finishing(_ t: TestRunner) {
        t("after deleting: totals recomputed, cursor on the next item, or on the item if it stayed") {
            var s = SessionTests.session(BrowserTests.demo()) { $0.confirmDelete = false }
            let big = s.browser.selected!
            let next = s.browser.items[1]
            _ = s.handle(.char("d"), rows: 24)
            big.detach()
            s.deleteFinished(big, next: next)
            try expectEqual(s.mode, .browser)
            try expectEqual(s.browser.selected?.name, "a.bin")
            try expectEqual(s.browser.root.blocks, 2048)
            let a = s.browser.selected!
            _ = s.handle(.char("d"), rows: 24)
            s.deleteFinished(a, next: s.browser.items[1])            // not deleted
            try expectEqual(s.browser.selected?.name, "a.bin")
        }
        t("--delete-command: gone, replaced by a file, a directory to refresh, error messages") {
            var s = SessionTests.session(BrowserTests.demo()) { $0.confirmDelete = false; $0.deleteCommand = "x" }
            let big = s.browser.selected!
            let next = s.browser.items[1]
            _ = s.handle(.char("d"), rows: 24)
            try expectEqual(s.commandFinished(big, next: next, outcome: CommandOutcome(result: .exited(0), stat: nil)), nil)
            try expectEqual(s.browser.items.compactMap { $0?.name }, ["a.bin", "empty"])
            let a = s.browser.selected!
            var st = EntryStat(stat())
            st.etype = .reg
            st.blocks = 8
            _ = s.handle(.char("d"), rows: 24)
            try expectEqual(s.commandFinished(a, next: nil, outcome: CommandOutcome(result: .exited(3), stat: st)), nil)
            try expectEqual(s.message, ["Command returned with error code 3."])
            try expect(s.browser.selected !== a)
            try expectEqual(s.browser.selected?.name, "a.bin")
            try expectEqual(s.browser.selected?.blocks, 8)
            let empty = s.browser.items[1]!
            st.etype = .dir
            _ = s.handle(.char("x"), rows: 24)                       // close the message
            _ = s.handle(.down, rows: 24)
            _ = s.handle(.char("d"), rows: 24)
            try expectEqual(s.commandFinished(empty, next: nil, outcome: CommandOutcome(result: .signaled(9), stat: st)), .refresh(empty))
            try expectEqual(s.mode, .scanning(ScanScreen()))
            try expectEqual(CommandResult.failed("nope").failureMessage, "Error running command: nope")
            try expectEqual(CommandResult.signaled(9).failureMessage, "Command returned with signal code 9.")
        }
        t("graft keeps the node, replace swaps non-directories") {
            let old = tree(dirNode("/r", [dirNode("d", [fileNode("x", blocks: 1)])]))
            let d = old.children[0]
            let gone = d.children[0]
            Session.graft(tree(dirNode("/r/d", own: 4, [fileNode("y", blocks: 2)])), into: d)
            try expectEqual(d.children.map { $0.name }, ["y"])
            try expect(gone.parent == nil && d.children[0].parent === d)
            try expectEqual(d.ownBlocks, 4)
            var st = EntryStat(stat())
            st.etype = .dir
            try expect(Session.replace(d, in: old, with: st, extended: false) === d)
        }
    }

    static func commands(_ t: TestRunner) {
        t("Command.delete runs sh with NCDU_DELETE_PATH and lstats the path") {
            try withTempDir { dir in
                let file = dir.appendingPathComponent("f")
                try Data([1]).write(to: file)
                var seen: ([String], [String: String])?
                let kept = Command.delete(file.path, command: "trash") { argv, env in
                    seen = (argv, env)
                    return .exited(0)
                }
                try expectEqual(seen?.0, ["/bin/sh", "-c", "trash \"$NCDU_DELETE_PATH\""])
                try expectEqual(seen?.1, ["NCDU_DELETE_PATH": file.path])
                try expectEqual(kept.stat?.etype, .reg)
                let real = Command.delete(file.path, command: "rm")
                try expectEqual(real, CommandOutcome(result: .exited(0), stat: nil))
            }
        }
        t("Command.run reports exit codes, signals and spawn failures") {
            try expectEqual(Command.run(["/usr/bin/false"]), .exited(1))
            try expectEqual(Command.run(["/bin/sh", "-c", "kill -9 $$"]), .signaled(9))
            try expectEqual(Command.run(["/bin/sh", "-c", "test \"$X\" = 1"], env: ["X": "1"]), .exited(0))
            guard case .failed = Command.run(["/nonexistent/tool"]) else { return try expect(false, "spawned") }
        }
    }

    /// Spins the main run loop until `done` or 5 s pass (background jobs report on the main queue).
    static func wait(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    static func controller(_ t: TestRunner) {
        t("WindowController scans, refreshes and deletes on a background thread (never shown)") {
            try withTempDir { dir in
                try Data(count: 5000).write(to: dir.appendingPathComponent("a"))
                try FileManager.default.createDirectory(at: dir.appendingPathComponent("d"), withIntermediateDirectories: true)
                var o = Options()
                o.updateDelay = 0.01
                let wc = WindowController(session: Session.scanning(Scanner.resolve(dir.path), options: o), palette: Palette.preset(.classicBlue))
                try expect(wc.isBusy)
                wc.tick()
                wait { !wc.isBusy }
                wc.tick()
                try expectEqual(wc.session?.mode, .browser)
                try expectEqual(wc.session?.browser.items.compactMap { $0?.name }, ["a", "d"])
                try Data(count: 10).write(to: dir.appendingPathComponent("d/new"))
                wc.key(.char("r"))
                wait { !wc.isBusy }
                try expectEqual(wc.session?.browser.root.items, 3)
                wc.key(.char("d"))
                wc.key(.char("h"))
                wc.key(.enter)
                wait { !wc.isBusy }
                try expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("a").path))
                try expectEqual(wc.session?.browser.items.compactMap { $0?.name }, ["d"])
                try expect(!wc.window.isVisible)
                wc.window.close()
            }
        }
        t("WindowController asks on delete errors, stops on q, and reports Terminal failures") {
            let root = tree(dirNode("/r", [fileNode("a", blocks: 1), fileNode("b", blocks: 1)]))
            var o = Options()
            o.confirmDelete = false
            let wc = WindowController(session: Session(browser: Browser(root: root, options: o)), palette: Palette.preset(.classicBlue))
            // Equal sizes sort by name, descending with the size order: b is the first row.
            wc.deleteFS = fakeFS(["/r/b": EACCES], Box([]))
            wc.key(.char("d"))
            wait { if case .deleteError = wc.session?.mode { return true } else { return false } }
            try expect(wc.grid.screen.lines.contains { $0.contains("Error deleting /b") })
            wc.key(.enter)                                          // abort
            wait { !wc.isBusy }
            try expectEqual(wc.session?.browser.items.compactMap { $0?.name }, ["b", "a"])
            var launched: [String] = []
            wc.runCommand = { argv, _ in launched = argv; return .exited(1) }
            wc.key(.char("b"))
            try expectEqual(launched, ["/usr/bin/open", "-a", "Terminal", "/r"])
            try expectEqual(wc.session?.message, ["Unable to open Terminal: open exited with code 1"])
            wc.key(.char("x"))
            wc.runCommand = { _, _ in .exited(0) }
            wc.key(.char("b"))
            try expectEqual(wc.session?.message, nil)
            try expectEqual(WindowController.openFailure(.signaled(2)), "open was stopped by signal 2")
            try expectEqual(WindowController.openFailure(.failed("x")), "x")
            wc.window.close()
        }
        t("closing the window mid-deletion answers the error box and stops") {
            let root = tree(dirNode("/r", [fileNode("a", blocks: 1)]))
            var o = Options()
            o.confirmDelete = false
            let wc = WindowController(session: Session(browser: Browser(root: root, options: o)), palette: Palette.preset(.classicBlue))
            wc.deleteFS = fakeFS(["/r/a": EACCES], Box([]))
            wc.key(.char("d"))
            wait { if case .deleteError = wc.session?.mode { return true } else { return false } }
            wc.window.close()
            try expect(!wc.isBusy)
            wc.key(.char("q"))                                      // q in a closed window's box: no crash
        }
    }
}
