import Foundation

/// Whether there's a newer leitmotif: its own copy of its source (the folder it was built from, which build.sh
/// writes into the app) asked, through git, whether the branch it follows has moved on. A `git fetch` there is
/// all that goes out, to wherever it was cloned from; nothing of Messages.
enum Updates {
    /// How often it looks by itself.
    static let every: TimeInterval = 7 * 24 * 3600

    static func due(after last: Date?, now: Date = Date()) -> Bool { last.map { now.timeIntervalSince($0) >= every } ?? true }

    enum Outcome: Equatable, Sendable {
        case upToDate
        /// So many commits to take in.
        case behind(Int)
        case failed(String)
    }

    /// Fetches what the copy's branch follows and counts the commits it has that the copy hasn't. Slow (the
    /// network): off the main thread.
    static func check(_ source: URL) -> Outcome {
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent(".git").path) else {
            return .failed("its source folder isn't a git copy any more")
        }
        // Never waiting on a password: a fetch that would ask fails instead.
        let git = ["GIT_TERMINAL_PROMPT=0", "GIT_SSH_COMMAND=ssh -o BatchMode=yes", "/usr/bin/git", "-C", source.path]
        guard let fetched = try? Spawn.run("/usr/bin/env", git + ["fetch", "--quiet"], wait: 60) else { return .failed("git didn't run") }
        guard !fetched.timedOut, fetched.status == 0 else { return .failed("couldn't reach where it was downloaded from") }
        guard let counted = try? Spawn.run("/usr/bin/env", git + ["rev-list", "--count", "HEAD..@{upstream}"], wait: 10), counted.status == 0,
              let count = Int(counted.output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .failed("its copy doesn't follow a branch")
        }
        return count > 0 ? .behind(count) : .upToDate
    }
}
