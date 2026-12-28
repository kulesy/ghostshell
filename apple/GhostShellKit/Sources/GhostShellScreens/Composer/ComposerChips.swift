import GhostShellKit
import SwiftUI

/// The quotes and attachments above the box, each with a button that removes it. On the Mac they are the page's cards.
struct ComposerChips: View {
    let model: ComposerModel

    @Environment(\.chatHeight) private var chatHeight

    var body: some View {
        #if os(macOS)
        if !model.quotes.isEmpty || !model.attachments.isEmpty {
            // As the page's two lists, the quotes in a column and the attachments in a row. Together they scroll past a share of the chat's height, so a short window keeps its thread.
            // The page caps each list at 14rem and has no rule for a short window. Prompts waiting on an answer already take half the chat, so the chips leave them more room.
            let share = model.chat?.status?.pending.isEmpty == false ? 0.2 : 0.4
            HuggingScroll(minHeight: Self.minHeight, maxHeight: min(max(chatHeight * share, Self.minHeight), 2 * Self.maxHeight)) {
                VStack(spacing: 0) {
                    if !model.quotes.isEmpty {
                        VStack(spacing: Self.gap) { ForEach(model.quotes) { quote in QuoteChip(quote: quote, here: model.chat?.sessionID) { model.remove(quote) } } }
                            .padding([.horizontal, .top], Self.inset)
                    }
                    if !model.attachments.isEmpty {
                        ChipFlow(spacing: Self.gap, stretches: true) { attachmentChips }.padding([.horizontal, .top], Self.inset)
                    }
                }
            }
        }
        #else
        if !model.quotes.isEmpty || !model.attachments.isEmpty {
            // About two rows. Past that the chips scroll, and a small window shrinks the area before the box.
            HuggingScroll(minHeight: Self.minHeight, maxHeight: Self.maxHeight) {
                ChipFlow(spacing: Self.gap) {
                    ForEach(model.quotes) { quote in QuoteChip(quote: quote, here: model.chat?.sessionID) { model.remove(quote) } }
                    attachmentChips
                }
                .padding([.horizontal, .top], Self.inset)
            }
        }
        #endif
    }

    @ViewBuilder private var attachmentChips: some View {
        ForEach(model.attachments) { item in
            if item.isPicture { PictureChip(item: item) { model.remove(item) } } else { FileChip(item: item) { model.remove(item) } }
        }
    }

    #if os(macOS)
    private static let maxHeight = 14 * GhostMetrics.current.rem
    /// A picture chip, the tallest, and its inset, so even a short chat under a waiting prompt shows a whole chip.
    private static let minHeight = 6.75 * GhostMetrics.current.rem
    private static let inset = 0.75 * GhostMetrics.current.rem
    private static let gap = 0.5 * GhostMetrics.current.rem
    #else
    private static let maxHeight: CGFloat = 112
    private static let minHeight = chipHeight
    private static let inset: CGFloat = 0
    private static let gap: CGFloat = 8
    #endif
}

/// Lays the chips out left to right and starts a new line when the next one does not fit.
struct ChipFlow: Layout {
    let spacing: CGFloat
    /// Offers each chip its line's height, so one that can grow ends level with the tallest, as the page's wrapped rows do.
    var stretches = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let placed = arrange(in: proposal.width ?? .infinity, subviews)
        // Takes the whole width it was offered. Placed back in only its widest row, rounding can wrap one more chip than the height allowed for.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? placed.size.width
        return CGSize(width: width, height: placed.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = arrange(in: bounds.width, subviews)
        for (subview, origin) in zip(subviews, placed.origins) {
            let proposal = stretches ? ProposedViewSize(width: nil, height: placed.heights[origin.y]) : .unspecified
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: proposal)
        }
    }

    private func arrange(in width: CGFloat, _ subviews: Subviews) -> (origins: [CGPoint], heights: [CGFloat: CGFloat], size: CGSize) {
        var origins: [CGPoint] = []
        // Each line's height, by the line's top.
        var heights: [CGFloat: CGFloat] = [:]
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, lineHeight) = (0, y + lineHeight + spacing, 0) }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            heights[y] = lineHeight
            widest = max(widest, x - spacing)
        }
        return (origins, heights, CGSize(width: widest, height: y + lineHeight))
    }
}

private let chipHeight: CGFloat = 48

private struct RemoveButton: View {
    let label: String
    /// Sits on a picture, so the glyph gets a backing of its own and the 44pt touch area stays clear.
    var onPicture = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            #if os(macOS)
            Image(systemName: "xmark").font(.system(size: 0.6 * GhostMetrics.current.rem, weight: .bold)).foregroundStyle(Color.ghost.foreground)
                .frame(width: 1.5 * GhostMetrics.current.rem, height: 1.5 * GhostMetrics.current.rem)
                .background(Color.ghost.secondary, in: Circle())
                .contentShape(Circle())
            #else
            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.hierarchical).font(.system(size: 14))
                .background { if onPicture { Circle().fill(.regularMaterial) } }
            #endif
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #else
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .phoneIconTouch()
        #endif
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct PictureChip: View {
    let item: Attachment
    let remove: () -> Void
    private let rem = GhostMetrics.current.rem

    var body: some View {
        #if os(macOS)
        tile
            .frame(width: 5 * rem, height: 5 * rem)
            .clipShape(GhostCorner(GhostMetrics.current.lg))
            .padding(0.5 * rem)
            .background(Color.ghost.card, in: GhostCorner(GhostMetrics.current.xl))
            .overlay(GhostCorner(GhostMetrics.current.xl).strokeBorder(Color.ghost.border))
            .overlay(alignment: .topTrailing) { RemoveButton(label: "Remove \(item.name)", onPicture: true, action: remove).padding(0.75 * rem) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Image \(item.name)")
        #else
        tile
            .frame(width: chipHeight, height: chipHeight)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            .overlay(alignment: .topTrailing) {
                RemoveButton(label: "Remove \(item.name)", onPicture: true, action: remove)
                    .padding(2)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Image \(item.name)")
        #endif
    }

    private var tile: some View {
        ZStack {
            if let thumb = item.thumbnail {
                Image(decorative: thumb, scale: 1).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
            if item.working { ProgressView().controlSize(.small) }
        }
    }
}

private struct FileChip: View {
    let item: Attachment
    let remove: () -> Void
    private let rem = GhostMetrics.current.rem

    var body: some View {
        #if os(macOS)
        FileFace(name: item.name, line: item.working ? "Uploading" : ChatFiles.cardLine(name: item.name, size: item.size), working: item.working)
            .padding(EdgeInsets(top: 0.5 * rem, leading: 0.5 * rem, bottom: 0.5 * rem, trailing: 2.5 * rem))
            .frame(width: 14 * rem, alignment: .leading).frame(maxHeight: .infinity)
            .background(Color.ghost.card, in: GhostCorner(GhostMetrics.current.xl))
            .overlay(GhostCorner(GhostMetrics.current.xl).strokeBorder(Color.ghost.border))
            .overlay(alignment: .trailing) { RemoveButton(label: "Remove \(item.name)", action: remove).padding(.trailing, 0.5 * rem) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("File \(item.name)")
        #else
        HStack(spacing: 8) {
            ZStack {
                if item.working { ProgressView().controlSize(.small) } else { Image(systemName: "doc").foregroundStyle(.secondary) }
            }
            .frame(width: 32, height: 32)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.name).font(ChatStyle.small).lineLimit(1).truncationMode(.middle)
                Text(item.working ? "Uploading" : ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                    .font(ChatStyle.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 150, alignment: .leading)
            RemoveButton(label: "Remove \(item.name)", action: remove)
        }
        .padding(.horizontal, 8)
        .frame(height: chipHeight)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File \(item.name)")
        #endif
    }
}

private struct QuoteChip: View {
    let quote: Quote
    let here: String?
    let remove: () -> Void

    var body: some View {
        #if os(macOS)
        HStack(alignment: .top, spacing: 0.5 * rem) {
            PageIcon(.quote, size: 0.875 * rem).foregroundStyle(Color.ghost.mutedForeground).padding(.top, 0.3125 * rem)
            VStack(alignment: .leading, spacing: 0) {
                if quote.fromID != here {
                    Text("From \(quote.fromTitle.isEmpty ? "another session" : quote.fromTitle)")
                        .font(.geist(0.75 * rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1).frame(height: 1.25 * rem)
                }
                Text(verbatim: quote.text).font(Self.face.font).lineSpacing(Self.leading).lineLimit(2).padding(.vertical, Self.leading / 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 0.5 * rem, leading: 0.625 * rem, bottom: 0.5 * rem, trailing: 2.5 * rem))
        .overlay(alignment: .topTrailing) { RemoveButton(label: "Remove quote", action: remove).padding([.top, .trailing], 0.5 * rem) }
        .padding(1)
        .background(Color.ghost.card, in: GhostCorner(GhostMetrics.current.xl))
        .overlay(GhostCorner(GhostMetrics.current.xl).strokeBorder(Color.ghost.border))
        .help(quote.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quote: \(quote.text)")
        #else
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "quote.opening").font(ChatStyle.caption).foregroundStyle(.secondary).padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                if quote.fromID != here {
                    Text("From \(quote.fromTitle.isEmpty ? "another session" : quote.fromTitle)")
                        .font(ChatStyle.caption).fontWeight(.medium).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(verbatim: quote.text).font(ChatStyle.small).lineLimit(quote.fromID != here ? 1 : 2)
            }
            .frame(maxWidth: 220, alignment: .leading)
            RemoveButton(label: "Remove quote", action: remove)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(height: chipHeight)
        .background(Color.ghost.card, in: GhostCorner(GhostMetrics.current.xl))
        .overlay(GhostCorner(GhostMetrics.current.xl).strokeBorder(Color.ghost.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quote: \(quote.text)")
        #endif
    }

    #if os(macOS)
    private let rem = GhostMetrics.current.rem
    private static let face = GhostFace.sans(0.8125 * GhostMetrics.current.rem)
    /// What the page's 1.5 line height adds to the font's own line.
    private static let leading = 1.5 * face.size - face.lineHeight
    #endif
}
