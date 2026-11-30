import Foundation

/// Runs a send plan with `osascript`, each script line its own `-e` and what's sent as its arguments.
/// The first time, macOS asks the owner whether leitmotif may control Messages. What osascript says
/// can hold a number or a message's words, so it's shown to the owner, never logged.
struct Osascript: ScriptRunner {
    func run(_ plan: SendPlan) async throws -> String {
        try await Task.detached(priority: .userInitiated) { () throws -> String in
            let (status, out, err) = try Self.process("/usr/bin/osascript",
                                                      plan.script.split(separator: "\n").flatMap { ["-e", String($0)] } + plan.arguments, wait: 90)
            guard status == 0 else { throw SendError(Self.reason(err)) }
            return out
        }.value
    }

    /// osascript's complaint, in the owner's words.
    static func reason(_ said: String) -> String {
        if said.contains("-1743") || said.contains("Not authorized to send Apple events") {
            return "leitmotif isn't allowed to control Messages: allow it in System Settings, Privacy & Security, Automation"
        }
        if said.contains("-1728") || said.contains("Can’t get") || said.contains("Can't get") { return "Messages couldn't find that chat" }
        if said.contains("-1712") || said.contains("timed out") { return "Messages didn't answer in time" }
        if let start = said.range(of: "execution error: ") {
            let words = said[start.upperBound...].prefix { $0 != "(" }.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { return words }
        }
        return "Messages didn't send it"
    }

    /// A voice message (CAF) as M4A, for a browser on Windows.
    static let m4a: @Sendable (URL) -> Data? = { url in
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("leitmotif-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: out) }
        guard let (status, _, _) = try? process("/usr/bin/afconvert", ["-f", "m4af", "-d", "aac", url.path, out.path], wait: 30), status == 0 else { return nil }
        return try? Data(contentsOf: out)
    }

    /// Runs a program, giving up after `wait` seconds: its status, and what it said.
    nonisolated static func process(_ path: String, _ arguments: [String], wait: TimeInterval) throws -> (Int32, String, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let stuck = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + wait, execute: stuck)
        let said = out.fileHandleForReading.readDataToEndOfFile()
        let complained = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stuck.cancel()
        return (process.terminationStatus, String(decoding: said, as: UTF8.self), String(decoding: complained, as: UTF8.self))
    }
}
