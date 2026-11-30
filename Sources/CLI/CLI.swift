import Foundation

/// `leitmotif clusters --json`: the snapshot Oyl reads, as the app last wrote it (the same as
/// `clusters.json` in leitmotif's folder). It reads that file only, never Messages, so it needs no
/// permission. Honours `LEITMOTIF_HOME`.
enum CLI {
    static let usage = """
        leitmotif: your iMessages in clusters.

          leitmotif clusters           the clusters, their chats and how many are new
          leitmotif clusters --json    the same as JSON (what Oyl reads; see docs/oyl-integration.md)
          leitmotif boards [--json]    the same (their old name, kept for now)

        Opened as an app (with no command), it shows the clusters.

        """

    static func run(_ arguments: [String]) -> Int32 {
        switch arguments.first {
        // "boards" is what they were called before (kept for a while: docs/oyl-changes.md, entry 3).
        case "clusters", "boards":
            #if LEITMOTIF_NO_OYL
            FileHandle.standardError.write(Data("leitmotif: built without the clusters' snapshot (./build.sh --without oyl), so there's nothing to print\n".utf8))
            return 1
            #else
            guard let data = try? Data(contentsOf: Paths.snapshot) else {
                FileHandle.standardError.write(Data("leitmotif: no clusters yet (open leitmotif once, and it writes them)\n".utf8))
                return 1
            }
            if arguments.contains("--json") {
                FileHandle.standardOutput.write(data)
                if data.last != UInt8(ascii: "\n") { FileHandle.standardOutput.write(Data("\n".utf8)) }
                return 0
            }
            guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
                FileHandle.standardError.write(Data("leitmotif: the clusters' file couldn't be read\n".utf8))
                return 1
            }
            print(describe(snapshot), terminator: "")
            return 0
            #endif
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
        if snapshot.clusters.isEmpty { out += "No clusters yet.\n" }
        for cluster in snapshot.clusters {
            out += cluster.name + (cluster.unread > 0 ? "  (\(cluster.unread) new)" : "") + "\n"
            let line = { (chat: Snapshot.ChatEntry, indent: String) in indent + (chat.unread > 0 ? "● " : "  ") + chat.name + (chat.unread > 0 ? "  \(chat.unread)" : "") + "\n" }
            let inSub = Set((cluster.subclusters ?? []).flatMap(\.chats))
            for chat in cluster.chats where !inSub.contains(chat.id) { out += line(chat, "  ") }
            for sub in cluster.subclusters ?? [] {
                out += "  " + sub.name + "\n"
                for id in sub.chats { if let chat = cluster.chats.first(where: { $0.id == id }) { out += line(chat, "    ") } }
            }
        }
        return out
    }
}
