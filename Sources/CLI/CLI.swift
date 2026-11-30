import Foundation

/// `leitmotif boards --json`: the snapshot Oyl reads, as the app last wrote it (the same as
/// `boards.json` in leitmotif's folder). It reads that file only, never Messages, so it needs no
/// permission. Honours `LEITMOTIF_HOME`.
enum CLI {
    static let usage = """
        leitmotif: your iMessages on boards.

          leitmotif boards           the boards, their chats and how many are new
          leitmotif boards --json    the same as JSON (what Oyl reads; see docs/oyl-integration.md)

        Opened as an app (with no command), it shows the boards.

        """

    static func run(_ arguments: [String]) -> Int32 {
        switch arguments.first {
        case "boards":
            guard let data = try? Data(contentsOf: Paths.snapshot) else {
                FileHandle.standardError.write(Data("leitmotif: no boards yet (open leitmotif once, and it writes them)\n".utf8))
                return 1
            }
            if arguments.contains("--json") {
                FileHandle.standardOutput.write(data)
                if data.last != UInt8(ascii: "\n") { FileHandle.standardOutput.write(Data("\n".utf8)) }
                return 0
            }
            guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
                FileHandle.standardError.write(Data("leitmotif: the boards' file couldn't be read\n".utf8))
                return 1
            }
            print(describe(snapshot), terminator: "")
            return 0
        case "help", "--help", "-h":
            print(usage, terminator: "")
            return 0
        default:
            FileHandle.standardError.write(Data(usage.utf8))
            return 2
        }
    }

    static func describe(_ snapshot: Snapshot) -> String {
        var out = snapshot.readable ? "" : "(leitmotif can't read Messages: it needs Full Disk Access)\n"
        if snapshot.boards.isEmpty { out += "No boards yet.\n" }
        for board in snapshot.boards {
            out += board.name + (board.unread > 0 ? "  (\(board.unread) new)" : "") + "\n"
            for chat in board.chats { out += "  " + (chat.unread > 0 ? "● " : "  ") + chat.name + (chat.unread > 0 ? "  \(chat.unread)" : "") + "\n" }
        }
        return out
    }
}
