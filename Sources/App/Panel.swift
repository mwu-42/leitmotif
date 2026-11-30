import AppKit
import SwiftUI

/// leitmotif's notch on Messages' window: a small glass tab flush against the window's left edge, near
/// its top, in Messages' own glass, shown while Messages is the app in front. Pointing at it opens it
/// into a drawer of the clusters, each a group of round faces as Messages shows pinned conversations;
/// it folds away again when the pointer leaves (or stays open, once clicked, till it's clicked shut).
/// Messages' window comes from the window list, whose frames need no permission. A non-activating
/// panel, so using it leaves Messages in front.
@MainActor
final class PanelController {
    static let messages = "com.apple.MobileSMS"

    private let library: Library
    private let model: AppModel
    let notch = NotchModel()
    private var panel: NSPanel?
    private var following: Timer?
    private var observers: [Any] = []
    /// When the pointer left the open drawer (it folds a moment later).
    private var leftAt: Date?
    /// The frame last asked for (the panel's own reports where an animation has got to).
    private var target: NSRect?

    init(library: Library, model: AppModel) {
        self.library = library
        self.model = model
        notch.toggled = { [weak self] in self?.toggle() }
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            })
        }
        update()
    }

    /// Following Messages while it's in front (ten times a second: its window may be dragged, and the
    /// pointer may come to the tab), and still otherwise.
    func update() {
        let front = NSWorkspace.shared.frontmostApplication
        guard library.panel, front?.bundleIdentifier == Self.messages, let pid = front?.processIdentifier else {
            following?.invalidate()
            following = nil
            hide()
            return
        }
        if following == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow(pid) } }
            timer.tolerance = 0.03
            RunLoop.main.add(timer, forMode: .common)
            following = timer
        }
        follow(pid)
    }

    private func hide() {
        panel?.orderOut(nil)
        target = nil
        notch.isOpen = false
        notch.stays = false
        leftAt = nil
    }

    private func toggle() {
        if notch.isOpen, notch.stays {
            // Unpinned: it folds once the pointer leaves, as when it was opened by pointing.
            notch.stays = false
        } else {
            notch.stays = true
            notch.isOpen = true
        }
        leftAt = nil
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier { follow(pid, animated: true) }
    }

    private func follow(_ pid: pid_t, animated: Bool = false) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return update() }
        guard let window = Self.messagesWindow(pid) else { return hide() }
        // Within the screens' usable parts (not under a Dock at the side, or the menu bar).
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard let tab = Notch.place(beside: window, screens: screens, open: false) else { return hide() }
        let open = Notch.place(beside: window, screens: screens, open: true)
        // Opened by pointing at the tab; folded a moment after the pointer leaves (unless clicked open).
        let pointer = NSEvent.mouseLocation
        var animate = animated
        if !notch.isOpen, tab.frame.contains(pointer), open != nil {
            notch.isOpen = true
            animate = true
        } else if notch.isOpen, !notch.stays, let open {
            if open.frame.insetBy(dx: -10, dy: -10).contains(pointer) || tab.frame.contains(pointer) {
                leftAt = nil
            } else if let leftAt {
                if Date().timeIntervalSince(leftAt) > 0.45 {
                    notch.isOpen = false
                    self.leftAt = nil
                    animate = true
                }
            } else {
                leftAt = Date()
            }
        }
        let place = notch.isOpen ? (open ?? tab) : tab
        if notch.inside != place.inside { notch.inside = place.inside }
        if notch.flush != place.flush { notch.flush = place.flush }
        let panel = self.panel ?? make()
        // Compared with what was last asked for, so a tick doesn't snap an opening drawer to its end and
        // back; a new place (Messages moved) replaces any animation under way.
        if target != place.frame {
            target = place.frame
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animate ? 0.2 : 0
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(place.frame, display: true)
            } completionHandler: { panel.invalidateShadow() }
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Notch.tab), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        // leitmotif is never the app in front while the notch is up: its tips show anyway.
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: NotchView(notch: notch, model: model, library: library))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        return panel
    }

    /// Messages' main window, in AppKit's coordinates (from the bottom left of the main screen): its
    /// biggest ordinary window on screen (not its Settings window, or a sheet), big enough to be the
    /// conversation window.
    static func messagesWindow(_ pid: pid_t) -> NSRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let primary = NSScreen.screens.first?.frame.height ?? 0
        var best: CGRect?
        for info in list {
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let cg = CGRect(dictionaryRepresentation: bounds as CFDictionary), cg.width >= 300, cg.height >= 200 else { continue }
            if best.map({ cg.width * cg.height > $0.width * $0.height }) ?? true { best = cg }
        }
        return best.map { NSRect(x: $0.minX, y: primary - $0.maxY, width: $0.width, height: $0.height) }
    }
}

/// Whether the notch is open, and which side of it meets Messages' window.
@MainActor
final class NotchModel: ObservableObject {
    @Published var isOpen = false
    /// Clicked open: stays till it's clicked shut.
    @Published var stays = false
    /// Inside Messages' window (it's against its screen's left edge): it meets the window on its left.
    @Published var inside = false
    /// Meeting the window's edge (ears drawn there); false for a drawer opened over the window.
    @Published var flush = true
    var toggled: () -> Void = {}
}

/// The Mac's notch on its side: long and shallow, joined to Messages' window along one edge, where its
/// "ears" curve into the window's edge, and rounded on the side away from it. Without ears (a drawer opened
/// over the window), a plain rounded card.
struct SideNotch: Shape {
    var attachedOnRight = true
    var ears = true
    var radius: CGFloat = 10
    var ear: CGFloat = Notch.ear

    func path(in rect: CGRect) -> Path {
        guard ears else { return Path(roundedRect: rect, cornerRadius: radius) }
        let w = rect.width, h = rect.height
        let f = min(ear, h / 4), r = min(radius, (h - 2 * f) / 2, w - f)
        var path = Path()
        // Drawn joined on the right (x = w), from the top of the joined edge round to its bottom.
        path.move(to: CGPoint(x: w, y: 0))
        path.addQuadCurve(to: CGPoint(x: w - f, y: f), control: CGPoint(x: w, y: f))
        path.addLine(to: CGPoint(x: r, y: f))
        path.addQuadCurve(to: CGPoint(x: 0, y: f + r), control: CGPoint(x: 0, y: f))
        path.addLine(to: CGPoint(x: 0, y: h - f - r))
        path.addQuadCurve(to: CGPoint(x: r, y: h - f), control: CGPoint(x: 0, y: h - f))
        path.addLine(to: CGPoint(x: w - f, y: h - f))
        path.addQuadCurve(to: CGPoint(x: w, y: h), control: CGPoint(x: w, y: h - f))
        path.closeSubpath()
        let mirrored = attachedOnRight ? path : path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0))
        return mirrored.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

/// The notch: the folded tab, or the drawer of clusters, in glass, in the notch's shape.
struct NotchView: View {
    @ObservedObject var notch: NotchModel
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    /// Messages' Liquid Glass (on screen); a plain material when drawn offscreen, where glass can't be.
    var glass = true

    var shape: SideNotch {
        SideNotch(attachedOnRight: !notch.inside, ears: notch.flush, radius: notch.isOpen ? 18 : 10)
    }

    var body: some View {
        ZStack(alignment: notch.inside ? .topLeading : .topTrailing) {
            if notch.isOpen {
                Drawer(notch: notch, model: model, library: library)
                    .frame(width: Notch.open.width)
                    .padding(.vertical, notch.flush ? Notch.ear : 0)
                    .transition(.opacity)
            } else {
                Tab(notch: notch, library: library)
                    .frame(width: Notch.tab.width)
                    .padding(.vertical, Notch.ear)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: notch.inside ? .topLeading : .topTrailing)
        .clipShape(shape)
        .modifier(Surface(glass: glass, shape: shape))
        .animation(.easeOut(duration: 0.15), value: notch.isOpen)
    }

    struct Surface: ViewModifier {
        let glass: Bool
        let shape: SideNotch

        func body(content: Content) -> some View {
            if glass { content.glassEffect(.regular, in: shape) } else { content.background(.regularMaterial, in: shape) }
        }
    }
}

/// The folded notch: leitmotif's mark, and how many new messages are in the clusters.
struct Tab: View {
    @ObservedObject var notch: NotchModel
    @ObservedObject var library: Library

    var body: some View {
        let unread = library.readable ? library.unreadOnClusters : 0
        VStack(spacing: 6) {
            // leitmotif's mark, four dots (drawn as shapes, so it looks the same on glass and off it).
            Grid(horizontalSpacing: 2.5, verticalSpacing: 2.5) {
                ForEach(0..<2, id: \.self) { _ in
                    GridRow { ForEach(0..<2, id: \.self) { _ in Circle().fill(Color(nsColor: .secondaryLabelColor)).frame(width: 5.5, height: 5.5) } }
                }
            }
            if unread > 0 {
                Text(unread > 99 ? "99+" : "\(unread)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 18, minHeight: 16)
                    .background(Capsule().fill(Theme.unread))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { notch.toggled() }
        .help(unread > 0 ? "leitmotif: \(unread) new" : "leitmotif")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unread > 0 ? "leitmotif, \(unread) new" : "leitmotif")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { notch.toggled() }
    }
}

/// The open notch: each cluster's chats as round faces, as Messages shows pinned conversations.
struct Drawer: View {
    @ObservedObject var notch: NotchModel
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("leitmotif").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.55))
                Spacer()
                Button { model.showClusters() } label: { Image(systemName: "rectangle.split.3x1") }
                    .help("Show the clusters' window").accessibilityLabel("Show the clusters' window")
                Button { notch.toggled() } label: { Image(systemName: notch.stays ? "pin.fill" : "pin") }
                    .help(notch.stays ? "Unpin: fold when the pointer leaves" : "Keep it open").accessibilityLabel(notch.stays ? "Unpin" : "Keep open")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !library.readable {
                        Text("leitmotif can't read Messages yet: it needs Full Disk Access.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if library.store.clusters.isEmpty {
                        Text("No clusters yet. Make one in leitmotif's window.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    ForEach(library.store.clusters) { cluster in ClusterFaces(model: model, library: library, cluster: cluster) }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
        }
    }
}

/// One cluster: its name, and its chats as faces, three to a row.
struct ClusterFaces: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    let cluster: Cluster

    var body: some View {
        let chats = library.chats(on: cluster)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(cluster.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                let unread = chats.reduce(0) { $0 + $1.unread }
                if unread > 0 { Count(unread) }
            }
            .padding(.horizontal, 4)
            if chats.isEmpty {
                Text("No chats in it yet.").font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            // Plain rows, not a lazy grid (lazy stacks can freeze on macOS 26).
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(stride(from: 0, to: chats.count, by: 3)), id: \.self) { start in
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(chats[start..<min(start + 3, chats.count)]) { chat in Face(model: model, chat: chat) }
                    }
                }
            }
        }
    }
}

/// A chat as a pinned conversation: a round face (the person's initials, or a group's), its new
/// messages' count on it, and its name below.
struct Face: View {
    @ObservedObject var model: AppModel
    let chat: Chat
    @Local private var hovering = false

    static let size: CGFloat = 54

    var body: some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Monogram(chat: chat).frame(width: Self.size, height: Self.size)
                if chat.unread > 0 {
                    Count(chat.unread).overlay(Capsule().strokeBorder(.background, lineWidth: 2)).offset(x: 4, y: -2)
                }
            }
            Text(chat.name)
                .font(.system(size: 11, weight: chat.unread > 0 ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 80)
        }
        .padding(.vertical, 6)
        .frame(width: 84)
        .background(RoundedRectangle(cornerRadius: 12).fill(hovering ? Color.primary.opacity(0.07) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.open(chat) }
        .help(chat.unread > 0 ? "\(chat.name): \(chat.unread) new" : chat.name)
        .contextMenu {
            Button("Open in Messages") { model.open(chat) }
            Button("Reply in leitmotif…") {
                model.showClusters()
                model.sheet = .chat(chat.id)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chat.name + (chat.unread > 0 ? ", \(chat.unread) new" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.open(chat) }
    }
}

/// Messages' face for someone without a picture: their initials, white on grey.
struct Monogram: View {
    let chat: Chat

    /// Name endings that aren't a family name.
    static let suffixes: Set<String> = ["jr", "jr.", "sr", "sr.", "ii", "iii", "iv", "phd", "md", "esq", "esq."]

    var initials: String? {
        var words = chat.name.split(separator: " ").filter { $0.first?.isLetter == true }
        while words.count > 1, let last = words.last, Self.suffixes.contains(last.lowercased().trimmingCharacters(in: .punctuationCharacters)) || Self.suffixes.contains(last.lowercased()) {
            words.removeLast()
        }
        guard let first = words.first?.first else { return nil }
        let second = chat.isGroup ? nil : words.dropFirst().last?.first
        return (String(first) + (second.map(String.init) ?? "")).uppercased()
    }

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(red: 0.66, green: 0.68, blue: 0.72), Color(red: 0.52, green: 0.54, blue: 0.58)],
                                         startPoint: .top, endPoint: .bottom))
            if let initials, !(chat.isGroup && chat.displayName == nil) {
                Text(initials).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            } else {
                Image(systemName: chat.isGroup ? "person.2.fill" : "person.fill").font(.system(size: 20)).foregroundStyle(.white.opacity(0.95))
            }
        }
    }
}
