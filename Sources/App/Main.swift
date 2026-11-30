import AppKit

/// One program, two ways: opened as an app, the boards' window (and the PC page, and the panel by
/// Messages); run as `leitmotif <command>`, the command line.
@main
enum Main {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.count > 1, arguments[1] == "__snapshot" { exit(Picture.run(Array(arguments.dropFirst(2)))) }
        // AppKit's own launch arguments (-NSDocumentRevisionsDebugMode, -psn_…) mean the app.
        let isApp = arguments.count == 1 || arguments[1].hasPrefix("-NS") || arguments[1].hasPrefix("-psn") || arguments[1].hasPrefix("-Apple")
        if !isApp { exit(CLI.run(Array(arguments.dropFirst()))) }
        LeitmotifApp.run()
    }
}
