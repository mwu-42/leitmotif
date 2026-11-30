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
            switch library.state {
            case .notPermitted: AccessBanner(model: model, library: library)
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
            if library.store.clusters.isEmpty {
                NoClusters(model: model, library: library)
            } else {
                ClustersView(model: model, library: library)
            }
        }
        .frame(minWidth: 420, minHeight: 320)
        .background(Theme.window)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case let .addChats(cluster): AddChats(model: model, library: library, clusterID: cluster)
            case .settings: SettingsView(model: model, library: library)
            case let .chat(chat): ChatView(model: model, library: library, chatID: chat)
            }
        }
    }
}

enum Theme {
    static let window = Color(nsColor: .windowBackgroundColor)
    static let column = Color(nsColor: .controlBackgroundColor)
    static let line = Color.primary.opacity(0.08)
    static let unread = Color.accentColor
}

struct TopBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library

    var body: some View {
        HStack(spacing: 10) {
            Text("leitmotif").font(.system(size: 13, weight: .semibold))
            let unread = library.unreadOnClusters
            if unread > 0, library.readable { Text("\(unread) new").font(.system(size: 12)).foregroundStyle(.secondary) }
            Spacer()
            Button {
                model.renaming = library.addCluster(named: "")
            } label: { Label("New cluster", systemImage: "plus") }
            .help("Make a cluster: a group of chats, named as you like")
            Button { model.sheet = .settings } label: { Image(systemName: "gearshape") }
                .help("Settings: Messages, Contacts, your PC")
                .accessibilityLabel("Settings")
        }
        .buttonStyle(.borderless)
        .padding(.leading, 80) // the window's buttons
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
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library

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
    @ObservedObject var model: AppModel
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
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(library.store.clusters.enumerated()), id: \.element.id) { index, cluster in
                    ClusterColumn(model: model, library: library, cluster: cluster, index: index)
                }
            }
            .padding([.horizontal, .bottom], 16)
            .padding(.top, 4)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

struct ClusterColumn: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    let cluster: Cluster
    let index: Int
    @Local private var draft = ""
    @Local private var deleting = false
    @Local private var dropping = false
    @FocusState private var naming: Bool

    var chats: [Chat] { library.chats(on: cluster) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.5)
            ScrollView(.vertical) {
                VStack(spacing: 1) {
                    ForEach(chats) { chat in ChatRow(model: model, library: library, chat: chat, cluster: cluster) }
                    if chats.isEmpty {
                        Text(cluster.chats.isEmpty ? "No chats in this cluster yet." : library.readable ? "Its chats are gone from Messages." : "Its chats show once leitmotif can read Messages.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button { model.sheet = .addChats(cluster: cluster.id) } label: {
                        Label("Add chats", systemImage: "plus").font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .padding(4)
            }
        }
        .frame(width: 264)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.column))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(dropping ? Color.accentColor : Theme.line, lineWidth: dropping ? 2 : 1))
        .dropDestination(for: String.self) { items, _ in
            var moved = false
            for item in items {
                // Only a chat dragged off one of the clusters ("cluster|chat"), and not onto its own cluster.
                let parts = item.split(separator: "|").map(String.init)
                guard parts.count == 2, parts[0] != cluster.id, library.store.clusters.contains(where: { $0.id == parts[0] && $0.chats.contains(parts[1]) })
                else { continue }
                library.move(chat: parts[1], from: parts[0], to: cluster.id)
                moved = true
            }
            return moved
        } isTargeted: { dropping = $0 }
        .confirmationDialog("Delete the cluster “\(cluster.name)”?", isPresented: $deleting) {
            Button("Delete cluster", role: .destructive) { library.delete(cluster: cluster.id) }
        } message: { Text("Its chats stay in Messages.") }
        .onAppear { if model.renaming == cluster.id { startRenaming() } }
        .onChange(of: model.renaming) { _, now in if now == cluster.id { startRenaming() } }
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
                    .help("Double-click to rename")
            }
            Spacer(minLength: 4)
            let unread = chats.reduce(0) { $0 + $1.unread }
            if unread > 0 { Count(unread) }
            Menu {
                Button("Add chats…") { model.sheet = .addChats(cluster: cluster.id) }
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
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    let chat: Chat
    let cluster: Cluster
    @Local private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(chat.unread > 0 ? Theme.unread : .clear).frame(width: 8, height: 8)
            FaceCircle(library: library, chat: chat, size: 20)
            Text(chat.name).font(.system(size: 13, weight: chat.unread > 0 ? .semibold : .regular)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if chat.unread > 0 { Count(chat.unread) }
            else if let changed = chat.changed { Text(When.short(changed)).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.open(chat) }
        .draggable(cluster.id + "|" + chat.id)
        .help(chat.unread > 0 ? "\(chat.unread) new: click to open in Messages" : "Click to open in Messages")
        .contextMenu {
            Button("Reply here…") { model.sheet = .chat(chat.id) }
            Button("Open in Messages") { model.open(chat) }
            let others = library.store.clusters.filter { $0.id != cluster.id }
            if !others.isEmpty {
                Menu("Move to") {
                    ForEach(others) { other in
                        Button(other.name) { library.move(chat: chat.id, from: cluster.id, to: other.id) }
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
    static func short(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 6 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// Choosing which chats are on a cluster: every chat in Messages, the most recent first.
struct AddChats: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    let clusterID: String
    @Local private var query = ""
    @Environment(\.dismiss) private var dismiss

    var cluster: Cluster? { library.store.clusters.first { $0.id == clusterID } }

    var found: [Chat] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return library.chats }
        return library.chats.filter { chat in
            let name = chat.name.lowercased(), digits = chat.handles.joined(separator: " ").filter(\.isNumber)
            return words.allSatisfy { name.contains($0) || (!$0.filter(\.isNumber).isEmpty && digits.contains($0.filter(\.isNumber))) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Chats in \(cluster?.name ?? "the cluster")").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            TextField("Search chats", text: $query).textFieldStyle(.roundedBorder)
            if !library.readable {
                Text("leitmotif can't read Messages yet, so there are no chats to choose from.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            List(found) { chat in
                let on = cluster?.chats.contains(chat.id) ?? false
                HStack(spacing: 8) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                    Text(chat.name).lineLimit(1)
                    Spacer()
                    if let changed = chat.changed { Text(When.short(changed)).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if on { library.remove(chat: chat.id, from: clusterID) } else { library.add(chat: chat.id, to: clusterID) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
            .listStyle(.inset)
        }
        .padding(16)
        .frame(width: 440, height: 540)
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Settings").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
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
                Toggle("Show the clusters in a tab on Messages' window while it's in front", isOn: Binding(get: { library.panel }, set: {
                    library.panel = $0
                    model.panelChanged()
                }))
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
            }
            if let web = model.web { PCSection(web: web) }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(width: 460)
        .frame(minHeight: 300)
    }

    /// Serving the clusters to the owner's PC, over their tailnet.
    struct PCSection: View {
        @ObservedObject var web: WebController

        var body: some View {
            Section(title: "Your PC") {
                Toggle("Show your clusters on your PC, in a browser", isOn: Binding(get: { web.isOn }, set: { web.isOn = $0 }))
                    .toggleStyle(.checkbox)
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
