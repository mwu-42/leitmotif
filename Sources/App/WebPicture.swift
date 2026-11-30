import AppKit
import Network
import WebKit

/// `leitmotif __snapshot <file.png> web|web-chat [dark]`: the PC's page as a browser shows it, drawn
/// offscreen. The real server listens on this Mac's loopback address only (not the tailnet), on a
/// port of its own; a web view is paired through the real pairing route, then photographed (with
/// `web-chat`, after opening the first chat). Scratch data only; sending stays a dry run.
@MainActor
enum WebPicture {
    static func run(library: Library, file: String, chat: Bool, dark: Bool) -> Int32 {
        let access = WebAccess(browsers: [])
        access.hosts = ["127.0.0.1"]
        var port: UInt16?
        let gate = access.gate
        let server = WebServer(only: .ipv4(.loopback), bodyLimit: WebAccess.bodyLimit, timeout: 30, admit: { gate.admit($0) }, respond: { request in
            await access.handle(request, backend: library)
        }, status: { status in
            if case let .listening(at) = status { port = at }
        })
        server.start(port: 0)
        spin { port != nil }
        guard let port else { return fail("the server didn't listen") }

        // Paired as a browser would be: a code shown, then typed.
        access.startPairing(code: "000000")
        var key: String?
        Task {
            let request = WebRequest(method: "POST", path: "/api/pair", headers: ["host": "127.0.0.1", "x-leitmotif": "1"],
                                     body: Data("{\"code\": \"000000\"}".utf8))
            let cookie = await access.handle(request, backend: library).headers["Set-Cookie"] ?? ""
            key = String(cookie.dropFirst("leitmotif=".count).prefix { $0 != ";" })
        }
        spin { key != nil }
        guard let key, !key.isEmpty else { return fail("couldn't pair") }

        let size = NSSize(width: 1280, height: 760)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        var cookieSet = false
        let cookie = HTTPCookie(properties: [.domain: "127.0.0.1", .path: "/", .name: WebAccess.cookie, .value: key])!
        configuration.websiteDataStore.httpCookieStore.setCookie(cookie) { cookieSet = true }
        spin { cookieSet }
        view.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!))
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        if chat {
            view.evaluateJavaScript("document.querySelector('.cluster li button') && document.querySelector('.cluster li button').click()")
            RunLoop.main.run(until: Date().addingTimeInterval(2))
        }
        var picture: NSImage?
        var done = false
        view.takeSnapshot(with: nil) { image, _ in
            picture = image
            done = true
        }
        spin(seconds: 10) { done }
        server.stop()
        guard let picture, let tiff = picture.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]), (try? png.write(to: URL(fileURLWithPath: file))) != nil else {
            return fail("couldn't draw the page")
        }
        print("drew \(file)")
        return 0
    }

    private static func spin(seconds: TimeInterval = 5, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private static func fail(_ why: String) -> Int32 {
        FileHandle.standardError.write(Data("leitmotif: \(why)\n".utf8))
        return 1
    }
}
