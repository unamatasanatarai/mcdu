import AppKit

@main
struct AppMain {
    // Retain strong reference to delegate for the lifetime of NSApp.run()
    private static var appDelegate: AppDelegate?

    static func main() {
        let invocation: Invocation
        do {
            invocation = try OptionParser.parse(argv: Array(CommandLine.arguments.dropFirst()), environment: .live)
        } catch {
            // stderr in a terminal; an alert when started from Finder (SPEC.md §12.1).
            AppDelegate.fatal("\(error)")
        }
        switch invocation.action {
        case .help: exitPrinting(HelpText.usage)
        case .version: exitPrinting(HelpText.version())
        case .run: break
        }
        if invocation.exportFile != nil { exit(Headless.run(invocation)) }
        startApplication(invocation)
    }

    private static func exitPrinting(_ text: String) -> Never {
        Headless.writeAll(text, to: STDOUT_FILENO)
        exit(0)
    }

    private static func startApplication(_ invocation: Invocation) {
        ProcessInfo.processInfo.processName = AppConfig.appName
        let app = NSApplication.shared
        autoreleasepool {
            let delegate = AppDelegate(invocation: invocation)
            appDelegate = delegate
            app.delegate = delegate
        }
        app.run()
    }
}
