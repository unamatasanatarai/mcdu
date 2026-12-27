import Cocoa

@main
struct TestMain {
    static func main() {
        _ = NSApplication.shared // AppKit objects need an application instance; nothing is shown.
        var passed = 0
        var failed = 0
        let start = CFAbsoluteTimeGetCurrent()
        let runTest: TestRunner = { name, block in
            let testStart = CFAbsoluteTimeGetCurrent()
            do {
                try block()
                passed += 1
            } catch {
                print("  ❌ FAIL: \(name) - \(error)")
                failed += 1
            }
            let seconds = CFAbsoluteTimeGetCurrent() - testStart
            if seconds > 1 { print(String(format: "  🐢 SLOW: %@ (%.1f s)", name, seconds)) }
        }
        for (name, suite) in suites {
            print("--- \(name)")
            suite(runTest)
        }
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        print(String(format: "Summary: %d passed | %d failed (%.0f ms)", passed, failed, ms))
        if failed > 0 { exit(1) }
    }

    static let suites: [(String, (TestRunner) -> Void)] = [
        ("App", AppTests.run),
        ("Format", FormatTests.run),
        ("Options", OptionsTests.run),
        ("Model", ModelTests.run),
        ("Exclude", ExcludeTests.run),
        ("Scanner", ScannerTests.run),
        ("JSONExport", JSONExportTests.run),
        ("JSONImport", JSONImportTests.run),
        ("Headless", HeadlessTests.run),
        ("Screen", ScreenTests.run),
        ("GridView", GridViewTests.run),
        ("Browser", BrowserTests.run),
        ("Session", SessionTests.run),
        ("Tasks", TaskTests.run),
    ]
}
