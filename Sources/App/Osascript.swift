import Foundation

/// Runs a send plan with `osascript`, each script line its own `-e` and what's sent as its arguments
/// (passed byte for byte, see `Spawn`). The first time, macOS asks the owner whether leitmotif may
/// control Messages. What osascript says can hold a number or a message's words, so it's shown to the
/// owner, never logged.
struct Osascript: ScriptRunner {
    /// Longer than an Apple event's own two-minute wait, so a slow Messages answers before this gives up.
    static let wait: TimeInterval = 150

    func run(_ plan: SendPlan) async throws -> String {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<String, Error>) in
            // A thread of its own: it waits on osascript, and mustn't hold up Swift's shared threads.
            Thread.detachNewThread {
                do {
                    let result = try Spawn.run("/usr/bin/osascript", plan.script.split(separator: "\n").flatMap { ["-e", String($0)] } + plan.arguments,
                                               wait: Self.wait)
                    if result.status == 0 { done.resume(returning: result.output) } else { done.resume(throwing: Self.error(result)) }
                } catch {
                    done.resume(throwing: SendError("Couldn't start osascript (\((error as? Spawn.Failure)?.code ?? -1))"))
                }
            }
        }
    }

    /// osascript's complaint, in the owner's words, and how sure it is that nothing went.
    static func error(_ result: Spawn.Result) -> SendError {
        let said = result.errors
        if result.timedOut || result.status > 128 {
            return SendError("Messages took too long to answer: it may have sent it, so look in Messages before trying again", kind: .uncertain)
        }
        if said.contains("-1743") || said.contains("Not authorized to send Apple events") {
            return SendError("leitmotif isn't allowed to control Messages: allow it in System Settings, Privacy & Security, Automation", kind: .notAllowed)
        }
        if said.contains("-1728") || said.contains("Can’t get") || said.contains("Can't get") {
            return SendError("Messages couldn't find that chat", kind: .notFound)
        }
        if said.contains("-1712") || said.contains("timed out") {
            return SendError("Messages didn't answer in time: it may have sent it, so look in Messages before trying again", kind: .uncertain)
        }
        if let start = said.range(of: "execution error: ") {
            let words = said[start.upperBound...].prefix { $0 != "(" }.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { return SendError(words) }
        }
        return SendError("Messages didn't send it")
    }

    /// A voice message (CAF) as M4A, for a browser on Windows.
    static let m4a: @Sendable (URL) -> Data? = { url in
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("leitmotif-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: out) }
        guard let result = try? Spawn.run("/usr/bin/afconvert", ["-f", "m4af", "-d", "aac", url.path, out.path], wait: 30), result.status == 0 else { return nil }
        return try? Data(contentsOf: out)
    }
}
