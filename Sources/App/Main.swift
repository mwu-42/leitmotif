import AppKit

/// One program, two ways: opened as an app, the clusters' window (and the PC page, and the panel by
/// Messages); run as `leitmotif <command>`, the command line.
@main
enum Main {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.count > 1, arguments[1] == "__snapshot" { exit(Picture.run(Array(arguments.dropFirst(2)))) }
        // AppKit's own launch arguments (-NSDocumentRevisionsDebugMode, -psn_…) mean the app.
        let isApp = arguments.count == 1 || arguments[1].hasPrefix("-NS") || arguments[1].hasPrefix("-psn") || arguments[1].hasPrefix("-Apple")
        if !isApp { exit(CLI.run(Array(arguments.dropFirst()))) }
        // Typed in a terminal with nothing after it: what it does, not a second app.
        if arguments.count == 1, isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 { exit(CLI.run(["help"])) }
        // One leitmotif at a time (two would each save their own clusters over the other's).
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: "local.leitmotif").filter { $0.processIdentifier != getpid() }
        if let running = others.first {
            running.activate()
            exit(0)
        }
        LeitmotifApp.run()
    }
}
