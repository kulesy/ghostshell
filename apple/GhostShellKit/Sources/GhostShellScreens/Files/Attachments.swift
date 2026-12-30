import GhostShellKit
import SwiftUI

/// The pictures and files of a user message, or the pictures of a tool result.
struct AttachmentsView: View {
    let attachments: ChatAttachments
    let chat: ChatContext

    var body: some View {
        switch attachments.source {
        case .user:
            // The page's `.thumbs`: the files first, then the pictures, in one wrapping row with a 0.5rem gap.
            let pictures: [ChatPicture] = attachments.images.enumerated().map { n, image in
                n < attachments.sending.count
                    ? ChatPicture.sending(image.ref, base64: attachments.sending[n], alt: "Attached image")
                    : ChatPicture.ref(image.ref, alt: "Attached image")
            }
            let rem = GhostMetrics.current.rem
            ThumbsLayout {
                ForEach(ViewerRules.slots(files: attachments.files.count, pictures: pictures.count), id: \.self) { slot in
                    switch slot {
                    case .file(let index): FileCardView(file: attachments.files[index])
                    case .picture(let index):
                        PictureTile(store: store, picture: pictures[index], size: CGSize(width: 7.5 * rem, height: 5.5 * rem), radius: GhostRadius.xl,
                                    inset: 0.375 * rem + 1, label: pictures.count > 1 ? "View attached image \(index + 1) of \(pictures.count)" : "View attached image") {
                            store.show(pictures, at: index, widen: pictures[index].id)
                        }
                    }
                }
            }
        case .toolResult(let tool):
            toolTiles(tool)
        }
    }

    private var store: FilesStore { FilesSlot.store(chat) }

    private func toolTiles(_ tool: String) -> some View {
        let connectors = chat.session.connectors
        // A folded group lists the pictures of several tools, so each names its own.
        func source(_ index: Int) -> String {
            let name = attachments.imageTools.indices.contains(index) ? attachments.imageTools[index] : tool
            return name.isEmpty ? "a tool" : ChatFiles.toolSource(name, connectors: connectors)
        }
        let pictures = attachments.images.indices.map { ChatPicture.ref(attachments.images[$0].ref, alt: "Image from \(source($0))") }
        let total = pictures.count
        let rem = GhostMetrics.current.rem
        // The page's `.shots` margins, bar the left one, which the row sets.
        return ShotsLayout {
            ForEach(0..<min(total, ChatFiles.tiles), id: \.self) { index in
                let more = ChatFiles.overflow(total) > 0 && index == ChatFiles.tiles - 1
                PictureTile(store: store, picture: pictures[index], more: more ? "+\(ChatFiles.overflow(total))" : nil,
                            label: ChatFiles.tileLabel(index, of: total, source: source(index))) {
                    store.show(pictures, at: index, widen: pictures[index].id)
                }
            }
        }
        .padding(.top, 0.375 * rem).padding(.bottom, 0.25 * rem)
    }
}

/// The app's focus ring on a picture, as the composer draws it.
struct PictureRing<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        ZStack {
            shape.strokeBorder(Color.ghost.ring)
            shape.inset(by: -1.5).stroke(Color.ghost.ring.opacity(0.5), lineWidth: 3)
        }
    }
}

/// A picture as a small rounded tile that opens the viewer. `more` covers it with a count, for the last tile when there are more pictures than tiles.
/// A tile with no `size` takes the size its row gives it.
private struct PictureTile: View {
    let store: FilesStore
    let picture: ChatPicture
    var size: CGSize?
    var radius = GhostRadius.lg
    var more: String?
    /// The page's `.thumbs .thumb` padding, which sits the picture inside a card.
    var inset: CGFloat = 0
    let label: String
    let open: () -> Void
    private let rem = GhostMetrics.current.rem

    @State private var image: PlatformImage?
    @State private var failed = false
    @FocusState private var focused: Bool

    private var outer: GhostShape { GhostShape(radius) }
    /// Inside a padded card the picture keeps the page's `md` corner.
    private var shape: GhostShape { inset > 0 ? GhostShape(GhostRadius.md) : outer }

    var body: some View {
        Button(action: open) {
            backdrop
                .frame(width: size.map { $0.width - 2 * inset }, height: size.map { $0.height - 2 * inset })
                .overlay {
                    // The page fades the picture under the count to 35 percent of itself (`.thumb.more img`).
                    if let image { Image(platform: image).resizable().scaledToFill().opacity(more == nil ? 1 : 0.35) } else { placeholder }
                }
                .overlay { counter }
                .clipShape(shape)
                .padding(inset)
                .background(inset > 0 ? Color.ghost.card : .clear, in: outer)
                .overlay { if inset == 0 { outer.strokeBorder(Color.ghost.muted) } }.overlay(outer.strokeBorder(Color.ghost.border))
                .overlay { if focused { PictureRing(shape: outer) } }
                .contentShape(outer)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .onAppear { store.thumbShown(picture.id) }
        .onDisappear { store.thumbGone(picture.id) }
        .onChange(of: store.focusTurn) {
            guard store.focusBack == picture.id else { return }
            // The viewer's layer hands focus back to the window as it goes, so this waits for that.
            Task { try? await Task.sleep(for: .milliseconds(100)); focused = true }
        }
        .task(id: picture.id) {
            image = store.pictures.cached(picture.id)
            guard image == nil else { return }
            image = await store.pictures.image(picture)
            failed = image == nil
        }
    }

    private var backdrop: some View { Rectangle().fill(Color.ghost.muted) }

    /// The page draws the count in the mono font over the faded picture.
    @ViewBuilder private var counter: some View {
        if let more {
            Text(verbatim: more).font(.geistMono(rem, weight: .semibold)).monospacedDigit().foregroundStyle(Color.ghost.foreground)
        }
    }

    private var placeholder: some View {
        Image(systemName: failed ? "photo.badge.exclamationmark" : "photo").foregroundStyle(.tertiary)
    }
}

/// The page's `.shots` grid: four columns that share the row up to 6rem each, a 0.5rem gap, 4:3 tiles, never a second row.
private struct ShotsLayout: Layout {
    private static let gap = 0.5 * GhostMetrics.current.rem

    private func column(in width: CGFloat?) -> CGFloat { min(6 * GhostMetrics.current.rem, max(0, ((width ?? .infinity) - 3 * Self.gap) / 4)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let column = column(in: proposal.width)
        let count = CGFloat(subviews.count)
        return CGSize(width: count * column + (count - 1) * Self.gap, height: column * 3 / 4)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = column(in: bounds.width)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (column + Self.gap), y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: column, height: column * 3 / 4))
        }
    }
}

/// The page's `.thumbs`: rows to the trailing edge with a 0.5rem gap, cards up to 14rem, each card as tall as its row.
private struct ThumbsLayout: Layout {
    private static let gap = 0.5 * GhostMetrics.current.rem

    private struct Placed { var width: CGFloat; var rows: [(height: CGFloat, items: [(index: Int, size: CGSize)])] }

    private func placed(in limit: CGFloat?, _ subviews: Subviews) -> Placed {
        // A picture tile has a fixed size, so it answers with that whatever it is offered.
        func size(_ index: Int, _ width: CGFloat) -> CGSize { subviews[index].sizeThatFits(ProposedViewSize(width: min(14 * GhostMetrics.current.rem, width), height: nil)) }
        let box = ViewerRules.thumbs(natural: subviews.map { $0.sizeThatFits(.unspecified).width }, gap: Self.gap, limit: limit ?? .infinity) { size($0, $1).width }
        return Placed(width: box.width, rows: box.rows.map { row in
            let items = row.map { (index: $0, size: size($0, box.width)) }
            return (height: items.map(\.size.height).max() ?? 0, items: items)
        })
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let placed = placed(in: proposal.width, subviews)
        return CGSize(width: placed.width, height: placed.rows.reduce(0) { $0 + $1.height } + Self.gap * CGFloat(max(0, placed.rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in placed(in: proposal.width, subviews).rows {
            var x = bounds.maxX
            for item in row.items.reversed() {
                x -= item.size.width
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: item.size.width, height: row.height))
                x -= Self.gap
            }
            y += row.height + Self.gap
        }
    }
}

/// The inside of a file card: a square showing the extension, then the name with the kind and size under it. The composer's chips draw the same card.
struct FileFace: View {
    let name: String
    let line: String
    var working = false
    private let rem = GhostMetrics.current.rem

    var body: some View {
        HStack(spacing: 0.625 * rem) {
            ZStack {
                if working { ProgressView().controlSize(.small) } else { Text(verbatim: glyph).font(.geistMono(0.625 * rem, weight: .semibold)).tracking(0.02 * 0.625 * rem) }
            }
            .foregroundStyle(Color.ghost.mutedForeground)
            .frame(width: 2.25 * rem, height: 2.25 * rem)
            .background(Color.ghost.muted, in: GhostCorner(GhostMetrics.current.lg))
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name).font(.geist(0.875 * rem, weight: .medium)).lineLimit(1)
                Text(verbatim: line).font(.geist(0.75 * rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
            }
        }
    }

    private var glyph: String {
        let ext = ChatFiles.fileExtension(name).uppercased().prefix(4)
        return ext.isEmpty ? "FILE" : String(ext)
    }
}

/// A file a person sent. It is not openable, because it was never one of the chat's linked files.
private struct FileCardView: View {
    let file: ChatFile
    private let rem = GhostMetrics.current.rem

    var body: some View {
        FileFace(name: file.name, line: ChatFiles.cardLine(file))
            // The page's padding sits inside its 1px border.
            .padding(EdgeInsets(top: 0.5 * rem + 1, leading: 0.5 * rem + 1, bottom: 0.5 * rem + 1, trailing: 0.75 * rem + 1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color.ghost.card, in: GhostCorner(GhostMetrics.current.xl))
            .overlay(GhostCorner(GhostMetrics.current.xl).strokeBorder(Color.ghost.border))
            .help(file.path)
            .accessibilityElement(children: .combine)
    }
}

/// Marks a child of a `FlowLayout` that keeps its own width when the layout `fills`, such as a spinner beside buttons.
private struct FlowKeepsSize: LayoutValueKey { static let defaultValue = false }

extension View {
    func flowKeepsSize() -> some View { layoutValue(key: FlowKeepsSize.self, value: true) }
}

/// Wraps its children onto rows, each row to the leading or trailing edge or centred. With `fills` each row's children share its width equally, like a flex row of `flex: 1 1 0`,
/// except a child whose own width is more than its share, which keeps that width and leaves the rest to the others.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var alignment: HorizontalAlignment = .leading
    /// The gap between lines when it differs from the gap between items.
    var lineSpacing: CGFloat?
    var fills = false

    private var lineGap: CGFloat { lineSpacing ?? spacing }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(in: proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height } + lineGap * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(in: bounds.width, subviews) {
            var x = alignment == .trailing ? bounds.maxX - row.width : alignment == .center ? bounds.midX - row.width / 2 : bounds.minX
            for (index, size) in row.items {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineGap
        }
    }

    private struct Row {
        var items: [(Int, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(in width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            // A child wider than the whole row shrinks to it, as a flex item does.
            if size.width > width { size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if let last = rows.last, !last.items.isEmpty, last.width + spacing + size.width > width { rows.append(Row()) }
            rows[rows.count - 1].width += (rows[rows.count - 1].items.isEmpty ? 0 : spacing) + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            rows[rows.count - 1].items.append((index, size))
        }
        guard fills, width.isFinite else { return rows }
        return rows.map { grown($0, to: width, subviews) }
    }

    private func grown(_ row: Row, to width: CGFloat, _ subviews: Subviews) -> Row {
        let fixed = Set(row.items.indices.filter { subviews[row.items[$0].0][FlowKeepsSize.self] })
        var frozen = fixed
        var share: CGFloat = 0
        // A child wider than the share holds its own width, which shrinks what the others share. Repeat until none is wider.
        while true {
            let open = row.items.indices.filter { !frozen.contains($0) }
            guard !open.isEmpty else { return row }
            let used = frozen.reduce(spacing * CGFloat(row.items.count - 1)) { $0 + row.items[$1].1.width }
            share = max(0, width - used) / CGFloat(open.count)
            guard let wide = open.first(where: { row.items[$0].1.width > share }) else { break }
            frozen.insert(wide)
        }
        var out = row
        for n in row.items.indices where !frozen.contains(n) { out.items[n].1.width = share }
        out.width = width
        return out
    }
}
