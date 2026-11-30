import AppKit
import Network
import os

/// The PC's page: served on the Mac's tailnet address only (never on every address: nothing on the
/// Wi-Fi or the internet can reach it), on port 47670, to browsers paired with a code the app shows.
/// Off to begin with; turned on in Settings. Tailscale can come up after leitmotif does, or its
/// address change, so it's looked at again each minute and on waking (as Oyl's RemoteUsage does).
@MainActor
final class WebController: ObservableObject {
    /// Clear of Oyl's phone remote (47640 and the few after it), its other computers' port (47681), and
    /// toyl's phone page (47650 and after). Oyl is told it (docs/oyl-integration.md).
    static let port: UInt16 = 47670

    @Published private(set) var status = "Off"
    /// The page's address, for the owner to open on their PC. Private: shown in the window only.
    @Published private(set) var address: String?
    @Published private(set) var pairing: Pairing?
    @Published private(set) var browsers: [Browser]

    let access: WebAccess
    private let library: Library
    private var server: WebServer?
    private var bound: String?
    private var name: String?
    private var timer: Timer?
    private var ending: Timer?
    private var observers: [Any] = []
    private static let log = Logger(subsystem: "local.leitmotif", category: "web")

    init(library: Library) {
        self.library = library
        access = WebAccess(browsers: library.store.browsers)
        browsers = library.store.browsers
        access.changed = { [weak self] browsers in
            guard let self else { return }
            self.library.keep(browsers: browsers)
            self.browsers = browsers
            self.pairing = self.access.pairing
        }
    }

    var isOn: Bool {
        get { library.web }
        set {
            library.web = newValue
            objectWillChange.send()
            check()
        }
    }

    func start() {
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        })
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        check()
    }

    /// Listening on the tailnet's address while it's on and there is one; on it again if it's changed.
    func check() {
        guard library.web else {
            stopListening()
            status = "Off"
            address = nil
            return
        }
        let found = Tailnet.address()
        guard found != bound || server == nil else { return }
        stopListening()
        guard let found, let host = IPv4Address(found) else {
            status = "Waiting for Tailscale"
            address = nil
            return
        }
        bound = found
        access.hosts = [found]
        address = "http://\(found):\(Self.port)"
        Task.detached(priority: .utility) {
            let name = Tailnet.dnsName()
            await MainActor.run { self.named(name, for: found) }
        }
        let access = self.access, library = self.library
        let server = WebServer(only: .ipv4(host), bodyLimit: WebAccess.bodyLimit, timeout: 120, respond: { request in
            await access.handle(request, backend: library)
        }, status: { [weak self] status in
            guard let self else { return }
            switch status {
            case .starting: self.status = "Starting"
            case .listening: self.status = "On, on your tailnet"
            case let .failed(why):
                self.status = "Couldn't listen: " + why
                Self.log.error("Couldn't listen for the PC page: \(why, privacy: .public)")
            }
        })
        server.start(port: Self.port)
        self.server = server
    }

    /// The Mac's tailnet name, once Tailscale's said it: requests may come to it too, and it's the nicer
    /// address to type.
    private func named(_ name: String?, for address: String) {
        guard bound == address, let name else { return }
        self.name = name
        var hosts: Set<String> = [address, name]
        if let short = name.split(separator: ".").first { hosts.insert(String(short)) }
        access.hosts = hosts
        self.address = "http://\(name):\(Self.port)"
    }

    private func stopListening() {
        server?.stop()
        server = nil
        bound = nil
        name = nil
    }

    /// The numeric address too, for when the name doesn't resolve on the PC.
    var numericAddress: String? { bound.map { "http://\($0):\(Self.port)" } }

    /// A new code to pair a browser with, shown for five minutes.
    func pair() {
        pairing = access.startPairing()
        ending?.invalidate()
        ending = Timer.scheduledTimer(withTimeInterval: Pairing.lasts, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.access.pairing?.paired == nil { self.access.stopPairing() }
                self.pairing = nil
            }
        }
    }

    func stopPairing() {
        access.stopPairing()
        pairing = nil
        ending?.invalidate()
    }

    func forgetBrowsers() { access.forgetBrowsers() }
}
