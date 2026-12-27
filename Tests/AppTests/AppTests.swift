import Cocoa

enum AppTests {
    static func run(_ t: TestRunner) {
        t("AppConfig falls back to mcdu names without a bundle") {
            try expectEqual(AppConfig.appName, "mcdu")
            try expectEqual(AppConfig.displayName, "MacOS disk usage")
            try expectEqual(AppConfig.bundleIdentifier.isEmpty, false)
            try expect(!AppConfig.version.isEmpty && !AppConfig.buildNumber.isEmpty)
        }
        t("AppConfig.firstNonEmpty skips nil and empty values") {
            try expectEqual(AppConfig.firstNonEmpty([nil, "", "a", "b"]), "a")
            try expectEqual(AppConfig.firstNonEmpty([nil, ""]), nil)
        }
        t("AppConfig.trimmedContents handles missing and present resources") {
            try expectEqual(AppConfig.trimmedContents(ofResource: "NOPE_\(UUID().uuidString)"), nil)
            try withTempDir { dir in
                try "  1.2.3\n".write(to: dir.appendingPathComponent("VERSION"), atomically: true, encoding: .utf8)
                let bundle = try Bundle(path: dir.path).unwrap()
                try expectEqual(AppConfig.trimmedContents(ofResource: "VERSION", in: bundle), "1.2.3")
            }
        }
        t("main menu: app, File, Edit, View, Window and Help with their shortcuts and targets") {
            let delegate = AppDelegate()
            let menu = AppDelegate.makeMainMenu(target: delegate)
            try expectEqual(menu.items.map { $0.title }, ["mcdu", "File", "Edit", "View", "Window", "Help"])
            let app = try menu.items[0].submenu.unwrap()
            try expect(app.items.contains { $0.title == "Quit mcdu" && $0.keyEquivalent == "q" })
            try expect(app.items.contains { $0.title == "About mcdu" })
            func entries(_ i: Int) throws -> [String] {
                try menu.items[i].submenu.unwrap().items.filter { !$0.isSeparatorItem }.map { item in
                    let mods = item.keyEquivalentModifierMask.contains(.shift) ? "⇧" : ""
                    let target = item.target === delegate ? "app" : (item.target == nil ? "window" : "?")
                    return "\(item.title) \(mods)⌘\(item.keyEquivalent) \(NSStringFromSelector(item.action!)) \(target)"
                }
            }
            try expectEqual(try entries(1), ["Open… ⌘o openDocument: app", "Open Export… ⇧⌘o openExport: app",
                                             "Export… ⇧⌘e exportTree: window", "Close Window ⌘w performClose: window"])
            try expectEqual(try entries(2), ["Copy Path ⌘c copyPath: window"])
            try expectEqual(try entries(3), ["Bigger ⌘+ biggerFont: app", "Smaller ⌘- smallerFont: app",
                                             "Actual Size ⌘0 actualSize: app"])
            try expectEqual(try entries(4), ["Minimize ⌘m performMiniaturize: window", "Zoom ⌘ performZoom: window"])
            try expectEqual(try entries(5), ["mcdu Help ⌘? showHelp: window"])
        }
        t("a window is titled with the display name, sized 100×30 cells, and not shown") {
            let wc = WindowController(session: SessionTests.session(), palette: Palette.preset(.classicBlue))
            let win = wc.window
            try expectEqual(win.title, "MacOS disk usage")
            try expect(!win.isReleasedWhenClosed)
            try expect(!win.isVisible)
            try expect(wc.grid.grid == (30, 100))
            try expectEqual(win.contentMinSize, wc.grid.size(rows: 10, cols: 60))
            try expectEqual(wc.grid.screen.rows, 30)
            win.close()
        }
        t("launchSession: export (-f), directory, current directory from a shell, panel from Finder") {
            try expect(try AppDelegate.launchSession(Invocation(), fromFinder: true) == nil)
            let here = try AppDelegate.launchSession(Invocation(), fromFinder: false).unwrap()
            try expectEqual(here.browser.root.name, Scanner.resolve("."))
            try withTempDir { dir in
                let export = dir.appendingPathComponent("e.json")
                try #"[1,2,{"progname":"ncdu"},[{"name":"/x"},{"name":"f","asize":5,"dsize":4096}]]"#
                    .write(to: export, atomically: true, encoding: .utf8)
                var inv = Invocation()
                inv.importFile = export.path
                let imported = try AppDelegate.launchSession(inv, fromFinder: true).unwrap()
                try expectEqual(imported.browser.imported, true)
                try expectEqual(imported.browser.items.compactMap { $0?.name }, ["f"])
                inv = Invocation()
                inv.scanDir = dir.path
                let scanning = try AppDelegate.launchSession(inv, fromFinder: true).unwrap()
                try expectEqual(scanning.mode, .scanning(ScanScreen()))
                try expectEqual(scanning.browser.root.name, Scanner.resolve(dir.path))
                inv = Invocation()
                inv.importFile = dir.appendingPathComponent("missing").path
                var failed = false
                do { _ = try AppDelegate.launchSession(inv, fromFinder: true) } catch { failed = true }
                try expect(failed)
                try expect(!AppDelegate.launchedFromFinder)              // the tests run from a shell
            }
        }
        t("Dock drop / Open With: folders scan, files import, windows close cleanly (never shown)") {
            try withTempDir { dir in
                let export = dir.appendingPathComponent("e.json")
                try #"[1,2,{"progname":"ncdu"},[{"name":"/x"}]]"#.write(to: export, atomically: true, encoding: .utf8)
                let delegate = AppDelegate()
                delegate.interactive = false
                delegate.application(NSApp, open: [dir, export])
                try expectEqual(delegate.controllers.count, 2)
                try expectEqual(delegate.controllers[1].session.browser.imported, true)
                try expect(delegate.controllers.allSatisfy { !$0.window.isVisible })
                TaskTests.wait { !delegate.controllers[0].isBusy }
                delegate.controllers.forEach { $0.window.close() }
                try expect(delegate.controllers.isEmpty)
                try expect(AppDelegate.isDirectory(dir.path) && !AppDelegate.isDirectory(export.path))
            }
        }
        t("start opens the first window from the command line (never shown)") {
            var inv = Invocation()
            inv.importFile = nil
            try withTempDir { dir in
                inv.scanDir = dir.path
                let delegate = AppDelegate(invocation: inv)
                delegate.interactive = false
                delegate.start(fromFinder: false)
                try expectEqual(delegate.controllers.count, 1)
                TaskTests.wait { !delegate.controllers[0].isBusy }
                delegate.controllers[0].window.close()
            }
        }
        t("font size: stored in defaults, clamped to 9–28, applied to every window") {
            let suite = "mcdu-tests-\(UUID().uuidString)"
            let defaults = try UserDefaults(suiteName: suite).unwrap()
            defer { defaults.removePersistentDomain(forName: suite) }
            let delegate = AppDelegate()
            delegate.interactive = false
            delegate.defaults = defaults
            try expectEqual(delegate.fontSize, 13)
            delegate.open(SessionTests.session())
            delegate.biggerFont(nil)
            try expectEqual(delegate.fontSize, 14)
            try expectEqual(delegate.controllers[0].grid.fontSize, 14)
            delegate.smallerFont(nil)
            delegate.smallerFont(nil)
            try expectEqual(delegate.fontSize, 12)
            delegate.actualSize(nil)
            try expectEqual(delegate.fontSize, 13)
            delegate.setFontSize(100)
            try expectEqual(delegate.fontSize, 28)
            defaults.set(3.0, forKey: AppDelegate.fontSizeKey)
            try expectEqual(delegate.fontSize, 9)
            delegate.controllers.forEach { $0.window.close() }
        }
        t("WindowController routes keys, redraws, and closes on q (never shown)") {
            let session = Session(browser: Browser(root: BrowserTests.demo(), options: Options()))
            let wc = WindowController(session: session, palette: Palette.preset(.classicBlue))
            var closed = false
            wc.onClose = { _ in closed = true }
            wc.grid.screen = Screen(rows: 1, cols: 1)
            wc.redraw()
            try expect(wc.grid.screen.lines[0].hasPrefix("mcdu "), wc.grid.screen.lines[0])
            wc.key(.char("?"))
            try expect(wc.grid.screen.lines.contains { $0.contains("mcdu help") })
            wc.key(.char("x"))
            try expectEqual(wc.session.mode, .browser)
            wc.key(.char("q"))
            try expect(closed)
            try expect(!wc.window.isVisible)
        }
        t("window menu actions: Copy Path, Help, Export, validation, mouse, font") {
            let wc = WindowController(session: SessionTests.session(BrowserTests.demo()), palette: Palette.preset(.classicBlue))
            let board = NSPasteboard(name: NSPasteboard.Name("mcdu-tests-\(UUID().uuidString)"))
            defer { board.releaseGlobally() }
            wc.pasteboard = board
            wc.copyPath(nil)
            try expectEqual(board.string(forType: .string), "/tmp/demo/big")
            let copy = NSMenuItem(title: "", action: #selector(WindowController.copyPath(_:)), keyEquivalent: "")
            try expect(wc.validateMenuItem(copy))
            wc.click(row: 3, col: 20, double: false)
            try expectEqual(wc.session.browser.selected?.name, "a.bin")
            wc.scroll(lines: 1)
            try expectEqual(wc.session.browser.selected?.name, "big")
            wc.click(row: 2, col: 20, double: true)
            try expectEqual(wc.session.browser.path, "/tmp/demo/big")
            wc.showHelp(nil)
            try expect(wc.grid.screen.lines.contains { $0.contains("mcdu help") })
            try expect(!wc.validateMenuItem(copy))
            try expect(!WindowController.isEnabled(#selector(WindowController.showHelp(_:)), wc.session))
            try expect(WindowController.isEnabled(#selector(WindowController.exportTree(_:)), wc.session))
            try expect(WindowController.isEnabled(#selector(NSWindow.performClose(_:)), wc.session))
            wc.copyPath(nil)                                         // nothing selected while help is open
            try expectEqual(board.string(forType: .string), "/tmp/demo/big")
            let busy = WindowController(session: Session.scanning("/nonexistent-mcdu-test", options: Options()),
                                        palette: Palette.preset(.classicBlue))
            busy.exportTree(nil)                                     // nothing to export yet: no panel
            try expect(busy.window.attachedSheet == nil)
            TaskTests.wait { !busy.isBusy }
            busy.window.close()
            var opened: [URL] = []
            wc.openURL = { opened.append($0) }
            wc.key(.char("x"))                                      // close help
            wc.key(.char("?"))
            wc.key(.char("3"))
            let row = try wc.grid.screen.lines.firstIndex { $0.contains("github.com") }.unwrap()
            let col = try wc.grid.screen.lines[row].range(of: "https://github").map { wc.grid.screen.lines[row].distance(from: wc.grid.screen.lines[row].startIndex, to: $0.lowerBound) }.unwrap()
            wc.click(row: row, col: col + 3, double: false)
            try expectEqual(opened, [URL(string: AppConfig.repositoryURL)!])
            wc.click(row: row, col: 1, double: false)                // not on the link
            try expectEqual(opened.count, 1)
            wc.key(.char("x"))
            try expect(wc.grid.screen.lines.last?.hasPrefix("i Info  d Delete  r Refresh") == true)
            wc.key(.down)                                           // off the /.. row: i needs an item
            wc.click(row: wc.grid.grid.rows - 1, col: 1, double: false)
            guard case .info = wc.session.mode else { return try expect(false, "Info button") }
            wc.key(.escape)
            wc.setFontSize(20)
            try expectEqual(wc.grid.fontSize, 20)
            try withTempDir { dir in
                let url = dir.appendingPathComponent("out.json")
                wc.save(wc.session.browser.root, response: .OK, to: url)
                wc.save(wc.session.browser.root, response: .OK, to: nil)
                wc.save(wc.session.browser.root, response: .cancel, to: dir.appendingPathComponent("no.json"))
                try expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("no.json").path))
                let back = try JSONImport.load(url.path, extended: false)
                try expectEqual(back.name, "/tmp/demo")
                try expectEqual(back.blocks, wc.session.browser.root.blocks)
            }
            wc.window.close()
        }
        t("App quits after the last window closes") {
            try expect(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApp))
        }
        t("About credits link to the repository") {
            let credits = AppDelegate.aboutCreditsAttributedString()
            try expectEqual(credits.string, AppConfig.repositoryURL)
            let link = credits.attribute(.link, at: 0, effectiveRange: nil) as? URL
            try expectEqual(link?.absoluteString, AppConfig.repositoryURL)
        }
    }
}

extension Optional {
    func unwrap(file: StaticString = #file, line: UInt = #line) throws -> Wrapped {
        guard let value = self else { throw TestFailure(description: "unexpected nil (\(file):\(line))") }
        return value
    }
}
