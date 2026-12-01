import AppKit
import ImageIO
import SwiftUI

/// leitmotif's notch on Messages' window: the Mac's notch turned on its side, slim and long, on the outside
/// of the window's left edge near its top, in Messages' own colour, shown while Messages is the app in
/// front and the pointer comes near it (tucked into the window's edge otherwise). Pointing at it pops it out; a moment more opens it, on Oyl's springs, into a drawer of the
/// clusters, which folds again when the pointer leaves (or stays, once clicked, till it's clicked shut,
/// or a chat in it is chosen). It never covers any of Messages' window. Messages' window comes from the
/// window list, whose frames need no permission. A non-activating panel, so using it leaves Messages in
/// front.
@MainActor
final class PanelController {
    nonisolated static let messages = "com.apple.MobileSMS"
    /// Room round the notch for its shadow, on the sides away from Messages (clicks pass through it).
    static let margin: CGFloat = 18

    private let library: Library
    private let model: AppModel
    let notch = NotchModel()
    private var panel: NSPanel?
    private var following: Timer?
    private var observers: [Any] = []
    /// When the pointer came to the notch (it opens a moment later), and when it left the drawer (it
    /// folds a moment later).
    private var pointedAt: Date?
    private var leftAt: Date?
    /// The window's spread to the drawer's size (open, or folding): the shape springs inside it.
    private var spread = false
    private var last: (tab: CGRect, popped: CGRect, open: CGRect?)?
    private var shrinking: DispatchWorkItem?

    init(library: Library, model: AppModel) {
        self.library = library
        self.model = model
        notch.toggled = { [weak self] in self?.toggle() }
        notch.chose = { [weak self] in self?.fold() }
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

    /// Following Messages while it's in front (twenty times a second: its window may be dragged, and the
    /// pointer may come to the notch), and still otherwise.
    func update() {
        let front = NSWorkspace.shared.frontmostApplication
        // Not while the clusters' own window is over Messages' list: it's there already.
        guard library.panel, !SidebarDock.shared.docked, front?.bundleIdentifier == Self.messages, let pid = front?.processIdentifier else {
            following?.invalidate()
            following = nil
            hide()
            return
        }
        if following == nil {
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
            timer.tolerance = 0.01
            RunLoop.main.add(timer, forMode: .common)
            following = timer
        }
        follow(pid)
    }

    private func hide() {
        // Already hidden: nothing to publish (it's called each tick while Messages has no room for it).
        guard last != nil || notch.isOpen else { return }
        panel?.orderOut(nil)
        shrinking?.cancel()
        notch.isOpen = false
        notch.stays = false
        notch.hovering = false
        notch.near = false
        notch.rearrange.cancel()
        notch.expanded = nil
        notch.closedSubs = []
        spread = false
        pointedAt = nil
        leftAt = nil
        last = nil
    }

    /// Clicked: open (and stay), pin, or unpin (then it folds once the pointer leaves).
    private func toggle() {
        if notch.isOpen { notch.stays.toggle() } else { openUp(stays: true) }
        leftAt = nil
    }

    private func openUp(stays: Bool = false) {
        guard let last, last.open != nil else { return }
        shrinking?.cancel()
        pointedAt = nil
        leftAt = nil
        notch.stays = stays
        notch.expanded = nil
        notch.closedSubs = []
        // The window spreads first (the shape still drawn folded), then the shape springs open in it.
        spread = true
        layout(last.tab, last.popped, last.open)
        DispatchQueue.main.async {
            withAnimation(NotchView.open) {
                self.notch.isOpen = true
                self.notch.hovering = false
            }
        }
    }

    /// Folds on its spring, and the window shrinks back once it has.
    func fold() {
        guard notch.isOpen else { return }
        withAnimation(NotchView.close) {
            notch.isOpen = false
            notch.stays = false
            notch.expanded = nil
            notch.closedSubs = []
        }
        leftAt = nil
        shrinking?.cancel()
        let shrink = DispatchWorkItem { [weak self] in
            guard let self, !self.notch.isOpen, let last = self.last else { return }
            self.spread = false
            self.layout(last.tab, last.popped, last.open)
        }
        shrinking = shrink
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: shrink)
    }

    private func follow(_ pid: pid_t) {
        guard let window = Self.messagesWindow(pid) else { return hide() }
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard let tab = Notch.place(beside: window, screens: screens, open: false),
              let popped = Notch.place(beside: window, screens: screens, open: false, popped: true) else { return hide() }
        let open = Notch.place(beside: window, screens: screens, open: true)
        last = (tab, popped, open)
        let pointer = NSEvent.mouseLocation
        // Where pointing opens it: round the popped notch, reaching further out on the side away from Messages.
        let reach = NSRect(x: popped.minX - 20, y: popped.minY - 4, width: popped.width + 26, height: popped.height + 8)
        // Near it: out from Messages' edge; mostly to its outside, only a little into Messages' window.
        let near = NSRect(x: popped.minX - 130, y: popped.minY - 90, width: popped.width + 170, height: popped.height + 180)
            .contains(pointer)
        // Out on its bouncy pop; tucked away without overshoot (it would draw narrower than nothing).
        if notch.near != near { withAnimation(near ? NotchView.pop : NotchView.close) { notch.near = near } }
        if !notch.isOpen {
            // Pointed at: it pops out at once, and opens if the pointer stays a moment.
            let over = reach.contains(pointer)
            if notch.hovering != over { withAnimation(NotchView.pop) { notch.hovering = over } }
            if over, open != nil {
                if let pointedAt { if Date().timeIntervalSince(pointedAt) > 0.12 { openUp() } } else { pointedAt = Date() }
            } else {
                pointedAt = nil
            }
        } else if !notch.stays, notch.rearrange.drag == nil, let open {
            if open.insetBy(dx: -10, dy: -10).contains(pointer) || reach.contains(pointer) {
                leftAt = nil
            } else if let leftAt {
                if Date().timeIntervalSince(leftAt) > 0.25 { fold() }
            } else {
                leftAt = Date()
            }
        }
        if notch.isOpen, open == nil { fold() }
        layout(tab, popped, open)
        // Only where the notch is drawn takes clicks; its window's empty corners let them through.
        let shown = notch.isOpen ? (open ?? popped) : notch.hovering ? popped : near ? tab : .zero
        // (All of it while something's dragged in the drawer, so the drag isn't lost past its edge.)
        let ignores = notch.rearrange.drag == nil && !shown.insetBy(dx: -2, dy: -2).contains(pointer)
        if panel?.ignoresMouseEvents != ignores { panel?.ignoresMouseEvents = ignores }
    }

    /// The window: the folded notch's place, or (spread) the drawer's, with room for the shadow on the
    /// sides away from Messages (never over it); and where in it the shape is drawn in each state.
    private func layout(_ tab: CGRect, _ popped: CGRect, _ open: CGRect?) {
        let biggest = spread ? (open ?? popped).union(popped) : popped
        let m = Self.margin
        let canvas = NSRect(x: biggest.minX - m, y: biggest.minY - m, width: biggest.width + m, height: biggest.height + 2 * m)
        let inside = { (r: CGRect) in CGRect(x: r.minX - canvas.minX, y: canvas.maxY - r.maxY, width: r.width, height: r.height) }
        var rects = NotchModel.Rects(tab: inside(tab), pop: inside(popped), open: inside(open ?? popped))
        if !spread { rects.open = rects.pop }
        let panel = self.panel ?? make()
        // The window and where the shape is in it change together, so the shape stays put on screen
        // (dragging Messages moves only the window: the rects aren't set again, which would redraw the notch).
        if notch.rects != rects {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { notch.rects = rects }
        }
        if panel.frame != canvas { panel.setFrame(canvas, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Notch.tab), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Its shadow is drawn with it (the window's own wouldn't follow the springing shape).
        panel.hasShadow = false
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
        // As NSDictionary, not [String: Any]: bridging every window's dictionary, twenty times a second, costs far more.
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [NSDictionary] else { return nil }
        let primary = NSScreen.screens.first?.frame.height ?? 0
        var best: CGRect?
        for info in list {
            guard info[kCGWindowOwnerPID] as? pid_t == pid, info[kCGWindowLayer] as? Int == 0,
                  (info[kCGWindowAlpha] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let cg = CGRect(dictionaryRepresentation: bounds), cg.width >= 300, cg.height >= 200 else { continue }
            if best.map({ cg.width * cg.height > $0.width * $0.height }) ?? true { best = cg }
        }
        return best.map { NSRect(x: $0.minX, y: primary - $0.maxY, width: $0.width, height: $0.height) }
    }
}

/// The notch's state: open, kept open, pointed at, which cluster is spread out, and where its shape is
/// drawn in its window (SwiftUI's coordinates, from the window's top left).
@MainActor
final class NotchModel: ObservableObject {
    struct Rects: Equatable {
        var tab: CGRect = .zero
        var pop: CGRect = .zero
        var open: CGRect = .zero
    }

    @Published var isOpen = false
    /// Clicked open: stays till it's clicked shut (or a chat in it is chosen).
    @Published var stays = false
    @Published var hovering = false
    /// The pointer is near: the folded notch is out (it's tucked into Messages' edge otherwise).
    @Published var near = false
    /// The cluster spread out to show all its chats (the rest stay stacked); its sub-clusters show open,
    /// but for those closed.
    @Published var expanded: String?
    @Published var closedSubs: Set<String> = []
    @Published var rects = Rects()
    /// Rearranging the drawer by dragging.
    let rearrange = Rearrange()
    var toggled: () -> Void = {}
    /// A chat was chosen in it: it folds.
    var chose: () -> Void = {}
}

/// The Mac's notch on its side: joined to Messages' window along its right edge, where its "ears" curve
/// into the window's edge, and rounded on the side away from it. Its curves spring with it.
struct SideNotch: Shape {
    var radius: CGFloat
    var ear: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, ear) }
        set { (radius, ear) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let f = max(0, min(ear, h / 4, w / 2)), r = max(0, min(radius, (h - 2 * f) / 2, w - f))
        var path = Path()
        path.move(to: CGPoint(x: w, y: 0))
        path.addQuadCurve(to: CGPoint(x: w - f, y: f), control: CGPoint(x: w, y: f))
        path.addLine(to: CGPoint(x: r, y: f))
        path.addQuadCurve(to: CGPoint(x: 0, y: f + r), control: CGPoint(x: 0, y: f))
        path.addLine(to: CGPoint(x: 0, y: h - f - r))
        path.addQuadCurve(to: CGPoint(x: r, y: h - f), control: CGPoint(x: 0, y: h - f))
        path.addLine(to: CGPoint(x: w - f, y: h - f))
        path.addQuadCurve(to: CGPoint(x: w, y: h), control: CGPoint(x: w, y: h - f))
        path.closeSubpath()
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

/// The notch: tucked into Messages' edge, folded (empty, in Messages' colour), popped out a little when pointed at, or open into the
/// drawer of clusters, springing between them as Oyl's notch does.
struct NotchView: View {
    @ObservedObject var notch: NotchModel
    let model: AppModel
    @ObservedObject var library: Library

    // Oyl's timing (after Atoll): a bouncy pop when pointed at, critically damped springs to open and close.
    static let pop = Animation.bouncy.speed(1.2)
    static let open = Animation.spring(response: 0.31, dampingFraction: 1)
    static let close = Animation.spring(response: 0.38, dampingFraction: 1)
    /// Messages' own background.
    static let colour = Color(nsColor: .windowBackgroundColor)

    var body: some View {
        let tab = notch.rects.tab, unread = library.unreadOnClusters
        let r = notch.isOpen ? notch.rects.open : notch.hovering ? notch.rects.pop
            : notch.near ? tab : CGRect(x: tab.maxX, y: tab.minY, width: 0, height: tab.height)
        let shape = SideNotch(radius: notch.isOpen ? 18 : 7, ear: notch.isOpen ? 12 : Notch.ear)
        ZStack(alignment: .topLeading) {
            // The shape and its shadow, unclipped…
            shape.fill(Self.colour)
                .shadow(color: .black.opacity(notch.isOpen ? 0.2 : 0.1), radius: notch.isOpen ? 14 : 4, x: -1, y: 2)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
            // …and the drawer's contents at their full size, shown through the shape as it opens over them.
            ZStack(alignment: .topTrailing) {
                if notch.isOpen {
                    Drawer(notch: notch, rearrange: notch.rearrange, model: model, library: library)
                        .frame(width: notch.rects.open.width, height: notch.rects.open.height)
                        .transition(.blurReplace.combined(with: .opacity))
                }
            }
            .frame(width: r.width, height: r.height, alignment: .topTrailing)
            .clipShape(shape)
            .offset(x: r.minX, y: r.minY)
            .contentShape(shape.offset(x: r.minX, y: r.minY))
            .onTapGesture { if !notch.isOpen { notch.toggled() } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .help(notch.isOpen ? "" : unread > 0 && library.readable ? "leitmotif: \(unread) new" : "leitmotif")
        .accessibilityElement(children: notch.isOpen ? .contain : .ignore)
        .accessibilityLabel(notch.isOpen ? "leitmotif's clusters" : "leitmotif")
        .accessibilityAddTraits(notch.isOpen ? [] : .isButton)
    }
}

/// A newer leitmotif's ready: a mark in the notch's head that opens the window, where it says so.
struct UpdateMark: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if case .behind = model.update, !model.updateLater {
            Button { model.showClusters() } label: { Image(systemName: "arrow.down.circle") }
                .help("A newer leitmotif is ready").accessibilityLabel("A newer leitmotif is ready")
        }
    }
}

/// The open notch: the clusters stacked one under another, each a pile of its chats' faces; clicked, one
/// spreads out (the others stay stacked) to show all its chats.
struct Drawer: View {
    @ObservedObject var notch: NotchModel
    /// Watched for the clusters' own gap, when one's dragged.
    @ObservedObject var rearrange: Rearrange
    let model: AppModel
    @ObservedObject var library: Library
    @Namespace private var faces

    /// Two faces across at most (one when the drawer's narrow).
    var columns: Int { min(2, max(1, Int((notch.rects.open.width - 44) / Face.cell))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("leitmotif").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(nsColor: .secondaryLabelColor))
                Spacer()
                UpdateMark(model: model)
                Button { model.showClusters() } label: { Image(systemName: "slider.horizontal.3") }
                    .help("Show the clusters' window").accessibilityLabel("Show the clusters' window")
                Button { notch.toggled() } label: { Image(systemName: notch.stays ? "pin.fill" : "pin") }
                    .help(notch.stays ? "Unpin: fold when the pointer leaves" : "Keep it open").accessibilityLabel(notch.stays ? "Unpin" : "Keep open")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !library.readable {
                        Text("leitmotif can't read Messages yet: it needs Full Disk Access.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if library.store.clusters.isEmpty {
                        Text("No clusters yet. Make one in leitmotif's window.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    ForEach(notch.rearrange.shown(library.store.clusters.map(\.id), in: .clusters), id: \.self) { id in
                        if let id, let cluster = library.store.clusters.first(where: { $0.id == id }) {
                            ClusterStack(notch: notch, rearrange: notch.rearrange, model: model, library: library, cluster: cluster, columns: columns, faces: faces)
                        } else {
                            Color.clear.frame(height: notch.rearrange.drag?.size.height ?? 0).spots([.gap], in: notch.rearrange)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 20)
                .coordinateSpace(.named(Rearrange.space))
                .overlay(alignment: .topLeading) {
                    LiftedCopy(rearrange: notch.rearrange, lifted: notch.rearrange.lifted, notch: notch, model: model, library: library, columns: columns, faces: faces)
                }
                // Rearranging: alongside the faces' clicks, so a click still opens a chat.
                .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(Rearrange.space))
                    .onChanged { notch.rearrange.moved(to: $0.location, from: $0.startLocation) }
                    .onEnded { _ in notch.rearrange.ended(library: library) })
            }
            .scrollIndicators(.never)
        }
        .onDisappear { notch.rearrange.cancel() }
    }
}

/// A cluster (or a sub-cluster within one), stacked: its name, its new messages, and its chats as a pile
/// of faces; spread out (when clicked), all its chats, the pile's faces flowing to their places, and (for a
/// cluster) its sub-clusters, each stacked in turn.
struct ClusterStack: View {
    @ObservedObject var notch: NotchModel
    @ObservedObject var rearrange: Rearrange
    let model: AppModel
    @ObservedObject var library: Library
    let cluster: Cluster
    /// A sub-cluster of `cluster`, drawn within it (nil: the cluster itself).
    var sub: Subcluster? = nil
    let columns: Int
    let faces: Namespace.ID
    /// The lifted copy of a sub-cluster being dragged (not laid out among the rest).
    var copy = false
    @Local private var hovering = false

    static let spread = Animation.spring(response: 0.42, dampingFraction: 0.78)
    static let pile = 4

    var id: String { sub?.id ?? cluster.id }
    var name: String { sub?.name ?? cluster.name }
    var isSpread: Bool { sub.map { !notch.closedSubs.contains($0.id) } ?? (notch.expanded == cluster.id) }
    var place: Rearrange.Place { Rearrange.Place(cluster: cluster.id, sub: sub?.id) }
    var subs: Rearrange.Place { Rearrange.Place(cluster: cluster.id, subs: true) }
    /// Where it's kept for rearranging: spread, as somewhere chats (or, a cluster, its sub-clusters) go; folded,
    /// as a pile to drop onto; a sub-cluster, as one of its cluster's.
    var spots: [Rearrange.Spot] {
        if copy { return [] }
        var spots: [Rearrange.Spot] = [isSpread ? .list(sub == nil ? subs : place) : .pile(place)]
        spots.append(sub.map { .item(subs, $0.id) } ?? .item(.clusters, cluster.id))
        return spots
    }

    var body: some View {
        // What's spread out shows only its own chats (its sub-clusters stack below them); the pile, all of them.
        let own = library.chats(on: cluster, sub: sub?.id)
        let all = sub == nil ? library.chats(on: cluster) : own
        let unread = all.reduce(0) { $0 + $1.unread }
        let draggingChat = rearrange.drag?.kind == .chat
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                if sub != nil { Image(systemName: "folder").font(.system(size: 9)).foregroundStyle(.tertiary) }
                Text(name).font(.system(size: sub == nil ? 12 : 11, weight: .semibold)).lineLimit(1)
                if unread > 0 { Count(unread) }
                Spacer(minLength: 2)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isSpread ? 90 : 0))
            }
            if all.isEmpty, !(isSpread && draggingChat) {
                Text("No chats in it yet.").font(.system(size: 10)).foregroundStyle(.secondary)
            } else if isSpread {
                VStack(alignment: .leading, spacing: 6) {
                    let shown = rearrange.shown(own.map(\.id), in: place)
                    if !shown.isEmpty || draggingChat {
                        FaceGrid(columns: columns) {
                            ForEach(Array(shown.enumerated()), id: \.element) { index, id in
                                if let id, let chat = library.chat(id) {
                                    Face(notch: notch, model: model, library: library, chat: chat, place: place, faces: faces, key: self.id + "/" + id, copy: copy)
                                        .transition(id == rearrange.dropped ? .identity
                                                    : .scale(scale: 0.6).combined(with: .opacity).animation(Self.spread.delay(Double(index) * 0.025)))
                                } else {
                                    Color.clear.frame(width: Face.cell, height: rearrange.drag?.size.height ?? Face.cell).spots(copy ? [] : [.gap], in: rearrange)
                                }
                            }
                        }
                        // Room to drop into, while a chat's dragged and its own list is empty.
                        .frame(minHeight: draggingChat && shown.isEmpty ? 44 : 0, alignment: .topLeading)
                        .spots(copy || sub != nil ? [] : [.list(place)], in: rearrange)
                    }
                    if sub == nil {
                        ForEach(rearrange.shown(cluster.subclusters.map(\.id), in: subs), id: \.self) { id in
                            if let id, let inner = cluster.subclusters.first(where: { $0.id == id }) {
                                ClusterStack(notch: notch, rearrange: rearrange, model: model, library: library, cluster: cluster, sub: inner, columns: columns, faces: faces)
                                    .transition(id == rearrange.dropped ? .identity : .opacity.combined(with: .move(edge: .top)))
                            } else {
                                Color.clear.frame(height: rearrange.drag?.size.height ?? 0).spots([.gap], in: rearrange)
                            }
                        }
                    }
                }
            } else {
                // The pile: the first few faces overlapping, and how many more.
                HStack(spacing: -9) {
                    ForEach(Array(all.prefix(Self.pile).enumerated()), id: \.element.id) { index, chat in
                        FaceCircle(library: library, chat: chat, size: 28)
                            .overlay(Circle().strokeBorder(NotchView.colour, lineWidth: 1.5))
                            .overlay(alignment: .topTrailing) { if chat.unread > 0 { Circle().fill(Theme.unread).frame(width: 8, height: 8) } }
                            .modifier(Matched(id: id + "/" + chat.id, in: faces, on: !copy))
                            .zIndex(Double(Self.pile - index))
                    }
                    if all.count > Self.pile {
                        Text("+\(all.count - Self.pile)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 14)
                    }
                }
            }
        }
        .padding(sub == nil ? 11 : 8)
        .background(RoundedRectangle(cornerRadius: sub == nil ? 13 : 10).fill(Color.primary.opacity(hovering || isSpread ? 0.07 : 0.04)))
        // A pile something's dragged over, ready to take it.
        .overlay(RoundedRectangle(cornerRadius: sub == nil ? 13 : 10).strokeBorder(Color.accentColor, lineWidth: rearrange.drag?.pile == place && !copy ? 2 : 0))
        .scaleEffect((hovering && !isSpread) || (rearrange.drag?.pile == place && !copy) ? 1.03 : 1)
        .animation(Rearrange.glide, value: rearrange.drag?.pile == place)
        .contentShape(RoundedRectangle(cornerRadius: 13))
        .spots(spots, in: rearrange)
        .onHover { over in withAnimation(NotchView.pop) { hovering = over } }
        .onTapGesture {
            withAnimation(Self.spread) {
                if let sub {
                    if isSpread { notch.closedSubs.insert(sub.id) } else { notch.closedSubs.remove(sub.id) }
                } else {
                    // Opened: its sub-clusters open with it.
                    notch.closedSubs = []
                    notch.expanded = isSpread ? nil : cluster.id
                }
            }
        }
        .accessibilityElement(children: isSpread ? .contain : .combine)
        .accessibilityLabel(name + (unread > 0 ? ", \(unread) new" : ""))
        .accessibilityHint(isSpread ? "Shows its chats" : "Spreads out its chats")
    }
}

/// A face's place shared with the pile it flows from, but not for a lifted copy (which would take it over).
struct Matched: ViewModifier {
    let id: String
    let `in`: Namespace.ID
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.matchedGeometryEffect(id: id, in: self.in) } else { content }
    }
}

/// A chat as a pinned conversation: its round face (a group's photo, or initials), its new messages'
/// count on it, and its name below. Choosing it opens it in Messages and folds the notch.
struct Face: View {
    let notch: NotchModel
    let model: AppModel
    @ObservedObject var library: Library
    let chat: Chat
    /// The list it's in (for rearranging).
    let place: Rearrange.Place
    let faces: Namespace.ID
    /// Its place among the faces (a chat may be in more than one cluster).
    let key: String
    /// The lifted copy of one being dragged.
    var copy = false
    @Local private var hovering = false

    /// As big as a group chat's faces in Messages.
    static let size: CGFloat = 40
    static let cell: CGFloat = 70

    var body: some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                FaceCircle(library: library, chat: chat, size: Self.size)
                    .modifier(Matched(id: key, in: faces, on: !copy))
                if chat.unread > 0 {
                    Count(chat.unread).overlay(Capsule().strokeBorder(NotchView.colour, lineWidth: 1.5)).scaleEffect(0.85).offset(x: 5, y: -3)
                }
            }
            .scaleEffect(hovering ? 1.08 : 1)
            // Wrapped, not cut short: a group's name is often long.
            Text(chat.name)
                .font(.system(size: 10, weight: chat.unread > 0 ? .semibold : .regular))
                .lineLimit(chat.isGroup ? nil : 3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.cell - 4)
        }
        .padding(.vertical, 3)
        .frame(width: Self.cell)
        .contentShape(Rectangle())
        .spots(copy ? [] : [.item(place, chat.id)], in: notch.rearrange)
        .onHover { over in withAnimation(NotchView.pop) { hovering = over } }
        .onTapGesture(perform: choose)
        .help(chat.unread > 0 ? "\(chat.name): \(chat.unread) new" : chat.name)
        .contextMenu {
            Button("Open in Messages", action: choose)
            Button("Reply in leitmotif…") {
                model.showClusters()
                model.sheet = .chat(chat.id)
            }
            if chat.isGroup { PhotoMenu(model: model, library: library, chat: chat) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chat.name + (chat.unread > 0 ? ", \(chat.unread) new" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, choose)
    }

    private func choose() {
        model.open(chat)
        notch.chose()
    }
}

/// Choosing a group's photo in leitmotif (as Messages lets you), or going back to Messages' own.
struct PhotoMenu: View {
    let model: AppModel
    @ObservedObject var library: Library
    let chat: Chat

    var body: some View {
        Divider()
        Button("Choose Group Photo…") { model.choosePhoto(for: chat) }
        if library.chosenPhoto(for: chat.id) != nil {
            Button(chat.photo == nil ? "Remove Group Photo" : "Use Messages' Group Photo") { library.removeChosenPhoto(for: chat.id) }
        }
    }
}

/// A chat's round face: its photo (chosen in leitmotif, or a group's from Messages), else its initials.
struct FaceCircle: View {
    @ObservedObject var library: Library
    let chat: Chat
    let size: CGFloat
    @Local private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else {
                Monogram(chat: chat, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        // A chosen photo comes or goes only with photoVersion: the disk is looked at then, not on each redraw.
        .task(id: "\(chat.id)|\(chat.photo?.path ?? "")|\(library.photoVersion)") { image = await Photos.thumbnail(library.photo(for: chat)) }
    }
}

/// Small copies of chats' photos, made off the main thread and kept.
enum Photos {
    private static let kept = NSCache<NSString, CGImageBox>()

    final class CGImageBox: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    static func thumbnail(_ url: URL?) async -> CGImage? {
        guard let url else { return nil }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(stamp)" as NSString
        if let box = kept.object(forKey: key) { return box.image }
        let box = await Task.detached(priority: .utility) { () -> CGImageBox? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = Attachments.upright(source, longest: 160) else { return nil }
            return CGImageBox(image)
        }.value
        if let box { kept.setObject(box, forKey: key) }
        return box?.image
    }
}

/// Messages' face for someone without a picture: their initials, white on grey.
struct Monogram: View {
    let chat: Chat
    var size: CGFloat = 52

    /// Name endings that aren't a family name.
    static let suffixes: Set<String> = ["jr", "sr", "ii", "iii", "iv", "phd", "md", "esq"]

    var initials: String? {
        var words = chat.name.split(separator: " ").filter { $0.first?.isLetter == true }
        while words.count > 1, let last = words.last, Self.suffixes.contains(last.lowercased().trimmingCharacters(in: .punctuationCharacters)) {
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
                Text(initials).font(.system(size: size * 0.38, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            } else {
                Image(systemName: chat.isGroup ? "person.2.fill" : "person.fill").font(.system(size: size * 0.38)).foregroundStyle(.white.opacity(0.95))
            }
        }
    }
}
