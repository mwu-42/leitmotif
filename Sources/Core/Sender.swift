// The AppleScript in this file (`toChat`, `toPerson`, `fileToChat`, `fileToPerson`) is adapted from
// BlueBubbles server's packages/server/src/server/api/apple/scripts.ts (github.com/BlueBubblesApp/
// bluebubbles-server), licensed under the Apache License 2.0 (third_party/bluebubbles-server-LICENSE).
// Changed here: what's sent is passed as the script's arguments (argv) instead of being escaped into the
// script, and each script does one send. The rest of this file is leitmotif's own.

import Foundation

/// An AppleScript to run, and what it's given (as `argv`, so nothing sent is ever spliced into the
/// script: no escaping, nothing to inject).
struct SendPlan: Equatable, Sendable, Codable {
    var script: String
    var arguments: [String]
}

/// Runs a plan: `osascript` in the app; in tests, something that only records it.
protocol ScriptRunner: Sendable {
    func run(_ plan: SendPlan) async throws -> String
}

/// The dry run: what would have been run, never run.
final class DryRun: ScriptRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var ran: [SendPlan] = []
    /// Fail the first `failing` plans (to try the fallback), as `failure` says.
    var failing = 0
    var failure = SendError("dry run: told it couldn't find the chat", kind: .notFound)

    var plans: [SendPlan] { lock.withLock { ran } }

    func run(_ plan: SendPlan) async throws -> String {
        try lock.withLock {
            ran.append(plan)
            if failing > 0 {
                failing -= 1
                throw failure
            }
            return ""
        }
    }
}

struct SendError: Error, Equatable, Sendable, CustomStringConvertible {
    /// What went wrong, as far as anyone can tell: only `notFound` is sure the message didn't go, so only
    /// it lets the next plan be tried (anything else could send it twice).
    enum Kind: Equatable, Sendable {
        /// Messages has no such chat (-1728): nothing was sent.
        case notFound
        /// leitmotif may not control Messages (-1743): nothing was sent.
        case notAllowed
        /// It timed out or was stopped: it may have gone.
        case uncertain
        /// Anything else.
        case failed
    }

    var description: String
    var kind: Kind = .failed
    init(_ description: String, kind: Kind = .failed) {
        self.description = description
        self.kind = kind
    }

    /// Sure the message didn't go (so its staged file can go too).
    var isDefinite: Bool { kind == .notFound || kind == .notAllowed }
}

/// Sending through Messages itself, by AppleScript (as BlueBubbles does without its Private API): to the
/// chat by its id; for a one-to-one chat, failing that, to the person on iMessage.
enum Sender {
    static let toChat = """
        on run argv
        set chatID to item 1 of argv
        set theText to item 2 of argv
        tell application "Messages"
        set targetChat to a reference to chat id chatID
        send theText to targetChat
        end tell
        end run
        """

    static let toPerson = """
        on run argv
        set theAddress to item 1 of argv
        set theText to item 2 of argv
        tell application "Messages"
        set targetService to 1st account whose service type = iMessage
        set targetBuddy to participant theAddress of targetService
        send theText to targetBuddy
        end tell
        end run
        """

    // The delay lets Messages take the file in before osascript ends (BlueBubbles' finding).
    static let fileToChat = """
        on run argv
        set chatID to item 1 of argv
        tell application "Messages"
        set theFile to (item 2 of argv) as POSIX file
        set targetChat to a reference to chat id chatID
        send theFile to targetChat
        end tell
        delay 1
        end run
        """

    static let fileToPerson = """
        on run argv
        set theAddress to item 1 of argv
        tell application "Messages"
        set theFile to (item 2 of argv) as POSIX file
        set targetService to 1st account whose service type = iMessage
        set targetBuddy to participant theAddress of targetService
        send theFile to targetBuddy
        end tell
        delay 1
        end run
        """

    /// The plans for sending `text` to `chat`, the first tried first.
    static func plans(text: String, to chat: Chat) -> [SendPlan] {
        plans(chat: chat, toChat: toChat, toPerson: toPerson, payload: text)
    }

    /// The plans for sending the file at `file` (already somewhere Messages can read it: see `stage`).
    static func plans(file: URL, to chat: Chat) -> [SendPlan] {
        plans(chat: chat, toChat: fileToChat, toPerson: fileToPerson, payload: file.path)
    }

    private static func plans(chat: Chat, toChat: String, toPerson: String, payload: String) -> [SendPlan] {
        var plans = chat.guids.prefix(1).map { SendPlan(script: toChat, arguments: [$0, payload]) }
        if !chat.isGroup, let person = chat.handles.first ?? (chat.identifier.hasPrefix("chat") ? nil : chat.identifier) {
            plans.append(SendPlan(script: toPerson, arguments: [person, payload]))
        }
        return plans
    }

    /// Tries each plan in turn until one works, going on to the next only when Messages said it has no
    /// such chat (anything else, a timeout above all, may have sent it already). Nil when sent; else why not.
    static func send(_ plans: [SendPlan], with runner: ScriptRunner) async -> SendError? {
        guard !plans.isEmpty else { return SendError("leitmotif doesn't know how to reach this chat", kind: .notFound) }
        // A NUL can't be passed to a program (and means nothing in a message).
        let plans = plans.map { SendPlan(script: $0.script, arguments: $0.arguments.map(withoutNUL)) }
        var last = SendError("not sent")
        for plan in plans {
            do {
                _ = try await runner.run(plan)
                return nil
            } catch let error as SendError {
                last = error
            } catch {
                last = SendError(error.localizedDescription)
            }
            if last.kind != .notFound { return last }
        }
        return last
    }

    /// Where a file to send is put first: Messages sends files from its own attachments folder without
    /// copying them again, so they're kept (as BlueBubbles keeps its own). Each in a folder of its own,
    /// so names never collide.
    static func stage(_ data: Data, named name: String, in folder: URL) throws -> URL {
        let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appendingPathComponent(Attachments.safeName(name))
        try data.write(to: file)
        return file
    }

    /// Every NUL taken out, however it's combined (a plain search can miss one followed by an accent).
    static func withoutNUL(_ text: String) -> String { String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 != "\u{0}" })) }

    /// The folder for files to send: in Messages' own attachments folder.
    static var outgoing: URL { Paths.messages.appendingPathComponent("Attachments/leitmotif", isDirectory: true) }
}
