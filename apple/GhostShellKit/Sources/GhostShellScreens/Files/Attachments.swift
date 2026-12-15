import GhostShellKit
import SwiftUI

/// The pictures and files of a user message, or the pictures of a tool result.
struct AttachmentsView: View {
    let attachments: ChatAttachments
    let chat: ChatContext

    var body: some View {
        switch attachments.source {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                if !attachments.images.isEmpty {
                    let pictures = attachments.images.map { ChatPicture.ref($0.ref, alt: "Attached image") }
                    FlowLayout(spacing: 6, alignment: .trailing) {
                        ForEach(pictures.indices, id: \.self) { index in
                            PictureTile(store: store, picture: pictures[index], size: CGSize(width: 120, height: 88), radius: GhostRadius.xl,
                                        label: pictures.count > 1 ? "View attached image \(index + 1) of \(pictures.count)" : "View attached image") {
                                store.show(pictures, at: index, widen: pictures[index].id)
                            }
                        }
                    }
                }
                if !attachments.files.isEmpty {
                    FlowLayout(spacing: 6, alignment: .trailing) {
                        ForEach(attachments.files.indices, id: \.self) { index in FileCardView(file: attachments.files[index]) }
                    }
                }
            }
        case .toolResult(let tool):
            toolTiles(tool)
        }
    }

    private var store: FilesStore { FilesSlot.store(chat) }

    private func toolTiles(_ tool: String) -> some View {
        let source = tool.isEmpty ? "a tool" : ChatFiles.toolSource(tool, connectors: chat.session.connectors)
        let pictures = attachments.images.map { ChatPicture.ref($0.ref, alt: "Image from \(source)") }
        let total = pictures.count
        let tiles = ForEach(0..<min(total, ChatFiles.tiles), id: \.self) { index in
            let more = ChatFiles.overflow(total) > 0 && index == ChatFiles.tiles - 1
            PictureTile(store: store, picture: pictures[index], size: macOr(CGSize(width: 92, height: 68), nil), more: more ? "+\(ChatFiles.overflow(total))" : nil,
                        label: ChatFiles.tileLabel(index, of: total, source: source)) {
                store.show(pictures, at: index, widen: pictures[index].id)
            }
        }
        #if os(macOS)
        return FlowLayout(spacing: 6) { tiles }
        #else
        // The page's `.shots` margins, bar the left one, which the row sets.
        return ShotsLayout { tiles }.padding(.top, 6).padding(.bottom, 4)
        #endif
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
    let label: String
    let open: () -> Void

    @State private var image: PlatformImage?
    @State private var failed = false

    // The page's tile has the small bevelled corner, and the phone rounds it at Safari's fallback radius.
    private var shape: GhostShape {
        #if os(macOS)
        GhostShape(GhostRadius.md)
        #else
        GhostShape(radius)
        #endif
    }

    var body: some View {
        Button(action: open) {
            backdrop
                .frame(width: size?.width, height: size?.height)
                .overlay {
                    // The page fades the picture under the count to 35 percent of itself (`.thumb.more img`).
                    if let image { Image(platform: image).resizable().scaledToFill().opacity(macOr(1, more == nil ? 1 : 0.35)) } else { placeholder }
                }
                .overlay { counter }
                .clipShape(shape)
                .overlay(shape.strokeBorder(.separator))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .task(id: picture.id) {
            image = store.pictures.cached(picture.id)
            guard image == nil else { return }
            image = await store.pictures.image(picture)
            failed = image == nil
        }
    }

    @ViewBuilder private var backdrop: some View {
        #if os(macOS)
        Rectangle().fill(.quaternary.opacity(0.6))
        #else
        Rectangle().fill(Color.ghost.muted)
        #endif
    }

    /// The phone draws the count as the page does, in the mono font over the faded picture. The Mac keeps its veil.
    @ViewBuilder private var counter: some View {
        if let more {
            #if os(macOS)
            ZStack {
                Color.black.opacity(0.5)
                Text(verbatim: more).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
            }
            #else
            Text(verbatim: more).font(.geistMono(16, weight: .semibold)).monospacedDigit().foregroundStyle(Color.ghost.foreground)
            #endif
        }
    }

    private var placeholder: some View {
        Image(systemName: failed ? "photo.badge.exclamationmark" : "photo").foregroundStyle(.tertiary)
    }
}

/// The page's `.shots` grid: four columns that share the row up to 6rem each, an 8pt gap, 4:3 tiles, never a second row.
private struct ShotsLayout: Layout {
    private static let gap: CGFloat = 8

    private func column(in width: CGFloat?) -> CGFloat { min(96, max(0, ((width ?? .infinity) - 3 * Self.gap) / 4)) }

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
            .padding(EdgeInsets(top: 0.5 * rem, leading: 0.5 * rem, bottom: 0.5 * rem, trailing: 0.75 * rem))
            .frame(width: 14 * rem, alignment: .leading)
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
            let size = subview.sizeThatFits(.unspecified)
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
