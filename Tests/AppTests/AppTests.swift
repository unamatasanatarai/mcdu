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
        t("Main menu has app and window menus with standard shortcuts") {
            let menu = AppDelegate.makeMainMenu(target: AppDelegate())
            try expectEqual(menu.items.map { $0.title }, ["mcdu", "Window"])
            let app = try menu.items[0].submenu.unwrap()
            try expect(app.items.contains { $0.title == "Quit mcdu" && $0.keyEquivalent == "q" })
            try expect(app.items.contains { $0.title == "About mcdu" })
        }
        t("Main window is titled with the display name and is not shown") {
            let win = AppDelegate().createWindow()
            try expectEqual(win.title, "MacOS disk usage")
            try expect(!win.isReleasedWhenClosed)
            try expect(!win.isVisible)
        }
        t("loadSession: nothing, an export (-f), a scan, and errors") {
            try expect(try AppDelegate.loadSession(Invocation()) == nil)
            try withTempDir { dir in
                let export = dir.appendingPathComponent("e.json")
                try #"[1,2,{"progname":"ncdu"},[{"name":"/x"},{"name":"f","asize":5,"dsize":4096}]]"#
                    .write(to: export, atomically: true, encoding: .utf8)
                var inv = Invocation()
                inv.importFile = export.path
                let imported = try AppDelegate.loadSession(inv).unwrap()
                try expectEqual(imported.browser.imported, true)
                try expectEqual(imported.browser.items.compactMap { $0?.name }, ["f"])
                inv = Invocation()
                inv.scanDir = dir.path
                let scanning = try AppDelegate.loadSession(inv).unwrap()
                try expectEqual(scanning.mode, .scanning(ScanScreen()))
                try expectEqual(scanning.browser.root.name, Scanner.resolve(dir.path))
                inv = Invocation()
                inv.importFile = dir.appendingPathComponent("missing").path
                var failed = false
                do { _ = try AppDelegate.loadSession(inv) } catch { failed = true }
                try expect(failed)
            }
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
            try expectEqual(wc.session?.mode, .browser)
            wc.key(.char("q"))
            try expect(closed)
            try expect(!wc.window.isVisible)
            let empty = WindowController(session: nil, palette: Palette.preset(.classicBlue))
            empty.key(.char("q"))
            try expect(empty.session == nil)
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
