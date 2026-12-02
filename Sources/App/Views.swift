import Contacts
import SwiftUI

/// SwiftUI's `@State`, by its type: in the macOS 26 SDK the attribute is a macro whose plugin only
/// ships with Xcode, and leitmotif's built with the command line tools alone (toyl's way round it).
typealias Local<Value> = SwiftUI.State<Value>

/// The window: the clusters side by side, each chat on them marked when it has new messages.
struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    @Local private var contactsLater = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(model: model, library: library)
            // Settings is a page of the window, pushed in from the side (as an iPhone's are), not a sheet over it.
            ZStack(alignment: .top) {
                if model.settings {
                    SettingsView(model: model, library: library)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    clusters.transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .clipped()
        }
        .frame(minWidth: 240, minHeight: 320)
        .background(Theme.window)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case let .addChats(cluster, sub): AddChats(library: library, clusterID: cluster, sub: sub)
            case let .chat(chat): ChatView(model: model, library: library, chatID: chat)
            case .intro: Intro(library: library)
            }
        }
    }

    private var clusters: some View {
        VStack(spacing: 0) {
            switch library.state {
            case .notPermitted: AccessBanner(model: model)
            case let .unexpected(why): Banner(symbol: "exclamationmark.triangle", title: "leitmotif couldn't make sense of Messages' database",
                                              detail: "Your clusters are kept. (\(why))") { EmptyView() }
            default: EmptyView()
            }
            if library.readable, model.contacts == .notDetermined, !contactsLater {
                Banner(symbol: "person.crop.circle", title: "Show names instead of numbers?",
                       detail: "leitmotif can take people's names from Contacts. They stay on your Mac and your own PC.") {
                    Button("Use Contacts") { model.allowContacts() }
                    Button("Not now") { contactsLater = true }
                }
            }
            if case let .behind(changes) = model.update, !model.updateLater {
                Banner(symbol: "arrow.down.circle", title: "A newer leitmotif is ready",
                       detail: "\(changes) change\(changes == 1 ? "" : "s") since this one. Updating builds it in Terminal, then reopens leitmotif.") {
                    Button("Update") { model.runUpdate() }
                    Button("Later") { model.updateLater = true }
                }
            }
            if library.store.clusters.isEmpty {
                NoClusters(model: model, library: library)
            } else {
                ClustersView(model: model, library: library)
            }
        }
    }
}

/// How to use leitmotif, in a few lines: shown at launch till it's been read.
struct Intro: View {
    let library: Library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("leitmotif").font(.headline)
            Line(symbol: "rectangle.lefthalf.inset.filled", text: "Point at the left edge of Messages' window to open your clusters.")
            Line(symbol: "plus", text: "Make clusters here. Drag to arrange; swipe a chat left to remove it.")
            Line(symbol: "cursorarrow.click", text: "Click a chat to open it in Messages.")
            Line(symbol: "slider.horizontal.3", text: "This, in the notch, brings this window back. Click off it to close it.")
            HStack {
                Spacer()
                Button("Got it") {
                    library.introduced = true
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    private struct Line: View {
        let symbol: String
        let text: String

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

enum Theme {
    static let window = Color(nsColor: .windowBackgroundColor)
    static let column = Color(nsColor: .controlBackgroundColor)
    static let line = Color.primary.opacity(0.08)
    static let unread = Color.accentColor
    /// Going between the window's pages.
    static let page = Animation.spring(response: 0.36, dampingFraction: 0.88)
}

struct TopBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library

    var body: some View {
        HStack(spacing: 10) {
            if model.settings {
                Button { withAnimation(Theme.page) { model.settings = false } } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        Text("leitmotif").font(.system(size: 13, weight: .semibold))
                    }
                }
                .keyboardShortcut(.cancelAction)
                .help("Back to your clusters").accessibilityLabel("Back to your clusters")
            } else {
                Text("leitmotif").font(.system(size: 13, weight: .semibold))
                if let version = AppModel.version {
                    Text(version).font(.system(size: 11)).foregroundStyle(.tertiary)
                        .help(AppModel.commit.map { "Built from \($0)" } ?? "")
                }
                let unread = library.unreadOnClusters
                if unread > 0, library.readable { Text("\(unread) new").font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            if !model.settings {
                // Its words when there's room; just its mark at a sidebar's width.
                ViewThatFits(in: .horizontal) {
                    Button { model.renaming = library.addCluster(named: "") } label: { Label("New cluster", systemImage: "plus") }
                    Button { model.renaming = library.addCluster(named: "") } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New cluster")
                }
                .help("Make a cluster: a group of chats, named as you like")
            }
            Button { withAnimation(Theme.page) { model.settings.toggle() } } label: { Image(systemName: model.settings ? "gearshape.fill" : "gearshape") }
                .help(model.settings ? "Back to your clusters" : "Settings: Messages, Contacts, your PC")
                .accessibilityLabel(model.settings ? "Back to your clusters" : "Settings")
        }
        .buttonStyle(.borderless)
        .padding(.leading, model.docked ? 14 : 80) // the window's buttons, but over Messages (hidden there)
        .padding(.trailing, 14)
        .frame(height: 38)
    }
}

struct Banner<Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack { actions }.padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.column))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}

struct AccessBanner: View {
    let model: AppModel

    var body: some View {
        Banner(symbol: "lock", title: "leitmotif can't read your messages yet",
               detail: "It reads Messages' own database on this Mac (only reads it), and macOS keeps that behind Full Disk Access. "
                   + "Turn leitmotif on in Privacy & Security, Full Disk Access, then quit and reopen leitmotif (macOS lets it in only from its next start). "
                   + "Until then your clusters are kept, but their chats can't be shown.") {
            Button("Open Full Disk Access") { model.openFullDiskAccess() }
            Button("Quit and Reopen") { model.reopen() }
        }
    }
}

struct NoClusters: View {
    let model: AppModel
    @ObservedObject var library: Library

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.split.3x1").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text("No clusters yet").font(.system(size: 15, weight: .semibold))
            Text("A cluster is a group of chats you name: School, Family. Each chat in it shows when it has new messages.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 320)
            Button("New cluster") { model.renaming = library.addCluster(named: "") }.controlSize(.large).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ClustersView: View {
    let model: AppModel
    @ObservedObject var library: Library

    var body: some View {
        // Side by side when there's room for two; stacked, as Messages' own list is, when it's as narrow as
        // its sidebar (where it opens over Messages).
        GeometryReader { space in
            let stacked = space.size.width < 2 * ClusterColumn.width + 48
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            ScrollView(stacked ? .vertical : .horizontal) {
                layout {
                    ForEach(Array(library.store.clusters.enumerated()), id: \.element.id) { index, cluster in
                        ClusterColumn(model: model, library: library, cluster: cluster, index: index, stacked: stacked)
                    }
                }
                .padding([.horizontal, .bottom], stacked ? 10 : 16)
                .padding(.top, 4)
                .frame(maxHeight: stacked ? nil : .infinity, alignment: .top)
            }
        }
    }
}

struct ClusterColumn: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    let cluster: Cluster
    let index: Int
    /// One under another (a narrow window): as wide as the window, as tall as its chats.
    var stacked = false
    @Local private var draft = ""
    @Local private var deleting = false
    @Local private var dropping = false
    @FocusState private var naming: Bool

    static let width: CGFloat = 264

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.5)
            if stacked { list } else { ScrollView(.vertical) { list } }
        }
        .frame(width: stacked ? nil : Self.width)
        .frame(maxWidth: stacked ? .infinity : nil, maxHeight: stacked ? nil : .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.column))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(dropping ? Color.accentColor : Theme.line, lineWidth: dropping ? 2 : 1))
        .dropDestination(for: String.self) { items, _ in Drop.take(items, into: cluster, at: index, sub: nil, library: library) } isTargeted: { dropping = $0 }
        .confirmationDialog("Delete the cluster “\(cluster.name)”?", isPresented: $deleting) {
            Button("Delete cluster", role: .destructive) { library.delete(cluster: cluster.id) }
        } message: { Text("Its chats stay in Messages.") }
        .onAppear { if model.renaming == cluster.id { startRenaming() } }
        .onChange(of: model.renaming) { _, now in if now == cluster.id { startRenaming() } }
    }

    private var list: some View {
        let own = library.chats(on: cluster, sub: nil)
        return VStack(spacing: 1) {
                    ForEach(own) { chat in ChatRow(model: model, library: library, chat: chat, cluster: cluster, sub: nil) }
                    ForEach(cluster.subclusters) { sub in SubclusterSection(model: model, library: library, cluster: cluster, sub: sub, column: $dropping) }
                    if own.isEmpty, cluster.subclusters.isEmpty {
                        Text(cluster.chats.isEmpty ? "No chats in this cluster yet." : library.readable ? "Its chats are gone from Messages." : "Its chats show once leitmotif can read Messages.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        Button { model.sheet = .addChats(cluster: cluster.id, sub: nil) } label: { Label("Add chats", systemImage: "plus") }
                        Spacer()
                        Button { model.renaming = library.addSubcluster(named: "", in: cluster.id) } label: { Label("Sub-cluster", systemImage: "folder.badge.plus") }
                            .help("Make a sub-cluster: a group of chats within this cluster")
                    }
                    .font(.system(size: 12))
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
        }
        .padding(4)
    }

    private var header: some View {
        HStack(spacing: 6) {
            if model.renaming == cluster.id {
                TextField("Cluster name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .focused($naming)
                    .onSubmit(finishRenaming)
                    .onExitCommand { model.renaming = nil }
                    .onChange(of: naming) { _, focused in if !focused { finishRenaming() } }
            } else {
                Text(cluster.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .onTapGesture(count: 2) { model.renaming = cluster.id }
                    .help("Double-click to rename; drag to move it")
                    .draggable(Drop.cluster + cluster.id) { DragChip(name: cluster.name, symbol: "rectangle.split.3x1") }
            }
            Spacer(minLength: 4)
            let unread = library.chats(on: cluster).reduce(0) { $0 + $1.unread }
            if unread > 0 { Count(unread) }
            Menu {
                Button("Add chats…") { model.sheet = .addChats(cluster: cluster.id, sub: nil) }
                Button("New sub-cluster") { model.renaming = library.addSubcluster(named: "", in: cluster.id) }
                Button("Rename") { model.renaming = cluster.id }
                Divider()
                Button("Move left") { library.move(cluster: cluster.id, to: index - 1) }.disabled(index == 0)
                Button("Move right") { library.move(cluster: cluster.id, to: index + 1) }.disabled(index == library.store.clusters.count - 1)
                Divider()
                Button("Delete cluster…", role: .destructive) { deleting = true }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(cluster.name) options")
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func startRenaming() {
        draft = cluster.name
        DispatchQueue.main.async { naming = true }
    }

    private func finishRenaming() {
        guard model.renaming == cluster.id else { return }
        library.rename(cluster: cluster.id, to: draft)
        model.renaming = nil
    }
}

/// A sub-cluster within a cluster's column: its name (double-click to rename), its new messages, and its chats.
struct SubclusterSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    let cluster: Cluster
    let sub: Subcluster
    /// Its column lit too while something's over it (a cluster dropped here takes the column's place).
    @Binding var column: Bool
    @Local private var draft = ""
    @Local private var dropping = false
    @FocusState private var naming: Bool

    var body: some View {
        let chats = library.chats(on: cluster, sub: sub.id)
        VStack(spacing: 1) {
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.system(size: 10)).foregroundStyle(.tertiary)
                if model.renaming == sub.id {
                    TextField("Sub-cluster name", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .focused($naming)
                        .onSubmit(finish)
                        .onExitCommand { model.renaming = nil }
                        .onChange(of: naming) { _, focused in if !focused { finish() } }
                } else {
                    Text(sub.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                        .onTapGesture(count: 2) { model.renaming = sub.id }
                        .help("Double-click to rename; drag to move it")
                        .draggable(Drop.sub + cluster.id + "|" + sub.id) { DragChip(name: sub.name, symbol: "folder") }
                }
                Spacer(minLength: 4)
                let unread = chats.reduce(0) { $0 + $1.unread }
                if unread > 0 { Count(unread) }
                Menu {
                    Button("Add chats…") { model.sheet = .addChats(cluster: cluster.id, sub: sub.id) }
                    Button("Rename") { model.renaming = sub.id }
                    Divider()
                    let at = cluster.subclusters.firstIndex { $0.id == sub.id } ?? 0
                    Button("Move up") { library.move(sub: sub.id, in: cluster.id, to: at - 1) }.disabled(at == 0)
                    Button("Move down") { library.move(sub: sub.id, in: cluster.id, to: at + 1) }.disabled(at == cluster.subclusters.count - 1)
                    Divider()
                    Button("Delete sub-cluster (its chats stay in \(cluster.name))", role: .destructive) { library.delete(sub: sub.id, in: cluster.id) }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("\(sub.name) options")
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            ForEach(chats) { chat in ChatRow(model: model, library: library, chat: chat, cluster: cluster, sub: sub.id) }
            if chats.isEmpty {
                Text("Drag chats here, or add them from its menu.").font(.system(size: 11)).foregroundStyle(.tertiary)
                    .padding(.leading, 26).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(dropping ? Color.accentColor.opacity(0.12) : .clear))
        .dropDestination(for: String.self) { items, _ in
            Drop.take(items, into: cluster, at: library.store.clusters.firstIndex { $0.id == cluster.id } ?? 0, sub: sub.id, library: library)
        } isTargeted: {
            dropping = $0
            column = $0
        }
        .onAppear { if model.renaming == sub.id { start() } }
        .onChange(of: model.renaming) { _, now in if now == sub.id { start() } }
    }

    private func start() {
        draft = sub.name
        DispatchQueue.main.async { naming = true }
    }

    private func finish() {
        guard model.renaming == sub.id else { return }
        library.rename(sub: sub.id, in: cluster.id, to: draft)
        model.renaming = nil
    }
}

/// What's dropped on a cluster's column or a sub-cluster: a chat dragged off a cluster ("cluster|chat"),
/// moved there; a cluster (`Drop.cluster`), put in that column's place; a sub-cluster (`Drop.sub`), put
/// in that sub-cluster's place (or at the end of the cluster dropped on). Nothing's moved onto where it is.
enum Drop {
    static let cluster = "@cluster|"
    static let sub = "@sub|"

    /// `onto`: dropped on a chat (it takes that one's place, in its list), not on the list itself.
    @MainActor static func take(_ items: [String], into cluster: Cluster, at index: Int, sub: String?, onto chat: String? = nil, library: Library) -> Bool {
        var moved = false
        for item in items {
            if item.hasPrefix(Self.cluster) {
                let id = String(item.dropFirst(Self.cluster.count))
                guard id != cluster.id, library.store.clusters.contains(where: { $0.id == id }) else { continue }
                library.move(cluster: id, to: index)
                moved = true
                continue
            }
            if item.hasPrefix(Self.sub) {
                let parts = item.dropFirst(Self.sub.count).split(separator: "|").map(String.init)
                // Not onto itself, nor onto its own cluster's column (it's already there).
                guard parts.count == 2, parts[1] != sub, !(sub == nil && parts[0] == cluster.id),
                      library.store.clusters.contains(where: { $0.id == parts[0] && $0.subclusters.contains { $0.id == parts[1] } })
                else { continue }
                library.move(sub: parts[1], from: parts[0], to: cluster.id, at: sub.flatMap { s in cluster.subclusters.firstIndex { $0.id == s } })
                moved = true
                continue
            }
            let parts = item.split(separator: "|").map(String.init)
            guard parts.count == 2, let source = library.store.clusters.first(where: { $0.id == parts[0] }), source.allChats.contains(parts[1]) else { continue }
            // Already in that list: moved only when it's dropped on another of its chats.
            if source.id == cluster.id, cluster.chats(in: sub).contains(parts[1]), chat == nil || chat == parts[1] { continue }
            // Onto a chat, at its place (so after it, coming from above it in the same list).
            library.move(chat: parts[1], from: source.id, to: cluster.id, sub: sub, at: chat.flatMap { cluster.chats(in: sub).firstIndex(of: $0) })
            moved = true
        }
        return moved
    }
}

/// What's seen under the pointer while a cluster or sub-cluster is dragged.
struct DragChip: View {
    let name: String
    let symbol: String

    var body: some View {
        Label(name, systemImage: symbol)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(Theme.column))
            .overlay(Capsule().strokeBorder(Theme.line))
    }
}

/// Swiping a chat's row to the left with two fingers, to reveal its Remove button (or, swiped far, to remove
/// it at once), as Apple's lists do. The trackpad's scrolls are watched app-wide: one that's mostly sideways
/// over a row moves that row; every other scroll goes on as it was. Only one row is open at a time.
@MainActor
final class Swipes: ObservableObject {
    static let shared = Swipes()
    /// How wide the Remove button is, and how far a swipe goes to remove at once.
    static let reveal: CGFloat = 84
    static let far: CGFloat = 190
    static let spring = Animation.spring(response: 0.32, dampingFraction: 0.86)

    /// The row open (its button showing), and the one being swiped now and how far.
    @Published var open: String?
    @Published private(set) var active: String?
    @Published private(set) var offset: CGFloat = 0
    private var hovered: String?
    private var removing: (() -> Void)?
    private var swiping: (() -> Void)?
    /// After a swipe, its trackpad's coasting is taken too (so it doesn't scroll the clusters sideways).
    private var coasting = false
    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let scroll = Scroll(phase: event.phase, momentum: event.momentumPhase, x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                inverted: event.isDirectionInvertedFromDevice)
            return MainActor.assumeIsolated { Swipes.shared.take(scroll) } ? nil : event
        }
    }

    /// The row under the pointer, and what removing it does.
    func hover(_ key: String?, remove: @escaping () -> Void) {
        if let key {
            hovered = key
            removing = remove
        } else if active == nil {
            hovered = nil
        }
    }

    /// A scroll's parts that matter here.
    struct Scroll: Sendable {
        var phase: NSEvent.Phase
        var momentum: NSEvent.Phase
        var x: CGFloat
        var y: CGFloat
        var inverted: Bool
    }

    /// Whether the scroll was a swipe it took.
    private func take(_ event: Scroll) -> Bool {
        // The row moves with the fingers, whichever way scrolling's set to go.
        let along = event.inverted ? event.x : -event.x
        if event.phase == .began {
            coasting = false
            let sideways = abs(event.x) > abs(event.y) * 1.5
            guard sideways, let hovered else {
                if open != nil { withAnimation(Self.spring) { open = nil } }
                return false
            }
            if open != hovered { withAnimation(Self.spring) { open = nil } }
            swiping = removing
            active = hovered
            offset = (open == hovered ? -Self.reveal : 0) + along
            offset = min(0, offset)
            return true
        }
        if active != nil, event.phase == .changed {
            // Past the button it gives a little, as Apple's do.
            let next = offset + along
            offset = min(0, next < -Self.far ? offset + along * 0.5 : next)
            return true
        }
        if let row = active, event.phase == .ended || event.phase == .cancelled {
            let gone = offset <= -Self.far
            let opened = !gone && offset < -Self.reveal / 2
            if gone { swiping?() }
            withAnimation(Self.spring) {
                open = opened ? row : nil
                active = nil
                offset = 0
            }
            coasting = true
            return true
        }
        if coasting, !event.momentum.isEmpty {
            if event.momentum == .ended { coasting = false }
            return true
        }
        return false
    }
}

/// A count of new messages.
struct Count: View {
    let count: Int
    init(_ count: Int) { self.count = count }

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 18, minHeight: 17)
            .background(Capsule().fill(Theme.unread))
    }
}

struct ChatRow: View {
    let model: AppModel
    @ObservedObject var library: Library
    let chat: Chat
    let cluster: Cluster
    /// The sub-cluster it's in (nil: the cluster's own).
    let sub: String?
    @ObservedObject var swipes = Swipes.shared
    @Local private var hovering = false
    @Local private var dropping = false

    /// Which row it is, for swiping (a chat can be in more than one cluster).
    var key: String { cluster.id + "|" + chat.id }
    var shift: CGFloat { swipes.active == key ? swipes.offset : swipes.open == key ? -Swipes.reveal : 0 }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Under the row, revealed as it's swiped left: taking it off the cluster, as Apple's lists do.
            if shift < 0 {
                Button(role: .destructive) { remove() } label: {
                    Label("Remove", systemImage: "minus.circle.fill").labelStyle(.titleAndIcon)
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: max(Swipes.reveal, -shift), alignment: .center)
                        .frame(maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.red))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(chat.name) from \(cluster.name)")
            }
            row.offset(x: shift)
        }
        // What slides off the row's left edge goes, as in Apple's lists.
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .padding(.leading, sub == nil ? 0 : 10)
        .onHover { over in
            hovering = over
            swipes.hover(over ? key : nil, remove: remove)
        }
    }

    private func remove() {
        withAnimation(Swipes.spring) {
            swipes.open = nil
            library.remove(chat: chat.id, from: cluster.id)
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            Circle().fill(chat.unread > 0 ? Theme.unread : .clear).frame(width: 8, height: 8)
            FaceCircle(library: library, chat: chat, size: 20)
            Text(chat.name).font(.system(size: 13, weight: chat.unread > 0 ? .semibold : .regular))
                .lineLimit(chat.isGroup ? nil : 1).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if chat.unread > 0 { Count(chat.unread) }
            else if let changed = chat.changed { Text(When.short(changed)).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 30)
        .padding(.vertical, chat.isGroup ? 2 : 0)
        .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Color(nsColor: .controlBackgroundColor).mix(with: .primary, by: 0.06) : Theme.column))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: dropping ? 2 : 0))
        .contentShape(Rectangle())
        // A swiped-open row's click just closes it, as in Apple's lists.
        .onTapGesture { if swipes.open == key { withAnimation(Swipes.spring) { swipes.open = nil } } else { model.open(chat) } }
        .draggable(cluster.id + "|" + chat.id)
        // Another chat dropped on it takes its place.
        .dropDestination(for: String.self) { items, _ in
            Drop.take(items, into: cluster, at: library.store.clusters.firstIndex { $0.id == cluster.id } ?? 0, sub: sub, onto: chat.id, library: library)
        } isTargeted: { dropping = $0 }
        .help(chat.unread > 0 ? "\(chat.unread) new: click to open in Messages" : "Click to open in Messages")
        .contextMenu {
            Button("Reply here…") { model.sheet = .chat(chat.id) }
            Button("Open in Messages") { model.open(chat) }
            // Elsewhere in this cluster (its own list, its sub-clusters), or to another cluster.
            let here = [(nil as String?, cluster.name)] + cluster.subclusters.map { (Optional($0.id), cluster.name + " › " + $0.name) }
            let places = here.filter { $0.0 != sub } .map { (cluster.id, $0.0, $0.1) }
                + library.store.clusters.filter { $0.id != cluster.id }.map { ($0.id, nil as String?, $0.name) }
            if !places.isEmpty {
                Menu("Move to") {
                    ForEach(places, id: \.2) { place in
                        Button(place.2) { library.move(chat: chat.id, from: cluster.id, to: place.0, sub: place.1) }
                    }
                }
            }
            if chat.isGroup { PhotoMenu(model: model, library: library, chat: chat) }
            Divider()
            Button("Remove from cluster") { library.remove(chat: chat.id, from: cluster.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chat.name + (chat.unread > 0 ? ", \(chat.unread) new" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.open(chat) }
    }
}

enum When {
    /// "3:41 PM" today, "Tue" this week, "Nov 3" before.
    static func short(_ date: Date) -> String {
        let calendar = Calendar.current, now = Date()
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 6 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// Choosing which chats are on a cluster: every chat in Messages, the most recent first.
struct AddChats: View {
    @ObservedObject var library: Library
    let clusterID: String
    /// Into one of its sub-clusters (nil: the cluster's own list).
    var sub: String? = nil
    @Local private var query = ""
    /// What was already there when the pane opened: not offered again (what's added while it's open stays,
    /// ticked, so it can be taken back).
    @Local private var already: Set<String>?
    @Environment(\.dismiss) private var dismiss

    var cluster: Cluster? { library.store.clusters.first { $0.id == clusterID } }

    /// Every chat to offer, most recent first: those in no other cluster, then those that are (with which).
    var found: (fresh: [Chat], elsewhere: [(Chat, String)]) {
        let words = query.lowercased().split(separator: " ").map { (text: $0, digits: $0.filter(\.isNumber)) }
        // A chat's numbers are put together only when a word has digits to look for.
        let numeric = words.contains { !$0.digits.isEmpty }
        let skip = already ?? []
        let offered = library.chats.filter { chat in
            guard !skip.contains(chat.id) else { return false }
            guard !words.isEmpty else { return true }
            let name = chat.name.lowercased(), digits = numeric ? chat.handles.joined(separator: " ").filter(\.isNumber) : ""
            return words.allSatisfy { name.contains($0.text) || (!$0.digits.isEmpty && digits.contains($0.digits)) }
        }
        let others = library.store.clusters.filter { $0.id != clusterID }.map { (name: $0.name, chats: Set($0.allChats)) }
        var fresh: [Chat] = [], elsewhere: [(Chat, String)] = []
        for chat in offered {
            let places = others.filter { $0.chats.contains(chat.id) }.map(\.name)
            if places.isEmpty { fresh.append(chat) } else { elsewhere.append((chat, places.joined(separator: ", "))) }
        }
        return (fresh, elsewhere)
    }

    var body: some View {
        let found = self.found
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Add to \(cluster.map { c in sub.flatMap { id in c.subclusters.first { $0.id == id } }.map { c.name + " › " + $0.name } ?? c.name } ?? "the cluster")")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            TextField("Search chats", text: $query).textFieldStyle(.roundedBorder)
            if !library.readable {
                Text("leitmotif can't read Messages yet, so there are no chats to choose from.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            List {
                ForEach(found.fresh) { chat in row(chat, elsewhere: nil) }
                if !found.elsewhere.isEmpty {
                    Section("Already in other clusters") {
                        ForEach(found.elsewhere, id: \.0.id) { chat, places in row(chat, elsewhere: places) }
                    }
                }
            }
            .listStyle(.inset)
            if found.fresh.isEmpty, found.elsewhere.isEmpty, library.readable {
                Text(query.isEmpty ? "Every chat is in it already." : "No chats match.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 440, height: 540)
        .onAppear { if already == nil { already = Set(sub.flatMap { cluster?.chats(in: $0) } ?? cluster?.allChats ?? []) } }
    }

    private func row(_ chat: Chat, elsewhere: String?) -> some View {
        let on = cluster?.chats(in: sub).contains(chat.id) ?? false
        return HStack(spacing: 8) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
            FaceCircle(library: library, chat: chat, size: 18)
            Text(chat.name).lineLimit(chat.isGroup ? nil : 1)
            Spacer()
            if let elsewhere { Text(elsewhere).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
            else if let changed = chat.changed { Text(When.short(changed)).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if on { library.remove(chat: chat.id, from: clusterID) } else { library.add(chat: chat.id, to: clusterID, sub: sub) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library

    var body: some View {
        ScrollView(.vertical) { page }.scrollIndicators(.automatic)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Settings").font(.system(size: 20, weight: .bold))
            Section(title: "Messages") {
                switch library.state {
                case .readable: Row(symbol: "checkmark.circle.fill", tint: .green, text: "leitmotif can read Messages (\(library.chats.count) chats).")
                case .notPermitted:
                    Row(symbol: "lock.fill", tint: .orange, text: "leitmotif needs Full Disk Access to read Messages' database. It only reads it. "
                        + "After turning it on, quit and reopen leitmotif.")
                    HStack {
                        Button("Open Full Disk Access") { model.openFullDiskAccess() }
                        Button("Quit and Reopen") { model.reopen() }
                    }
                case let .unexpected(why): Row(symbol: "exclamationmark.triangle.fill", tint: .orange, text: "Messages' database didn't read as expected: \(why)")
                case .unknown: Row(symbol: "hourglass", tint: .secondary, text: "Reading Messages…")
                }
            }
            Section(title: "Contacts") {
                switch model.contacts {
                case .authorized: Row(symbol: "checkmark.circle.fill", tint: .green, text: "Names come from Contacts.")
                case .notDetermined:
                    Row(symbol: "person.crop.circle", tint: .secondary, text: "Numbers are shown. leitmotif can show names from Contacts instead.")
                    Button("Use Contacts") { model.allowContacts() }
                default:
                    Row(symbol: "person.crop.circle.badge.xmark", tint: .secondary, text: "Contacts is off for leitmotif, so numbers are shown.")
                    Button("Open Contacts settings") { model.openContactsSettings() }
                }
            }
            Section(title: "On Messages") {
                Toggle("Show the notch on Messages' window while it's in front", isOn: Binding(get: { library.panel }, set: {
                    library.panel = $0
                    model.panelChanged()
                }))
                .font(.system(size: 12))
                Toggle("Open the clusters over Messages' list of chats", isOn: $library.dock)
                    .font(.system(size: 12))
                Toggle("Scroll Messages' list of chats to the one leitmotif opens", isOn: $library.reveal)
                    .font(.system(size: 12))
                if library.reveal, !MessagesSidebar.allowed {
                    Text("This needs Accessibility: macOS asks whether leitmotif may use it to scroll Messages' list.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Allow…") { MessagesSidebar.ask() }
                } else if library.reveal, let last = MessagesSidebar.last {
                    Text("Last time: " + last.rawValue + ".").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            #if !LEITMOTIF_NO_PC
            if let web = model.web { PCSection(web: web) }
            #endif
            Section(title: "leitmotif " + (AppModel.version ?? "")) {
                Toggle("Show leitmotif in the menu bar instead of the Dock", isOn: Binding(get: { library.menuBar }, set: {
                    library.menuBar = $0
                    model.placeChanged()
                }))
                .font(.system(size: 12))
                if AppModel.source == nil {
                    Text("This build doesn't know the folder it was built from, so it can't look for updates. Build it with ./build.sh.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Toggle("Look for updates once a week", isOn: $library.updates).font(.system(size: 12))
                    HStack {
                        Button("Check Now") { model.checkForUpdates() }.disabled(model.checking)
                        if case .behind = model.update { Button("Update") { model.runUpdate() } }
                        Text(updateStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 18)
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var updateStatus: String {
        if model.checking { return "Looking…" }
        switch model.update {
        case nil: return AppModel.commit.map { "Built from \($0)." } ?? ""
        case .upToDate: return "Up to date."
        case let .behind(changes): return "\(changes) change\(changes == 1 ? "" : "s") to take in."
        case let .failed(why): return "Couldn't look: \(why)."
        }
    }

    #if !LEITMOTIF_NO_PC
    /// Serving the clusters to the owner's PC, over their tailnet.
    struct PCSection: View {
        @ObservedObject var web: WebController

        var body: some View {
            Section(title: "Your PC") {
                Toggle("Show your clusters on your PC, in a browser", isOn: $web.isOn)
                    .font(.system(size: 12))
                Text("Only your own devices on Tailscale can reach it, and only a browser you've paired here. Your messages go nowhere else.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if web.isOn {
                    Row(symbol: web.status.hasPrefix("On") ? "checkmark.circle.fill" : "exclamationmark.circle", tint: web.status.hasPrefix("On") ? .green : .orange,
                        text: web.status)
                    if let address = web.address {
                        HStack(spacing: 8) {
                            Text(address).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(address, forType: .string)
                            }
                        }
                        if let numeric = web.numericAddress, numeric != address {
                            Text("or " + numeric).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    if let pairing = web.pairing {
                        if let paired = pairing.paired {
                            Row(symbol: "checkmark.circle.fill", tint: .green, text: "Paired: \(paired).")
                            Button("Pair another browser") { web.pair() }
                        } else if pairing.tries >= Pairing.mostTries {
                            Row(symbol: "xmark.circle.fill", tint: .orange, text: "That code was tried wrongly five times, so it no longer works.")
                            Button("Make a new code") { web.pair() }
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(pairing.code.prefix(3) + " " + pairing.code.suffix(3))
                                    .font(.system(size: 28, weight: .semibold, design: .monospaced))
                                    .textSelection(.enabled)
                                    .accessibilityLabel("Pairing code " + pairing.code.map(String.init).joined(separator: " "))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Open the address on your PC and type this code.").font(.system(size: 12))
                                    Text("It works once, for five minutes.").font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                            }
                            Button("Stop pairing") { web.stopPairing() }
                        }
                    } else {
                        Button("Pair a browser") { web.pair() }.disabled(web.address == nil)
                    }
                    if !web.browsers.isEmpty {
                        let names = web.browsers.map { $0.name + ", since " + $0.paired.formatted(date: .abbreviated, time: .omitted) }
                        Text("Paired: " + names.joined(separator: "; ")).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Forget paired browsers") { web.forgetBrowsers() }
                    }
                }
            }
        }
    }

    #endif

    struct Section<Content: View>: View {
        let title: String
        @ViewBuilder let content: Content
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                content
            }
        }
    }

    struct Row: View {
        let symbol: String
        let tint: Color
        let text: String
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
