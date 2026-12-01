import Foundation
import ImageIO
import Network
import UniformTypeIdentifiers

/// leitmotif's checks: headless, on a synthetic database made here, sending only through the dry run.
/// Run with ./test.sh (which points LEITMOTIF_HOME and LEITMOTIF_CHATDB at a scratch folder).
@main
@MainActor
enum Tests {
    static var failures = 0
    static var passed = 0
    static var scratch: URL!

    static func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
        if ok { passed += 1 } else {
            failures += 1
            print("✗ line \(line): \(what())")
        }
    }

    static func main() async {
        let environment = ProcessInfo.processInfo.environment
        guard let home = environment["LEITMOTIF_HOME"], let db = environment["LEITMOTIF_CHATDB"],
              !home.contains("/Library/"), !db.contains("/Library/Messages") else {
            print("Run the tests with ./test.sh: they need a scratch LEITMOTIF_HOME and LEITMOTIF_CHATDB.")
            exit(2)
        }
        scratch = URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        // It's emptied first, so only ever a folder in a temporary place.
        let temporary = [FileManager.default.temporaryDirectory.standardizedFileURL.path, "/tmp/", "/private/tmp/", "/private/var/folders/"]
        guard temporary.contains(where: { scratch.path.hasPrefix($0) && scratch.path.count > $0.count + 1 }) else {
            print("LEITMOTIF_HOME must be a folder in a temporary place (it's emptied first).")
            exit(2)
        }
        try? FileManager.default.removeItem(at: scratch)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        if CommandLine.arguments.contains("--demo") { return await demo(db: URL(fileURLWithPath: db)) }

        typedStream()
        names()
        store()
        parsing()
        sendPlans()
        updates()
        await sending()
        await reading()
        await library()
        await routes()
        await server()
        await performance()

        print(failures == 0 ? "✓ all \(passed) checks passed" : "\(failures) of \(passed + failures) checks failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// `--demo`: the synthetic world at LEITMOTIF_CHATDB, with clusters in LEITMOTIF_HOME, for
    /// `leitmotif __snapshot` to draw (and the PC page to be tried on this Mac).
    static func demo(db: URL) async {
        let world = makeWorld(db.deletingPathExtension().lastPathComponent)
        precondition(world.db.url.standardizedFileURL == db.standardizedFileURL, "LEITMOTIF_CHATDB must be in LEITMOTIF_HOME")
        let extra = [("+15550005555", "see you sunday ❤️"), ("+15550006666", "did you finish the problem set"), ("+15550007777", "ok!")]
        for (index, (number, text)) in extra.enumerated() {
            let person = world.db.handle(number)
            let chat = world.db.chat("any;-;\(number)", identifier: number, handles: [person])
            world.db.message(in: chat, from: person, text, ago: Double(3000 + index * 40_000), read: index != 0)
        }
        let library = Library(runner: DryRun())
        library.names = people
        await library.reload()
        let byName = Dictionary(library.chats.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        let family = library.addCluster(named: "Family"), school = library.addCluster(named: "School"), friends = library.addCluster(named: "Friends")
        for name in ["Alex Example", "+1 (555) 000-5555"] { if let id = byName[name] { library.add(chat: id, to: family) } }
        for name in ["Study group", "+1 (555) 000-6666", "Alex Example, +1 (555) 000-3333 & Riley Rowe"] { if let id = byName[name] { library.add(chat: id, to: school) } }
        for name in ["Sam Sample", "+1 (555) 000-7777"] { if let id = byName[name] { library.add(chat: id, to: friends) } }
        let roommates = library.addSubcluster(named: "Roommates", in: friends)
        if let id = byName["+1 (555) 000-7777"] { library.add(chat: id, to: friends, sub: roommates) }
        if let id = byName["Study group"] { library.add(chat: id, to: friends, sub: roommates) }
        print("demo world in \(scratch.path): \(library.chats.count) chats, \(library.store.clusters.count) clusters")
        exit(0)
    }

    // MARK: attributedBody

    static func typedStream() {
        let samples = ["hi", "", String(repeating: "a", count: 127), String(repeating: "b", count: 128), String(repeating: "c", count: 200),
                       String(repeating: "é", count: 20_000), "how are you 👋🏽 — “quoted”", "line one\nline two", "x\u{FFFC}y"]
        for sample in samples {
            let blob = NSArchiver.archivedData(withRootObject: NSAttributedString(string: sample))
            check(TypedStream.text(blob) == sample, "typedstream round trip of a \(sample.utf8.count)-byte string")
        }
        let styled = NSMutableAttributedString(string: "styled \u{FFFC}", attributes: [NSAttributedString.Key("__kIMMessagePartAttributeName"): 0])
        check(TypedStream.text(NSArchiver.archivedData(withRootObject: styled)) == "styled \u{FFFC}", "a mutable string with Messages' attributes")
        check(TypedStream.text(Data([1, 2, 3])) == nil, "garbage gives nil")
        let blob = NSArchiver.archivedData(withRootObject: NSAttributedString(string: String(repeating: "z", count: 300)))
        check(TypedStream.text(blob.prefix(blob.count / 2)) == nil, "a cut-off blob gives nil, not a crash")
        check(MessagesReader.text("plain", blob) == "plain", "the text column wins when it has text")
        check(MessagesReader.text(nil, NSArchiver.archivedData(withRootObject: NSAttributedString(string: " \u{FFFC}hi "))) == "hi",
              "placeholders and spaces trimmed")
    }

    // MARK: Names

    static let people = Names([(name: "Alex Example", handles: ["+1 (555) 000-1111"]), (name: "Sam Sample", handles: ["Sam@Example.invalid"]),
                               (name: "Riley Rowe", handles: ["+1 555 000 4444"])])

    static func names() {
        check(people.name(of: "+15550001111") == "Alex Example", "a number with its country code")
        check(people.name(of: "5550001111") == "Alex Example", "the same number without it")
        check(people.name(of: "(555) 000-4444") == "Riley Rowe", "written another way")
        check(people.name(of: "sam@example.INVALID") == "Sam Sample", "an address, in any case")
        check(people.name(of: "+15550002222") == nil, "someone unknown")
        check(people.name(of: "12345") == nil, "a short code matches only exactly")
        check(Names.pretty("+15550003333") == "+1 (555) 000-3333", "a number made readable")
        let abroad = Names([(name: "Lee Local", handles: ["2555 1234"]), (name: "Ula UK", handles: ["020 7946 0018"])])
        check(abroad.name(of: "+13125551234") == nil && abroad.name(of: "+14125551234") == nil, "an unrelated number doesn't borrow a name")
        check(abroad.name(of: "+6525551234") == "Lee Local", "a number saved without its country code, matched with it")
        check(abroad.name(of: "+442079460018") == "Ula UK", "a number saved with its trunk 0")
        let prefixed = Names([(name: "Oona", handles: ["0044 7700 900123"]), (name: "Ola", handles: ["011 49 151 23456789"]),
                              (name: "Rus", handles: ["916 123-45-67"]), (name: "Chen", handles: ["+86 138 0013 8000"])])
        check(prefixed.name(of: "+447700900123") == "Oona" && prefixed.name(of: "+4915123456789") == "Ola", "numbers saved with 00 or 011")
        check(prefixed.name(of: "+79161234567") == "Rus", "a +7 number saved without it")
        check(prefixed.name(of: "13800138000") == "Chen", "a handle without its country code, for a contact saved with it")
        check(Names.pretty("+447700900123") == "+447700900123", "a number from elsewhere as it is")
        var group = Chat(id: "c", guids: [], rowids: [], identifier: "chat1", isGroup: true, displayName: nil,
                         handles: ["+15550001111", "+15550003333", "5550004444"])
        check(people.chatName(group) == "Alex Example, +1 (555) 000-3333 & Riley Rowe", "a group without a name: its people")
        group.handles.append("x@example.invalid")
        check(people.chatName(group) == "Alex Example, +1 (555) 000-3333 & 2 others", "a big group, shortened")
        group.displayName = "Named"
        check(people.chatName(group) == "Named", "a group's own name wins")
        let salt = "s"
        check(Ids.chat(identifier: "+15550001111", salt: salt) == Ids.chat(identifier: "+15550001111", salt: salt), "ids are stable")
        check(Ids.chat(identifier: "+15550001111", salt: salt) != Ids.chat(identifier: "+15550001111", salt: "t"), "ids depend on the salt")
        check(!Ids.chat(identifier: "+15550001111", salt: salt).contains("555"), "ids don't show the number")
    }

    // MARK: Store

    /// Looking for updates, on copies of a repository made here (no network, none of the owner's git settings).
    static func updates() {
        let origin = scratch.appendingPathComponent("updates/origin"), copy = scratch.appendingPathComponent("updates/copy")
        @discardableResult func git(_ arguments: [String], in folder: URL? = nil) -> Bool {
            let setup = ["GIT_CONFIG_GLOBAL=/dev/null", "GIT_CONFIG_NOSYSTEM=1", "GIT_TERMINAL_PROMPT=0", "/usr/bin/git",
                         "-c", "user.name=tests", "-c", "user.email=tests", "-c", "commit.gpgsign=false"] + (folder.map { ["-C", $0.path] } ?? [])
            return (try? Spawn.run("/usr/bin/env", setup + arguments, wait: 20))?.status == 0
        }
        let made = git(["init", "-q", "-b", "main", origin.path]) && git(["commit", "-q", "--allow-empty", "-m", "one"], in: origin)
            && git(["clone", "-q", origin.path, copy.path])
        check(made, "a repository and a copy of it made to look at")
        check(Updates.check(copy) == .upToDate, "a copy with nothing new is up to date")
        git(["commit", "-q", "--allow-empty", "-m", "two"], in: origin)
        git(["commit", "-q", "--allow-empty", "-m", "three"], in: origin)
        check(Updates.check(copy) == .behind(2), "a copy two commits behind where it came from says so")
        if case .failed = Updates.check(scratch.appendingPathComponent("updates/nowhere")) {} else { check(false, "no copy there: it can't look") }
        let now = Date()
        check(Updates.due(after: nil, now: now) && !Updates.due(after: now.addingTimeInterval(-3 * 86400), now: now)
              && Updates.due(after: now.addingTimeInterval(-8 * 86400), now: now), "it looks by itself once a week")
    }

    static func store() {
        let url = scratch.appendingPathComponent("store-test/leitmotif.json")
        var made = StoreFile.fresh()
        made.clusters = [Cluster(id: "b1", name: "School", chats: ["c1", "c2"])]
        made.web = true
        try? made.save(to: url)
        check(StoreFile.load(from: url) == made, "the store saves and loads")
        let mode = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0
        check(mode == 0o600, "the store is the owner's alone")
        try? Data("not json".utf8).write(to: url)
        let fresh = StoreFile.loadOrCreate(at: url)
        check(fresh.clusters.isEmpty, "an unreadable store starts fresh")
        let aside = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
        check(aside.contains { $0.contains("unreadable") }, "and the unreadable one is set aside, not lost")
        let older = Data(#"{"leitmotif": 1, "salt": "abc", "clusters": [{"id": "b1", "name": "School", "chats": ["c1"]}], "later": true}"#.utf8)
        try? older.write(to: url)
        let tolerant = StoreFile.loadOrCreate(at: url)
        check(tolerant.salt == "abc" && tolerant.clusters.first?.chats == ["c1"] && tolerant.panel && !tolerant.web && !tolerant.introduced && tolerant.updates && tolerant.checkedUpdates == nil, "a store missing fields (or with new ones) keeps its clusters and salt")
        // From before clusters had their name: "boards" in leitmotif.json, and boards.json beside it.
        let named = scratch.appendingPathComponent("renamed", isDirectory: true)
        try? FileManager.default.createDirectory(at: named, withIntermediateDirectories: true)
        try? Data(#"{"leitmotif": 1, "salt": "abc", "boards": [{"id": "b1", "name": "School", "chats": ["c1"]}]}"#.utf8)
            .write(to: named.appendingPathComponent("leitmotif.json"))
        check(StoreFile.loadOrCreate(at: named.appendingPathComponent("leitmotif.json")).clusters.first?.name == "School", "a store's boards become its clusters")
        try? StoreFile.loadOrCreate(at: named.appendingPathComponent("leitmotif.json")).save(to: named.appendingPathComponent("again.json"))
        let onDisk = (try? String(contentsOf: named.appendingPathComponent("again.json"), encoding: .utf8)) ?? ""
        check(onDisk.contains("\"boards\"") && !onDisk.contains("\"clusters\""), "kept on disk under its old name (an older leitmotif still reads it)")
        try? Data(#"{"leitmotif": 1, "salt": "abc", "clusters": [{"id": "b2", "name": "Work", "chats": []}]}"#.utf8).write(to: named.appendingPathComponent("new.json"))
        check(StoreFile.load(from: named.appendingPathComponent("new.json"))?.clusters.first?.name == "Work", "and read under its new one too")
        try? Data(#"{"leitmotif": 1, "updated": 0, "readable": true, "boards": []}"#.utf8).write(to: named.appendingPathComponent("boards.json"))
        try? Data(#"{"someone": "else's"}"#.utf8).write(to: named.appendingPathComponent("other.json"))
        _ = Library(storeURL: named.appendingPathComponent("leitmotif.json"), snapshotURL: named.appendingPathComponent("clusters.json"),
                    chatDB: scratch.appendingPathComponent("nowhere.db"), runner: DryRun())
        check(!FileManager.default.fileExists(atPath: named.appendingPathComponent("boards.json").path), "the old boards.json goes")
    }

    // MARK: HTTP

    static func parsing() {
        let limit = 1000
        check(WebRequest.parse(Data("GET / HTTP/1.1\r\nHost: x".utf8), bodyLimit: limit) == .incomplete, "a head still coming")
        let head = "POST /api/send?chat=c1&x=a%20b HTTP/1.1\r\nHost: 127.0.0.1:47670\r\nContent-Length: 5\r\nCookie: a=1; leitmotif=k\r\n\r\n"
        if case .waiting = WebRequest.parse(Data((head + "ab").utf8), bodyLimit: limit) {} else { check(false, "a body still coming") }
        if case let .complete(request) = WebRequest.parse(Data((head + "hello").utf8), bodyLimit: limit) {
            check(request.path == "/api/send" && request.query["chat"] == "c1" && request.query["x"] == "a b", "path and query")
            check(request.host == "127.0.0.1" && request.cookie("leitmotif") == "k" && request.body == Data("hello".utf8), "host, cookie, body")
        } else { check(false, "a whole request") }
        check(WebRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: 5000\r\n\r\n".utf8), bodyLimit: limit) == .tooLarge, "too large")
        check(WebRequest.parse(Data("NONSENSE\r\n\r\n".utf8), bodyLimit: limit) == .bad, "nonsense")
        for odd in ["/?=", "/api/state?a=1&=&b", "/?==x&&"] {
            if case let .complete(request) = WebRequest.parse(Data("GET \(odd) HTTP/1.1\r\nHost: x\r\n\r\n".utf8), bodyLimit: limit) {
                check(request.query[""] == nil, "an odd query (\(odd)) read without a crash")
            } else { check(false, "an odd query (\(odd)) read") }
        }
        check(WebRequest.parse(Data("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8), bodyLimit: limit) == .bad, "no chunked bodies")
        let html = String(decoding: WebResponse(status: 200, type: "text/html; charset=utf-8").head, as: UTF8.self)
        check(html.contains("script-src 'self'") && html.contains("X-Frame-Options: DENY"), "the page's policy")
        check(Tailnet.isTailnet([100, 64, 0, 1]) && Tailnet.isTailnet([100, 127, 255, 255]), "tailnet range")
        check(!Tailnet.isTailnet([100, 128, 0, 1]) && !Tailnet.isTailnet([192, 168, 1, 2]), "outside it")
        check(Tailnet.isAllowed(.hostPort(host: "127.0.0.1", port: 1)) && !Tailnet.isAllowed(.hostPort(host: "192.168.1.2", port: 1)), "who may connect")

        // The notch on Messages' window: the Mac's notch on its side, slim, outside its left edge near its top.
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875), second = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
        let window = CGRect(x: 400, y: 100, width: 800, height: 600)
        let tab = Notch.place(beside: window, screens: [screen], open: false)
        check(tab == CGRect(x: 386, y: 458, width: 14, height: 190), "the notch, slim and long, outside on the left: \(String(describing: tab))")
        let popped = Notch.place(beside: window, screens: [screen], open: false, popped: true)
        check(popped == CGRect(x: 380, y: 452, width: 20, height: 202), "popped out from its middle: \(String(describing: popped))")
        let drawer = Notch.place(beside: window, screens: [screen], open: true)
        check(drawer == CGRect(x: 200, y: 112, width: 200, height: 536), "opened leftwards from the same top, 200 pt wide: \(String(describing: drawer))")
        check([tab, popped, drawer].allSatisfy { ($0?.maxX ?? .infinity) <= window.minX }, "never over Messages' window")
        let tight = CGRect(x: 180, y: 100, width: 800, height: 600)
        check(Notch.place(beside: tight, screens: [screen], open: true) == CGRect(x: 0, y: 112, width: 180, height: 536),
              "near the screen's edge, a narrower drawer, still outside")
        check(Notch.place(beside: CGRect(x: 100, y: 100, width: 800, height: 600), screens: [screen], open: false) != nil
              && Notch.place(beside: CGRect(x: 100, y: 100, width: 800, height: 600), screens: [screen], open: true) == nil,
              "with room only for the notch, it doesn't open")
        check(Notch.place(beside: CGRect(x: 10, y: 100, width: 800, height: 600), screens: [screen], open: false) == nil,
              "no notch at all for a window against the screen's left edge")
        let neighbour = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        check(Notch.place(beside: CGRect(x: 0, y: 100, width: 800, height: 600), screens: [screen, neighbour], open: false) == nil, "never across on the next display")
        check(Notch.place(beside: CGRect(x: 400, y: 100, width: 800, height: 200), screens: [screen], open: false)?.height == 136, "shorter on a short window")
        let straddling = CGRect(x: 1400, y: 300, width: 900, height: 700)
        check(Notch.place(beside: straddling, screens: [screen, second], open: false) == nil, "none when the window's own screen has no room to its left")
        check(Notch.place(beside: CGRect(x: 400, y: 100, width: 800, height: 90), screens: [screen], open: false) == nil, "none on a sliver of a window")

        // Parts of an attachment, as a video asks for them.
        check(Attachments.bytes("bytes=0-", size: 100)! == (0, 99) && Attachments.bytes("bytes=10-19", size: 100)! == (10, 19), "byte ranges")
        check(Attachments.bytes("bytes=-30", size: 100)! == (70, 99) && Attachments.bytes("bytes=200-", size: 100) == nil, "from the end, or outside")
        let clip = scratch.appendingPathComponent("clip.mov")
        try? Data((0..<100).map { UInt8($0) }).write(to: clip)
        let part = Attachments.response(for: AttachmentFile(url: clip, name: "clip.mov", mime: "video/quicktime", uti: nil, chats: []), range: "bytes=10-13")
        check(part.status == 206 && part.body == Data([10, 11, 12, 13]) && part.headers["Content-Range"] == "bytes 10-13/100", "a part of a video")
        let whole = Attachments.response(for: AttachmentFile(url: clip, name: "clip.mov", mime: "video/quicktime", uti: nil, chats: [], complete: false))
        check(whole.status == 200 && whole.body.count == 100 && whole.headers["Cache-Control"] == "no-store", "a file still coming isn't kept by the browser")
    }

    // MARK: Sending (dry run only)

    static let alex = Chat(id: "c-alex", guids: ["any;-;+15550001111", "SMS;-;+15550001111"], rowids: [1, 2], identifier: "+15550001111",
                           isGroup: false, displayName: nil, handles: ["+15550001111"])
    static let group = Chat(id: "c-group", guids: ["any;+;chat100"], rowids: [3], identifier: "chat100", isGroup: true, displayName: "Study",
                            handles: ["sam@example.invalid"])

    static func sendPlans() {
        let text = "hi \"there\" \\ end tell\n-- not code"
        let plans = Sender.plans(text: text, to: alex)
        check(plans.count == 2, "a person's chat: by its id, then to the person")
        check(plans.first == SendPlan(script: Sender.toChat, arguments: ["any;-;+15550001111", text]), "the newest chat row's id, the text as given")
        check(plans.last == SendPlan(script: Sender.toPerson, arguments: ["+15550001111", text]), "the fallback to the person")
        check(!plans.contains { $0.script.contains("there") }, "nothing sent is ever in the script")
        check(Sender.plans(text: "x", to: group).count == 1, "a group: by its id only")
        let file = URL(fileURLWithPath: "/tmp/x y.jpg")
        check(Sender.plans(file: file, to: group) == [SendPlan(script: Sender.fileToChat, arguments: ["any;+;chat100", "/tmp/x y.jpg"])], "a file")
        check(Sender.toChat.contains("chat id chatID") && Sender.fileToChat.contains("as POSIX file"), "the scripts are BlueBubbles' shape")
    }

    static func sending() async {
        let dry = DryRun()
        check(await Sender.send(Sender.plans(text: "hello", to: alex), with: dry) == nil && dry.plans.count == 1, "sent by the first plan")
        let failing = DryRun()
        failing.failing = 1
        check(await Sender.send(Sender.plans(text: "hello", to: alex), with: failing) == nil && failing.plans.count == 2, "the fallback when it fails")
        let both = DryRun()
        both.failing = 5
        check(await Sender.send(Sender.plans(text: "hello", to: alex), with: both) != nil, "an error when nothing works")
        // A timeout may have sent it: never tried again another way (that would send it twice).
        let slow = DryRun()
        slow.failing = 1
        slow.failure = SendError("timed out", kind: .uncertain)
        let slowly = await Sender.send(Sender.plans(text: "hello", to: alex), with: slow)
        check(slowly?.kind == .uncertain && slow.plans.count == 1, "no fallback after a timeout")
        let denied = DryRun()
        denied.failing = 1
        denied.failure = SendError("not allowed", kind: .notAllowed)
        check(await Sender.send(Sender.plans(text: "hello", to: alex), with: denied)?.kind == .notAllowed && denied.plans.count == 1, "nor when it isn't allowed")
        let nul = DryRun()
        _ = await Sender.send(Sender.plans(text: "a\u{0}b", to: alex), with: nul)
        check(nul.plans.first?.arguments.last == "ab", "a NUL taken out (a program can't be given one)")
        // Text passed to a program byte for byte (Foundation's Process would decompose it).
        let words = "가 é café"
        let echoed = try? Spawn.run("/usr/bin/printf", ["%s", words], wait: 5)
        check(echoed.map { Array($0.output.unicodeScalars) == Array(words.unicodeScalars) } == true, "text reaches a program unchanged (composed)")
        check((try? Spawn.run("/bin/sleep", ["5"], wait: 0.1))?.timedOut == true, "a program that takes too long is stopped")
        // Off the main thread too (Swift's own threads block SIGTERM, which the child mustn't inherit).
        let started = Date()
        let offMain = await Task.detached { try? Spawn.run("/bin/sleep", ["5"], wait: 0.1) }.value
        check(offMain?.timedOut == true && Date().timeIntervalSince(started) < 3, "and stopped when started off the main thread")
        check(!Sender.withoutNUL("a\u{0}\u{301}b\u{0}\u{FE0F}c").unicodeScalars.contains("\u{0}"), "every NUL taken out, accent after it or not")
        let folder = scratch.appendingPathComponent("outgoing", isDirectory: true)
        let staged = try? Sender.stage(Data("x".utf8), named: "../../evil/.hidden name.txt", in: folder)
        check(staged?.lastPathComponent == "hidden name.txt", "a staged file's name made safe")
        check(staged?.deletingLastPathComponent().deletingLastPathComponent() == folder, "and kept in the folder given")
    }

    // MARK: Reading the synthetic database

    struct World {
        let db: Synthetic
        var alexAny: Int64 = 0, study: Int64 = 0
        var image: Int64 = 0, trioImage: Int64 = 0
    }

    static func makeWorld(_ name: String) -> World {
        let db = Synthetic(at: scratch.appendingPathComponent("\(name).db"))
        var world = World(db: db)
        let alex = db.handle("+15550001111"), sam = db.handle("sam@example.invalid"), jordan = db.handle("+15550003333")
        let riley = db.handle("5550004444"), other = db.handle("+15550009999")
        world.alexAny = db.chat("any;-;+15550001111", identifier: "+15550001111", handles: [alex], lastRead: db.now.addingTimeInterval(-3600))
        let alexSMS = db.chat("SMS;-;+15550001111", identifier: "+15550001111", handles: [alex])
        db.message(in: alexSMS, from: alex, "old sms", ago: 86_400 * 30)
        db.message(in: world.alexAny, from: alex, "phantom: left unread before the last one read", ago: 7200, read: false)
        db.message(in: world.alexAny, from: nil, "good", ago: 5000)
        db.message(in: world.alexAny, from: alex, "how are you 👋", ago: 1800, read: false, body: true)
        db.message(in: world.alexAny, from: alex, "Loved “good”", ago: 1700, read: false, tapback: 2000)
        let picture = db.message(in: world.alexAny, from: alex, nil, ago: 1600, read: false)
        let heic = scratch.appendingPathComponent("photo.heic")
        makeHEIC(at: heic)
        world.image = db.attach(to: picture, file: heic, mime: "image/heic", uti: "public.heic", name: "IMG_0001.HEIC")

        world.study = db.chat("any;+;chat100", identifier: "chat100", group: true, name: "Study group", handles: [sam, jordan])
        db.message(in: world.study, from: sam, "meet at 5?", ago: 600, read: false)
        db.message(in: world.study, from: jordan, nil, ago: 500, read: false, itemType: 2)
        db.message(in: world.study, from: nil, "sure", ago: 400)

        let trio = db.chat("any;+;chat200", identifier: "chat200", group: true, handles: [alex, jordan, riley])
        let yo = db.message(in: trio, from: riley, "yo", ago: 100_000)
        world.trioImage = db.attach(to: yo, file: heic, mime: "image/heic", uti: "public.heic", name: "IMG_0002.HEIC")

        let archived = db.chat("any;-;+15550009999", identifier: "+15550009999", handles: [other], archived: true)
        db.message(in: archived, from: other, "archived chat's message", ago: 50)
        db.chat("any;-;sam@example.invalid", identifier: "sam@example.invalid", handles: [sam])
        return world
    }

    static func makeHEIC(at url: URL) {
        let context = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        _ = CGImageDestinationFinalize(destination)
    }

    static func reading() async {
        let world = makeWorld("reading")
        let reader = MessagesReader(url: world.db.url, salt: "salt")
        guard let chats = try? reader.chats(names: people) else { return check(false, "the synthetic database reads") }
        check(chats.count == 4, "four chats: the archived one left out, a person's two rows as one (got \(chats.count))")
        let names = chats.map(\.name)
        check(names == ["Study group", "Alex Example", "Alex Example, +1 (555) 000-3333 & Riley Rowe", "Sam Sample"], "newest first, named: \(names)")
        guard chats.count == 4 else { return }
        let study = chats[0], alex = chats[1], sam = chats[3]
        check(alex.unread == 2, "unread: not the phantom, not the tapback (got \(alex.unread))")
        check(alex.guids == ["any;-;+15550001111", "SMS;-;+15550001111"], "the most recently active row first")
        check(study.unread == 1 && study.isGroup, "a group's unread, not its rename")
        check(study.changed.map { abs($0.timeIntervalSince(world.db.now.addingTimeInterval(-400))) < 0.01 } == true, "a chat's newest message")
        check(study.incoming.map { abs($0.timeIntervalSince(world.db.now.addingTimeInterval(-600))) < 0.01 } == true, "and its newest from someone else")
        check(sam.changed == nil && sam.unread == 0, "a chat with no messages")
        check(alex.id == Ids.chat(identifier: "+15550001111", salt: "salt"), "ids are the identifier's salted hash")

        guard let page = try? reader.messages(of: alex, names: people) else { return check(false, "a chat's messages read") }
        check(page.messages.map(\.text) == ["old sms", "phantom: left unread before the last one read", "good", "how are you 👋", ""],
              "oldest first, from both rows, text from attributedBody, no tapback: \(page.messages.map(\.text))")
        check(page.messages[2].fromMe && !page.messages[3].fromMe && !page.more, "who sent what")
        check(page.messages.last?.attachments == [AttachmentItem(id: world.image, name: "IMG_0001.HEIC", kind: "image")], "an attachment")
        let short = try? reader.messages(of: alex, limit: 2, names: people)
        check(short?.messages.map(\.text) == ["how are you 👋", ""] && short?.more == true, "the newest two, and more before them")
        let earlier = try? reader.messages(of: alex, before: short?.cursor, limit: 2, names: people)
        check(earlier?.messages.map(\.text) == ["phantom: left unread before the last one read", "good"], "paging back")
        let groupPage = try? reader.messages(of: study, names: people)
        check(groupPage?.messages.first?.sender == "Sam Sample" && groupPage?.messages.count == 2, "a group's sender named; its rename left out")

        let file = try? reader.attachment(world.image)
        check(file?.url.lastPathComponent == "photo.heic" && file?.chats == [world.alexAny], "an attachment's file and chat")
        if let file {
            let response = Attachments.response(for: file)
            check(response.status == 200 && response.type == "image/jpeg", "a HEIC photo goes out as JPEG (\(response.type))")
        }
        check((try? reader.newestGuid(of: alex))?.hasPrefix("synthetic-") == true, "the newest message's guid")
        do {
            _ = try MessagesReader(url: scratch.appendingPathComponent("missing/chat.db"), salt: "s").chats(names: .none)
            check(false, "a missing database fails")
        } catch {
            check(error == .notPermitted, "a database that can't be opened reads as not permitted")
        }
        check(MessagesReader.date(MessagesReader.stamp(world.db.now)).timeIntervalSince(world.db.now) < 0.001, "times round trip")
        check(MessagesReader.date(600_000_000).timeIntervalSinceReferenceDate == 600_000_000, "old-style seconds read as seconds")

        // Groups' photos, as Messages has them: named in the group's properties, or the last "photo changed".
        let named = world.db.chat("any;+;chat300", identifier: "chat300", group: true, name: "Named photo", handles: [1],
                                  properties: ["groupPhotoGuid": "at_0_PHOTO"])
        world.db.message(in: named, from: 1, "hello", ago: 70)
        let pictured = scratch.appendingPathComponent("group.heic")
        makeHEIC(at: pictured)
        world.db.attach(to: nil, file: pictured, mime: "image/heic", uti: "public.heic", name: "group.heic", guid: "at_0_PHOTO")
        let changed = world.db.chat("any;+;chat400", identifier: "chat400", group: true, name: "Changed photo", handles: [1])
        world.db.attach(to: world.db.message(in: changed, from: 1, nil, ago: 60, itemType: 3, groupAction: 1), file: pictured, mime: "image/heic",
                        uti: "public.heic", name: "photo.heic")
        let removed = world.db.chat("any;+;chat500", identifier: "chat500", group: true, name: "Removed photo", handles: [1])
        world.db.attach(to: world.db.message(in: removed, from: 1, nil, ago: 60, itemType: 3, groupAction: 1), file: pictured, mime: "image/heic",
                        uti: "public.heic", name: "photo.heic")
        world.db.message(in: removed, from: 1, nil, ago: 30, itemType: 3, groupAction: 2)
        let groups = Dictionary(((try? reader.chats(names: people)) ?? []).map { ($0.name, $0.photo) }, uniquingKeysWith: { a, _ in a })
        check(groups["Named photo"]??.lastPathComponent == "group.heic", "a group's photo named in its properties")
        check(groups["Changed photo"]??.lastPathComponent == "group.heic", "a group's photo from its last change")
        check(groups["Removed photo"].map { $0 == nil } == true && groups["Study group"].map { $0 == nil } == true, "none after it's removed, or never set")
        let beforePhoto = try? reader.chats(names: people, since: nil)
        world.db.attach(to: world.db.message(in: world.study, from: 1, nil, ago: 5, itemType: 3, groupAction: 1), file: pictured, mime: "image/heic",
                        uti: "public.heic", name: "photo.heic")
        let afterPhoto = try? reader.chats(names: people, since: beforePhoto?.newest)
        check(afterPhoto?.chats.first { $0.name == "Study group" }?.photo?.lastPathComponent == "group.heic", "a group's new photo seen by a quick read too")

        // A chat whose newest messages have nothing to show (an app's balloons): its older ones still come.
        let balloons = world.db.chat("any;-;+15550008888", identifier: "+15550008888", handles: [world.db.handle("+15550008888")])
        world.db.message(in: balloons, from: nil, "the real one", ago: 90_000)
        for i in 0..<70 { world.db.message(in: balloons, from: nil, "\u{FFFC}", ago: Double(80_000 - i)) }
        if let chat = (try? reader.chats(names: people))?.first(where: { $0.identifier == "+15550008888" }) {
            let page = try? reader.messages(of: chat, limit: 20, names: people)
            check(page?.messages.map(\.text) == ["the real one"] && page?.more == false, "past a run of messages with nothing to show")
        } else { check(false, "the balloons' chat") }

        // Reading only what's new gives what reading everything does.
        let whole = try? reader.chats(names: people, since: nil)
        world.db.message(in: world.study, from: 3, "late news", ago: 2, read: false)
        let bit = try? reader.chats(names: people, since: whole?.newest)
        let again = try? reader.chats(names: people, since: nil)
        check(bit != nil && bit?.chats == again?.chats && bit?.newest == again?.newest, "a read of what's new matches a whole one")
        check(bit?.chats.first?.name == "Study group" && bit?.chats.first?.unread == 2, "and has the new message")
        // Messages' database made again (its rows start over): read whole, not with the old one's rows.
        let remade = Synthetic(at: scratch.appendingPathComponent("remade.db"))
        let person = remade.handle("+15550001111")
        let only = remade.chat("any;-;+15550001111", identifier: "+15550001111", handles: [person])
        remade.message(in: only, from: person, "a month ago", ago: 86_400 * 30)
        let fresh = MessagesReader(url: remade.url, salt: "salt")
        check((try? fresh.chats(names: people, since: again?.newest))?.chats == (try? fresh.chats(names: people, since: nil))?.chats,
              "a database made again is read whole")
    }

    // MARK: The library: clusters, snapshot, changes

    static func library() async {
        let world = makeWorld("library")
        let home = scratch.appendingPathComponent("library", isDirectory: true)
        let dry = DryRun()
        let library = Library(storeURL: home.appendingPathComponent("leitmotif.json"), snapshotURL: home.appendingPathComponent("clusters.json"),
                              chatDB: world.db.url, runner: dry, outgoing: home.appendingPathComponent("outgoing", isDirectory: true))
        library.names = people
        await library.reload()
        check(library.state == .readable && library.chats.count == 4, "the library reads Messages")
        let alex = library.chats[1], study = library.chats[0]
        let family = library.addCluster(named: "  Family  ")
        let school = library.addCluster(named: "")
        library.add(chat: alex.id, to: family)
        library.add(chat: alex.id, to: family)
        library.add(chat: study.id, to: school)
        library.rename(cluster: school, to: "School")
        check(library.store.clusters.map(\.name) == ["Family", "School"], "clusters made, named, renamed")
        check(library.store.clusters[0].chats == [alex.id], "a chat goes on a cluster once")
        let snapshotURL = home.appendingPathComponent("clusters.json")
        guard let snapshot = Snapshot.read(snapshotURL) else { return check(false, "the snapshot is written") }
        check(snapshot.readable && snapshot.clusters.map(\.name) == ["Family", "School"], "the snapshot has the clusters")
        check(snapshot.clusters[0].unread == 2 && snapshot.clusters[0].chats.first?.name == "Alex Example", "with each chat's name and unread")
        check(snapshot.clusters[1].incoming == snapshot.clusters[1].chats.first?.incoming && snapshot.clusters[1].changed != nil, "and when each last changed")
        let json = (try? String(contentsOf: snapshotURL, encoding: .utf8)) ?? ""
        check(json.contains("\"leitmotif\" : 1") && json.contains("\"updated\"") && json.contains("\"group\" : true"), "the snapshot's fields")
        let written = try? FileManager.default.attributesOfItem(atPath: snapshotURL.path)[.modificationDate] as? Date
        await library.reload()
        let again = try? FileManager.default.attributesOfItem(atPath: snapshotURL.path)[.modificationDate] as? Date
        check(written == again, "the snapshot isn't written again when nothing's changed")
        check(Snapshot.read(snapshotURL)?.updated == snapshot.updated, "and keeps when it last changed")

        // A new message comes in: the database's signature changes, and it's read again.
        let before = MessagesReader.signature(of: world.db.url)
        world.db.message(in: world.alexAny, from: 1, "another one", ago: 1, read: false)
        check(MessagesReader.signature(of: world.db.url) != before, "a new message changes the database's signature")
        await library.reload()
        check(library.chat(alex.id)?.unread == 3, "and the new message is counted")
        check(Snapshot.read(snapshotURL)?.clusters[0].unread == 3, "and the snapshot says so")
        world.db.markRead(chat: world.alexAny)
        await library.reload()
        check(library.chat(alex.id)?.unread == 0, "read on another device: no longer unread")

        library.move(chat: study.id, from: school, to: family)
        check(library.store.clusters[0].chats == [alex.id, study.id] && library.store.clusters[1].chats.isEmpty, "a chat moved between clusters in one go")
        library.move(chat: study.id, from: family, to: school)
        check(library.unreadOnClusters == library.chats(on: library.store.clusters[0]).reduce(0) { $0 + $1.unread } + library.chats(on: library.store.clusters[1]).reduce(0) { $0 + $1.unread },
              "new messages on the clusters, each chat once")
        library.add(chat: alex.id, to: school)
        check(library.unreadOnClusters == library.chats.filter { [alex.id, study.id].contains($0.id) }.reduce(0) { $0 + $1.unread }, "a chat on two clusters counted once")
        library.remove(chat: alex.id, from: school)
        // Sub-clusters: groupings within a cluster, each with chats of its own.
        let group = library.addSubcluster(named: "  Close family ", in: family)
        library.add(chat: study.id, to: family, sub: group)
        var fam = library.store.clusters[0]
        check(fam.subclusters.map(\.name) == ["Close family"] && fam.subclusters[0].chats == [study.id] && fam.chats == [alex.id], "a sub-cluster made and filled")
        check(fam.allChats == [alex.id, study.id] && library.chats(on: fam).count == 2, "a cluster's chats include its sub-clusters'")
        library.add(chat: alex.id, to: family, sub: group)
        fam = library.store.clusters[0]
        check(fam.chats.isEmpty && fam.subclusters[0].chats == [study.id, alex.id], "a chat is in one place within a cluster")
        let entry = Snapshot.read(snapshotURL)?.clusters.first
        check(entry?.chats.count == 2 && entry?.subclusters?.first?.chats == [study.id, alex.id] && entry?.unread == library.chats(on: fam).reduce(0) { $0 + $1.unread },
              "the snapshot keeps every chat in the cluster's own list (Oyl's counts unchanged), and says which are in each sub-cluster")
        library.move(chat: alex.id, from: family, to: family, sub: group, onto: study.id)
        check(library.store.clusters[0].subclusters[0].chats == [alex.id, study.id], "a chat dragged up onto another takes its place")
        library.move(chat: alex.id, from: family, to: family, sub: group, onto: study.id)
        check(library.store.clusters[0].subclusters[0].chats == [study.id, alex.id], "and dragged down onto it, its place after it")
        library.move(chat: alex.id, from: family, to: family, onto: nil)
        library.move(chat: alex.id, from: family, to: family, sub: group, onto: study.id)
        check(library.store.clusters[0].subclusters[0].chats == [alex.id, study.id] && library.store.clusters[0].chats.isEmpty,
              "from the cluster's own list onto a chat in a sub-cluster: in before it")
        library.move(chat: alex.id, from: family, to: family, sub: group)
        let second = library.addSubcluster(named: "Cousins", in: family)
        library.move(sub: second, in: family, to: 0)
        check(library.store.clusters[0].subclusters.map(\.name) == ["Cousins", "Close family"], "sub-clusters reordered")
        library.move(sub: second, in: family, to: 5)
        check(library.store.clusters[0].subclusters.map(\.name) == ["Close family", "Cousins"], "and back, past the end")
        check(Snapshot.read(snapshotURL)?.clusters.first?.subclusters?.map(\.name) == ["Close family", "Cousins"], "in that order for Oyl too")
        // Dragged to another cluster, with its chats (which leave wherever else they were there).
        library.add(chat: alex.id, to: school)
        library.add(chat: alex.id, to: family, sub: second)
        library.move(sub: second, from: family, to: school, at: 0)
        check(library.store.clusters[0].subclusters.map(\.name) == ["Close family"] && library.store.clusters[1].subclusters.map(\.name) == ["Cousins"]
              && library.store.clusters[1].subclusters[0].chats == [alex.id] && !library.store.clusters[1].chats.contains(alex.id),
              "a sub-cluster moved to another cluster, its chats with it, once")
        library.move(sub: second, from: school, to: family, at: nil)
        library.delete(sub: second, in: family)
        library.remove(chat: alex.id, from: school)
        library.rename(sub: group, in: family, to: "Parents")
        library.move(chat: alex.id, from: family, to: family)
        fam = library.store.clusters[0]
        check(fam.subclusters[0].name == "Parents" && fam.chats == [alex.id] && fam.subclusters[0].chats == [study.id], "renamed; a chat moved out to the cluster")
        library.delete(sub: group, in: family)
        fam = library.store.clusters[0]
        check(fam.subclusters.isEmpty && fam.chats == [alex.id, study.id], "a sub-cluster deleted, its chats kept in the cluster")
        check(Snapshot.read(snapshotURL)?.clusters.first?.subclusters == nil, "no subclusters key for a cluster without any")
        library.remove(chat: study.id, from: family)

        library.move(cluster: school, to: 0)
        check(library.store.clusters.map(\.name) == ["School", "Family"], "clusters reordered")
        library.remove(chat: alex.id, from: family)
        check(library.store.clusters[1].chats.isEmpty, "a chat taken off a cluster")
        library.delete(cluster: family)
        check(library.store.clusters.map(\.name) == ["School"], "a cluster deleted")
        let reopened = Library(storeURL: home.appendingPathComponent("leitmotif.json"), snapshotURL: snapshotURL, chatDB: world.db.url, runner: dry)
        check(reopened.store == library.store, "the clusters are kept")
        let url = await library.messagesURL(for: alex)
        check(url?.absoluteString.hasPrefix("sms://open?message-guid=synthetic-") == true, "opening a chat in Messages: at its newest message")
        let samURL = await library.messagesURL(for: library.chats[3])
        check(samURL?.absoluteString == "imessage:sam@example.invalid", "a person's chat with no messages yet")

        // Sending a file from this Mac: copied first to where Messages sends from (a dry run).
        let mine = home.appendingPathComponent("notes.txt")
        try? Data("hello".utf8).write(to: mine)
        check(await library.send(copyOf: mine, to: alex) == nil, "a file from the Mac sent (dry run)")
        if let path = dry.plans.last?.arguments.last {
            check(dry.plans.last?.script == Sender.fileToChat && path.hasPrefix(home.appendingPathComponent("outgoing").path)
                  && path.hasSuffix("/notes.txt") && (try? Data(contentsOf: URL(fileURLWithPath: path))) == Data("hello".utf8), "copied, then sent")
        }
        check(await library.send(text: "  ", to: alex) != nil, "nothing to send from the Mac either")
        // A file that surely didn't go isn't kept; one that may have (a timeout) is.
        let denying = DryRun()
        denying.failing = 2
        denying.failure = SendError("not allowed", kind: .notAllowed)
        let refused = Library(storeURL: home.appendingPathComponent("r.json"), snapshotURL: home.appendingPathComponent("r-clusters.json"),
                              chatDB: world.db.url, runner: denying, outgoing: home.appendingPathComponent("refused", isDirectory: true))
        _ = await refused.send(file: Data("x".utf8), named: "a.txt", to: alex)
        let leftover = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("refused").path)) ?? []
        check(leftover.isEmpty, "a refused file's copy is taken away")
        denying.failing = 1
        denying.failure = SendError("timed out", kind: .uncertain)
        _ = await refused.send(file: Data("x".utf8), named: "b.txt", to: alex)
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("refused").path)) ?? []
        check(kept.count == 1, "a timed-out file's copy is kept (Messages may still send it)")
        let sentBefore = dry.plans.count
        check(await library.send(text: "hi", to: alex) == nil && dry.plans.count == sentBefore + 1, "text from the Mac (dry run)")

        // A group's photo chosen in leitmotif wins over Messages' own, and can be taken away again.
        let study2 = library.chats[0]
        check(library.choosePhoto(for: study2.id, from: scratch.appendingPathComponent("photo.heic")), "a photo chosen for a group")
        check(library.photo(for: study2)?.lastPathComponent == "\(study2.id).png" && library.photoVersion == 1, "and used")
        check(!library.choosePhoto(for: study2.id, from: home.appendingPathComponent("notes.txt")), "not a picture: refused")
        library.removeChosenPhoto(for: study2.id)
        check(library.photo(for: study2) == study2.photo, "and taken away again")

        let blocked = Library(storeURL: home.appendingPathComponent("b.json"), snapshotURL: home.appendingPathComponent("b-clusters.json"),
                              chatDB: scratch.appendingPathComponent("nowhere/chat.db"), runner: dry)
        await blocked.reload()
        check(blocked.state == .notPermitted && Snapshot.read(home.appendingPathComponent("b-clusters.json"))?.readable == false,
              "without Full Disk Access: it says so, to Oyl too")
    }

    // MARK: The PC page's routes

    static func routes() async {
        let world = makeWorld("routes")
        let home = scratch.appendingPathComponent("routes", isDirectory: true)
        let dry = DryRun()
        let outgoing = home.appendingPathComponent("outgoing", isDirectory: true)
        let library = Library(storeURL: home.appendingPathComponent("leitmotif.json"), snapshotURL: home.appendingPathComponent("clusters.json"),
                              chatDB: world.db.url, runner: dry, outgoing: outgoing)
        library.names = people
        await library.reload()
        let alex = library.chats[1], trio = library.chats[2]
        let family = library.addCluster(named: "Family")
        library.add(chat: alex.id, to: family)
        let access = WebAccess(browsers: [])
        access.hosts = ["127.0.0.1"]
        var kept: [Browser] = []
        access.changed = { kept = $0 }
        var shown: Pairing?
        access.pairingChanged = { shown = $0 }

        func request(_ method: String, _ path: String, body: Data = Data(), cookie: String? = nil, header: Bool = true,
                     host: String = "127.0.0.1:47670") async -> WebResponse {
            var headers = ["host": host, "user-agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/140.0 Safari/537.36 Edg/140.0"]
            if header { headers["x-leitmotif"] = "1" }
            if let cookie { headers["cookie"] = "leitmotif=\(cookie)" }
            var parts = path.split(separator: "?", maxSplits: 1).map(String.init)
            var query: [String: String] = [:]
            if parts.count == 2 {
                for pair in parts[1].split(separator: "&") {
                    let kv = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? "" }
                    query[kv[0]] = kv.count > 1 ? kv[1] : ""
                }
            }
            parts = [parts[0]]
            return await access.handle(WebRequest(method: method, path: parts[0], query: query, headers: headers, body: body), backend: library)
        }
        func json(_ response: WebResponse) -> [String: Any] { (try? JSONSerialization.jsonObject(with: response.body) as? [String: Any]) ?? [:] }
        func code(_ digits: String) -> Data { Data("{\"code\": \"\(digits)\"}".utf8) }

        check((await request("GET", "/", host: "evil.example")).status == 421, "another name for this host is turned away")
        check((await request("GET", "/")).status == 200, "the page itself needs no key")
        check((await request("GET", "/app.js")).type.hasPrefix("text/javascript"), "its script")
        check((await request("GET", "/api/state")).status == 401, "the clusters need a paired browser")
        check((await request("POST", "/api/pair", body: code("123456"), header: false)).status == 403, "a post without leitmotif's header")
        check((await request("POST", "/api/pair", body: code("123456"))).status == 403, "no pairing without a code shown on the Mac")

        access.startPairing(code: "123456")
        for _ in 0..<Pairing.mostTries { _ = await request("POST", "/api/pair", body: code("000000")) }
        let spent = await request("POST", "/api/pair", body: code("123456"))
        check(spent.status == 403 && (json(spent)["error"] as? String ?? "").contains("used up"), "five wrong tries spend the code, and the page says so")
        check(shown?.tries == Pairing.mostTries, "the Mac sees the tries")
        access.startPairing(at: Date().addingTimeInterval(-Pairing.lasts - 1), code: "123456")
        check((await request("POST", "/api/pair", body: code("123456"))).status == 403, "a code lasts five minutes")

        access.startPairing(code: "654321")
        let paired = await request("POST", "/api/pair", body: code("654 321"))
        let cookie = paired.headers["Set-Cookie"] ?? ""
        check(paired.status == 200 && cookie.contains("HttpOnly") && cookie.contains("SameSite=Strict"), "paired: a key as a cookie")
        let key = String(cookie.dropFirst("leitmotif=".count).prefix { $0 != ";" })
        check(kept.count == 1 && kept[0].name == "Edge on Windows" && kept[0].hash != key, "the browser kept by its key's hash")
        check(access.pairing?.paired == "Edge on Windows" && shown?.paired == "Edge on Windows", "the Mac sees which browser paired")
        // A request's head judged before its body is read.
        let gate = access.gate
        func head(_ method: String, _ path: String, length: Int, cookie: String? = nil, host: String = "127.0.0.1") -> WebRequest {
            var headers = ["host": host, "content-length": String(length)]
            if let cookie { headers["cookie"] = "leitmotif=\(cookie)" }
            return WebRequest(method: method, path: path, headers: headers)
        }
        check(gate.admit(head("GET", "/", length: 0, host: "evil.example"))?.status == 421, "another host, before its body")
        check(gate.admit(head("POST", "/api/send-file", length: 50 << 20))?.status == 401, "a big body from someone unpaired isn't read")
        check(gate.admit(head("POST", "/api/send", length: 50 << 20, cookie: key))?.status == 413, "nor a big body to anything but a file")
        check(gate.admit(head("POST", "/api/send-file", length: 50 << 20, cookie: key)) == nil, "a paired browser's file is")
        check(gate.admit(head("POST", "/api/send", length: 300, cookie: nil)) == nil, "small ones are read (and judged after)")
        check((await request("POST", "/api/pair", body: code("654321"))).status == 403, "a code pairs one browser")
        check((await request("GET", "/api/state", cookie: String(repeating: "0", count: 64))).status == 401, "a made-up key")

        let stateResponse = await request("GET", "/api/state", cookie: key)
        let state = json(stateResponse)
        check(stateResponse.headers["X-Leitmotif-Page"] == Page.version && (state["boards"] as? [[String: Any]])?.count == (state["clusters"] as? [[String: Any]])?.count,
              "the state says which page it is, and keeps the old name for a page loaded before")
        let script = String(decoding: (await request("GET", "/app.js")).body, as: UTF8.self)
        check(script.contains("const PAGE = \"\(Page.version)\"") && !script.contains("__PAGE__"), "the page knows which it is")
        let clusters = state["clusters"] as? [[String: Any]] ?? []
        check(clusters.count == 1 && clusters.first?["name"] as? String == "Family" && clusters.first?["unread"] as? Int == 2, "the clusters, to a paired browser")
        check((await request("GET", "/api/messages?chat=\(trio.id)", cookie: key)).status == 404, "a chat not on a cluster is out of reach")
        let messages = json(await request("GET", "/api/messages?chat=\(alex.id)", cookie: key))
        check((messages["messages"] as? [[String: Any]])?.count == 5, "a cluster's chat's messages")
        check(messages["more"] as? Bool == false, "all of them")
        let image = await request("GET", "/api/attachment?id=\(world.image)", cookie: key)
        check(image.status == 200 && image.type == "image/jpeg", "its photo, as JPEG")
        check((await request("GET", "/api/attachment?id=\(world.trioImage)", cookie: key)).status == 404, "another chat's photo is out of reach")

        let text = "hi \"there\"\nsecond line"
        let sent = await request("POST", "/api/send?chat=\(alex.id)", body: (try? JSONSerialization.data(withJSONObject: ["text": text])) ?? Data(), cookie: key)
        check(sent.status == 200 && dry.plans.last == SendPlan(script: Sender.toChat, arguments: ["any;-;+15550001111", text]), "sending, as a dry run")
        check((await request("POST", "/api/send?chat=\(alex.id)", body: Data("{\"text\": \"  \"}".utf8), cookie: key)).status == 400, "nothing to send")
        check((await request("POST", "/api/send?chat=\(trio.id)", body: Data("{\"text\": \"x\"}".utf8), cookie: key)).status == 404, "not to a chat off the clusters")
        check((await request("POST", "/api/send?chat=\(alex.id)", body: Data("{\"text\": \"x\"}".utf8), cookie: key, header: false)).status == 403, "not without the header")
        let filed = await request("POST", "/api/send-file?chat=\(alex.id)&name=notes%20for%20you.pdf", body: Data("%PDF-1.4".utf8), cookie: key)
        let plan = dry.plans.last
        check(filed.status == 200 && plan?.script == Sender.fileToChat, "a file sent from the PC, as a dry run")
        if let path = plan?.arguments.last {
            check(path.hasPrefix(outgoing.path) && path.hasSuffix("/notes for you.pdf") && FileManager.default.fileExists(atPath: path),
                  "put first where Messages sends from")
        }
        access.forgetBrowsers()
        check((await request("GET", "/api/state", cookie: key)).status == 401 && kept.isEmpty, "browsers forgotten")
    }

    // MARK: The server, on this Mac only

    static func server() async {
        let world = makeWorld("server")
        let home = scratch.appendingPathComponent("server", isDirectory: true)
        let library = Library(storeURL: home.appendingPathComponent("leitmotif.json"), snapshotURL: home.appendingPathComponent("clusters.json"),
                              chatDB: world.db.url, runner: DryRun(), outgoing: home)
        let access = WebAccess(browsers: [])
        access.hosts = ["127.0.0.1"]
        var port: UInt16?
        let gate = access.gate
        let server = WebServer(only: .ipv4(.loopback), bodyLimit: WebAccess.bodyLimit, timeout: 10, admit: { gate.admit($0) }, respond: { request in
            await access.handle(request, backend: library)
        }, status: { status in
            if case let .listening(at) = status { port = at }
        })
        server.start(port: 0)
        for _ in 0..<100 where port == nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard let port else { return check(false, "the server listens on this Mac") }
        let session = URLSession(configuration: .ephemeral)
        do {
            let (body, response) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)/")!)
            let http = response as? HTTPURLResponse
            check(http?.statusCode == 200 && String(decoding: body, as: UTF8.self).contains("<title>leitmotif</title>"), "the page, over HTTP")
            check((http?.value(forHTTPHeaderField: "Content-Security-Policy") ?? "").contains("frame-ancestors 'none'"), "with its policy")
            let (_, state) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)/api/state")!)
            check((state as? HTTPURLResponse)?.statusCode == 401, "the clusters need pairing, over HTTP")
            var upload = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/send-file?chat=x&name=a.bin")!)
            upload.httpMethod = "POST"
            upload.setValue("1", forHTTPHeaderField: "X-Leitmotif")
            // A line cut mid-upload can leave URLSession waiting out its 60 s default.
            upload.timeoutInterval = 2
            // Turned away on its head (unpaired), before its 8 MB are read: an answer, or the line cut.
            let big = try? await session.upload(for: upload, from: Data(count: 8 << 20))
            check(big.map { ($0.1 as? HTTPURLResponse)?.statusCode == 401 } ?? true, "an unpaired upload is turned away")
            let (_, after) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)/")!)
            check((after as? HTTPURLResponse)?.statusCode == 200, "and the server carries on")
        } catch {
            check(false, "the server answers: \(error.localizedDescription)")
        }
        server.stop()
    }

    // MARK: A big database

    static func performance() async {
        let db = Synthetic(at: scratch.appendingPathComponent("big.db"))
        let handles = (0..<40).map { db.handle("+1555100\(String(format: "%04d", $0))") }
        let chats = handles.enumerated().map { db.chat("any;-;h\($0.offset)", identifier: "h\($0.offset)", handles: [$0.element]) }
        db.exec("BEGIN")
        for i in 0..<100_000 { db.message(in: chats[i % chats.count], from: i % 3 == 0 ? nil : handles[i % handles.count], "message \(i)", ago: Double(200_000 - i)) }
        db.exec("COMMIT")
        let reader = MessagesReader(url: db.url, salt: "s")
        let start = Date()
        let found = (try? reader.chats(names: .none)) ?? []
        let took = Date().timeIntervalSince(start)
        check(found.count == 40, "a big database's chats")
        let pageStart = Date()
        let page = try? reader.messages(of: found[0], names: .none)
        let pageTook = Date().timeIntervalSince(pageStart)
        check(page?.messages.count == 60 && page?.more == true, "a big chat's newest page")
        print(String(format: "  (100,000 messages: chats read in %.0f ms, a chat's page in %.0f ms)", took * 1000, pageTook * 1000))
        check(took < 3, "read in under 3 s")
    }
}
