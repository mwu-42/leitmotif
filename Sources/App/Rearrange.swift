import SwiftUI

/// Rearranging the notch's drawer by dragging, as an iPhone's home screen is rearranged: what's picked up lifts
/// and follows the pointer, a gap opens where it would go and the rest glide aside on a spring, and let go, it
/// settles into the gap. Chats move within and between a cluster's own list and its sub-clusters, or onto a
/// folded cluster or sub-cluster (in at its end); sub-clusters, among their cluster's, or onto another cluster;
/// clusters, among themselves.
/// Only the drawer changes while it's dragged; the library, once it's let go. One gesture, on the whole drawer
/// (one on what's dragged would end when it leaves its list), finds what it took hold of by where things are laid
/// out.
@MainActor
final class Rearrange: ObservableObject {
    nonisolated static let space = "drawer"
    /// Picked up on a lively spring, the rest gliding aside and the copy settling on calmer ones (the notch's own
    /// pop and the drawer's spread are of the same family).
    static let lift = Animation.spring(response: 0.26, dampingFraction: 0.68)
    static let glide = Animation.spring(response: 0.34, dampingFraction: 0.8)
    static let settle = Animation.spring(response: 0.3, dampingFraction: 0.86)

    /// A list things go in: a cluster's own chats, a sub-cluster's, (`subs`) a cluster's sub-clusters, or the
    /// clusters themselves.
    struct Place: Hashable {
        var cluster: String
        var sub: String? = nil
        var subs = false
        static let clusters = Place(cluster: "", subs: true)
    }

    /// Where something's laid out in the drawer: a chat or a sub-cluster in its list, a list (as somewhere to
    /// drop), something folded (a pile, to drop onto), or the gap.
    enum Spot: Hashable { case item(Place, String), list(Place), pile(Place), gap }

    struct Drag: Equatable {
        let id: String
        let from: Place
        /// Where it would go now: before `before` in `to` (nil: at its end), or onto a folded `pile`.
        var to: Place
        var before: String?
        var pile: Place?
        let size: CGSize
        /// Where in it the pointer took hold.
        let grab: CGSize
        enum Kind { case chat, sub, cluster }
        var kind: Kind { from == .clusters ? .cluster : from.subs ? .sub : .chat }
    }

    @Published private(set) var drag: Drag?
    /// What was just let go, for the update that puts it in its place: it's there already (under its copy), so
    /// it comes in without the spread's flourish.
    @Published private(set) var dropped: String?
    /// The pointer, and where the lifted copy settles once let go: watched by that copy alone, so the drawer is
    /// redrawn only when the gap moves, not as the pointer does.
    final class Lifted: ObservableObject {
        @Published var at: CGPoint = .zero
        @Published var settling: CGRect?
    }
    let lifted = Lifted()
    /// Where everything is, as laid out (not as it springs there). Not published: nothing's redrawn for it.
    var frames: [Spot: CGRect] = [:]

    /// What a list shows now: its own, less what's dragged, with the gap (nil) where it would go.
    func shown(_ ids: [String], in place: Place) -> [String?] {
        guard let drag, drag.from.subs == place.subs, (place == .clusters) == (drag.kind == .cluster),
              drag.kind == .cluster || place.cluster == drag.from.cluster || place.cluster == drag.to.cluster else { return ids }
        var list: [String?] = ids.filter { $0 != drag.id }
        if drag.pile == nil, drag.to == place { list.insert(nil, at: drag.before.flatMap { before in list.firstIndex { $0 == before } } ?? list.count) }
        return list
    }

    /// The drawer's gesture moved: taking hold of what's under where it started, then following the pointer.
    func moved(to point: CGPoint, from start: CGPoint) {
        if let drag {
            guard lifted.settling == nil else { return }
            lifted.at = point
            var next = drag
            target(&next, point)
            if next != drag { withAnimation(Self.glide) { self.drag = next } }
            return
        }
        // A face first (they're within sub-clusters), else a sub-cluster (they're within clusters), else a cluster.
        let held = [{ (place: Place) in !place.subs }, { $0.subs && $0 != .clusters }, { $0 == .clusters }].lazy.compactMap { kind in
            self.frames.first { if case let .item(place, _) = $0.key { kind(place) && $0.value.contains(start) } else { false } }
        }.first
        guard let held, case let .item(place, id) = held.key else { return }
        let frame = held.value
        let rest = items(in: place, besides: nil)
        let after = rest.firstIndex { $0.id == id }.flatMap { $0 + 1 < rest.count ? rest[$0 + 1].id : nil }
        lifted.settling = nil
        lifted.at = point
        // In the gap it leaves, so nothing moves till the pointer does; the copy lifts by itself.
        drag = Drag(id: id, from: place, to: place, before: after, pile: nil, size: frame.size,
                    grab: CGSize(width: start.x - frame.minX, height: start.y - frame.minY))
    }

    /// Let go: the copy settles into the gap (or into the pile it's over, shrinking away), then the library
    /// changes under it and the copy goes, with nothing left to move.
    func ended(library: Library) {
        guard let drag, lifted.settling == nil else { return }
        let into: CGRect
        if let pile = drag.pile, let folded = frames[.pile(pile)] {
            into = CGRect(x: folded.midX - drag.size.width / 2, y: folded.midY - drag.size.height / 2, width: drag.size.width, height: drag.size.height)
        } else {
            into = CGRect(origin: frames[.gap]?.origin ?? CGPoint(x: lifted.at.x - drag.grab.width, y: lifted.at.y - drag.grab.height), size: drag.size)
        }
        withAnimation(Self.settle) { lifted.settling = into }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
            guard let self, self.drag == drag else { return }
            // In one still update: the library changed, the copy gone, and what it covered in its place.
            self.put { Self.commit(drag, to: library); self.dropped = drag.id }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if self.dropped == drag.id { self.dropped = nil } }
        }
    }

    /// Put down where it was (the drawer folding, or gone).
    func cancel() { if drag != nil { put {} } }

    private func put(_ change: () -> Void) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            change()
            drag = nil
            lifted.settling = nil
        }
    }

    private static func commit(_ drag: Drag, to library: Library) {
        if drag.kind == .cluster {
            let rest = library.store.clusters.map(\.id).filter { $0 != drag.id }
            return library.move(cluster: drag.id, to: drag.before.flatMap { rest.firstIndex(of: $0) } ?? rest.count)
        }
        let target = drag.pile ?? drag.to
        guard let cluster = library.store.clusters.first(where: { $0.id == target.cluster }) else { return }
        // Where it goes among the rest of the list, as it is in the library (with any chats Messages no longer has).
        if drag.kind == .sub {
            let rest = cluster.subclusters.map(\.id).filter { $0 != drag.id }
            library.move(sub: drag.id, from: drag.from.cluster, to: target.cluster, at: drag.pile == nil ? drag.before.flatMap { rest.firstIndex(of: $0) } : nil)
        } else {
            let rest = cluster.chats(in: target.sub).filter { $0 != drag.id }
            library.move(chat: drag.id, from: drag.from.cluster, to: target.cluster, sub: target.sub,
                         at: drag.pile == nil ? drag.before.flatMap { rest.firstIndex(of: $0) } : nil)
        }
    }

    /// Where it would go with the pointer at `point`; unchanged where the pointer's over nothing to go in.
    private func target(_ drag: inout Drag, _ point: CGPoint) {
        drag.pile = nil
        // Clusters (and sub-clusters, below) by their middles, so a tall one and a short one don't swap straight back.
        if drag.kind == .cluster {
            drag.before = items(in: .clusters, besides: drag.id).first { $0.frame.midY > point.y }?.id
            return
        }
        // Onto something folded: a chat into any (in at its end); a sub-cluster, into another cluster.
        let piles = frames.compactMap { spot, frame -> (place: Place, frame: CGRect)? in
            guard case let .pile(place) = spot, frame.contains(point), drag.kind == .chat || (place.sub == nil && place.cluster != drag.from.cluster) else { return nil }
            return (place, frame)
        }
        if let pile = piles.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
            drag.pile = pile.place
            return
        }
        if drag.kind == .sub {
            // Among its cluster's sub-clusters, before the first whose middle is below the pointer.
            guard frames[.list(drag.from)]?.contains(point) == true else { return }
            drag.to = drag.from
            drag.before = items(in: drag.from, besides: drag.id).first { $0.frame.midY > point.y }?.id
            return
        }
        // The innermost list of chats under the pointer (a sub-cluster's is within its cluster's spread).
        let lists = frames.compactMap { spot, frame -> (place: Place, frame: CGRect)? in
            guard case let .list(place) = spot, !place.subs, frame.contains(point) else { return nil }
            return (place, frame)
        }
        guard let list = lists.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })?.place else { return }
        let rest = items(in: list, besides: drag.id)
        if let over = rest.firstIndex(where: { $0.frame.contains(point) }) {
            // Over a face, the gap takes its place: after it if the gap's before it in this list, before it otherwise.
            if drag.to == list, let gap = frames[.gap], (gap.minY, gap.minX) < (rest[over].frame.minY, rest[over].frame.minX) {
                drag.before = over + 1 < rest.count ? rest[over + 1].id : nil
            } else {
                drag.before = rest[over].id
            }
            drag.to = list
        } else if drag.to != list || rest.last.map({ point.y > $0.frame.maxY || (point.y > $0.frame.minY && point.x > $0.frame.maxX) }) ?? true {
            // Into another list, or past this one's last: at its end.
            drag.to = list
            drag.before = nil
        }
    }

    /// What's laid out in a list (but `besides`), in reading order.
    private func items(in place: Place, besides id: String?) -> [(id: String, frame: CGRect)] {
        frames.compactMap { spot, frame -> (id: String, frame: CGRect)? in
            guard case let .item(at, item) = spot, at == place, item != id else { return nil }
            return (item, frame)
        }
        .sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }
}

extension View {
    /// Keeps where it's laid out in the drawer, under each of `spots`, for rearranging.
    func spots(_ spots: [Rearrange.Spot], in rearrange: Rearrange) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Rearrange.space)) } action: { frame in
            for spot in spots { rearrange.frames[spot] = frame }
        }
        .onChange(of: spots) { old, new in for spot in old where !new.contains(spot) { rearrange.frames[spot] = nil } }
        .onDisappear { for spot in spots { rearrange.frames[spot] = nil } }
    }
}

/// Faces in rows of `columns`, a face's cell apart, each row as tall as its tallest: one layout (not a stack of
/// rows), so a face that moves to another row glides there.
struct FaceGrid: Layout {
    let columns: Int
    static let spacing = CGSize(width: 2, height: 6)
    typealias Rows = [(range: Range<Int>, height: CGFloat)]

    // Measured once for both sizing and placing.
    func makeCache(subviews: Subviews) -> Rows {
        stride(from: 0, to: subviews.count, by: columns).map { start in
            let range = start..<min(start + columns, subviews.count)
            return (range, range.map { subviews[$0].sizeThatFits(.unspecified).height }.max() ?? 0)
        }
    }

    func updateCache(_ cache: inout Rows, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache rows: inout Rows) -> CGSize {
        let across = min(columns, subviews.count)
        return CGSize(width: CGFloat(across) * Face.cell + CGFloat(max(0, across - 1)) * Self.spacing.width,
                      height: rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * Self.spacing.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache rows: inout Rows) {
        var y = bounds.minY
        for row in rows {
            for (column, index) in row.range.enumerated() {
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (Face.cell + Self.spacing.width), y: y), anchor: .topLeading, proposal: .unspecified)
            }
            y += row.height + Self.spacing.height
        }
    }
}

/// What's being dragged, lifted over the drawer under the pointer, or settling into its place.
struct LiftedCopy: View {
    @ObservedObject var rearrange: Rearrange
    @ObservedObject var lifted: Rearrange.Lifted
    let notch: NotchModel
    let model: AppModel
    let library: Library
    let columns: Int
    let faces: Namespace.ID
    @Local private var up = false

    var body: some View {
        if let drag = rearrange.drag {
            let settled = lifted.settling != nil, intoPile = settled && drag.pile != nil
            let origin = lifted.settling?.origin ?? CGPoint(x: lifted.at.x - drag.grab.width, y: lifted.at.y - drag.grab.height)
            copy(of: drag)
                .frame(width: drag.size.width, height: drag.size.height, alignment: .topLeading)
                .scaleEffect(intoPile ? 0.25 : up && !settled ? 1.08 : 1)
                .opacity(intoPile ? 0 : 1)
                .shadow(color: .black.opacity(up && !settled ? 0.22 : 0), radius: 12, y: 6)
                .offset(x: origin.x, y: origin.y)
                .allowsHitTesting(false)
                .onAppear { withAnimation(Rearrange.lift) { up = true } }
                .onDisappear { up = false }
        }
    }

    @ViewBuilder private func copy(of drag: Rearrange.Drag) -> some View {
        if drag.kind == .cluster {
            if let cluster = library.store.clusters.first(where: { $0.id == drag.id }) {
                ClusterStack(notch: notch, rearrange: rearrange, model: model, library: library, cluster: cluster, columns: columns, faces: faces, copy: true)
                    .background(RoundedRectangle(cornerRadius: 13).fill(NotchView.colour))
            }
        } else if drag.kind == .sub {
            if let cluster = library.store.clusters.first(where: { $0.id == drag.from.cluster }), let sub = cluster.subclusters.first(where: { $0.id == drag.id }) {
                ClusterStack(notch: notch, rearrange: rearrange, model: model, library: library, cluster: cluster, sub: sub, columns: columns, faces: faces, copy: true)
                    .background(RoundedRectangle(cornerRadius: 10).fill(NotchView.colour))
            }
        } else if let chat = library.chat(drag.id) {
            Face(notch: notch, model: model, library: library, chat: chat, place: drag.from, faces: faces, key: "", copy: true)
        }
    }
}
