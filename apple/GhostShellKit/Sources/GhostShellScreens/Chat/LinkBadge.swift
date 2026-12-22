import GhostShellKit
import SwiftUI

/// The path of a badge mark in the page's 24 unit box, drawn the way the page's icons are.
private struct LinkMarkShape: Shape {
    let mark: LinkMark

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var p = Path()
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { p.addEllipse(in: CGRect(x: rect.minX + (x - r) * k, y: rect.minY + (y - r) * k, width: 2 * r * k, height: 2 * r * k)) }
        func line(_ pts: (CGFloat, CGFloat)...) { p.move(to: at(pts[0].0, pts[0].1)); for pt in pts.dropFirst() { p.addLine(to: at(pt.0, pt.1)) } }
        switch mark {
        case .pull:
            circle(18, 18, 3); circle(6, 6, 3); line((6, 9), (6, 21))
            p.move(to: at(13, 6)); p.addLine(to: at(16, 6)); p.addQuadCurve(to: at(18, 8), control: at(18, 6)); p.addLine(to: at(18, 15))
        case .draft:
            circle(18, 18, 3); circle(6, 6, 3); line((6, 9), (6, 21)); line((18, 6), (18.01, 6))
        case .merge:
            circle(18, 18, 3); circle(6, 6, 3)
            p.move(to: at(6, 21)); p.addLine(to: at(6, 9)); p.addCurve(to: at(15, 18), control1: at(6, 13.97), control2: at(10.03, 18))
        case .closed:
            circle(6, 6, 3); circle(18, 18, 3); line((6, 9), (6, 21)); line((21, 3), (15, 9)); line((21, 9), (15, 3)); line((18, 11.5), (18, 15))
        case .issue: circle(12, 12, 10); circle(12, 12, 1)
        case .done: circle(12, 12, 10); line((9, 12), (11, 14), (15, 10))
        case .skip: circle(12, 12, 10); line((9, 15), (15, 9))
        }
        return p
    }
}

/// One of the seven marks, in the colour of the text around it.
struct LinkMarkView: View {
    let mark: LinkMark
    let side: CGFloat

    var body: some View {
        LinkMarkShape(mark: mark)
            .stroke(style: StrokeStyle(lineWidth: 2 * side / 24, lineCap: .round, lineJoin: .round))
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

/// The page's `.link-badge`: an outline pill with the state's mark and word. A hover of 0.7 seconds on it or on its link opens the card and leaving
/// closes it, unless the pointer reached the card. A click or tap opens it and keeps it, and a click on a card a hover opened keeps that one. `LinkCardRule` holds these rules.
struct LinkBadge: View {
    @Environment(AppModel.self) private var model
    let url: String
    /// The pointer is on the link's own text.
    var onLink = false
    @State private var rule = LinkCardRule()
    @State private var hovering = false
    @State private var pending: Task<Void, Never>?

    private var rem: CGFloat { GhostMetrics.current.rem }

    /// Stops the timer that is running, then starts the one the rule asked for.
    private func step(_ wait: LinkCardRule.Wait?) {
        pending?.cancel()
        pending = nil
        guard let wait else { return }
        pending = Task {
            try? await Task.sleep(for: .seconds(wait == .open ? LinkRules.open : LinkRules.close))
            if !Task.isCancelled { step(wait == .open ? rule.opened() : rule.closed()) }
        }
    }

    var body: some View {
        if let link = model.links.link(url), let badge = LinkRules.badge(link), let card = LinkRules.card(link) {
            Button { step(rule.clicked(at: Date())) } label: {
                HStack(spacing: 0.25 * rem) {
                    LinkMarkView(mark: badge.mark, side: 0.75 * rem).foregroundStyle(GroupTint.color(badge.tone))
                    Text(badge.word).font(.geist(0.75 * rem, weight: .medium)).lineLimit(1).fixedSize()
                }
                .foregroundStyle(Color.ghost.foreground)
                // The width is the one the line left room for, so a word that sets a hair wider cannot move the text after it.
                .frame(width: LinkBadgeSize.width(badge, rem: rem), height: LinkBadgeSize.height(rem: rem))
                .background(hovering ? Color.ghost.accent : .clear, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.ghost.border, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(badge.word), \(link.kind == "pull" ? "pull request" : "issue") status")
            #if os(macOS)
            .pointerStyle(.link)
            #endif
            .onHover { hovering = $0 }
            // One value for both, so going from the link to its badge is not a leave.
            .onChange(of: hovering || onLink) { _, inside in step(inside ? rule.entered() : rule.left()) }
            .popover(isPresented: Binding(get: { rule.isOpen }, set: { if !$0 { step(rule.dismissedBySystem(at: Date())) } }), arrowEdge: .top) {
                // The page's card floats over the text on a phone too, so the popover is kept where a compact width would make it a sheet.
                LinkCard(card: card)
                    .presentationCompactAdaptation(.popover)
                    .onHover { inside in step(inside ? rule.reachedCard() : rule.leftCard()) }
                    .task { if let client = model.client { await model.links.ask([url], client: client) } }
            }
        }
    }
}

/// The page's `.link-card`: the title, the repo, the state, a pull request's review and checks, and what to do next.
struct LinkCard: View {
    let card: LinkCardFace

    private var rem: CGFloat { GhostMetrics.current.rem }

    var body: some View {
        VStack(alignment: .leading, spacing: 0.5 * rem) {
            Text(verbatim: card.title).font(.geist(0.875 * rem, weight: .medium))
            Text(verbatim: card.repo).font(.geist(0.8125 * rem)).foregroundStyle(Color.ghost.mutedForeground).padding(.top, -0.375 * rem)
            HStack(spacing: 0.375 * rem) {
                LinkMarkView(mark: card.state.mark, side: rem)
                Text(card.state.word).font(.geist(0.875 * rem, weight: .medium))
            }
            .foregroundStyle(GroupTint.color(card.state.tone))
            if !card.facts.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 0.75 * rem, verticalSpacing: 0.125 * rem) {
                    ForEach(card.facts, id: \.name) { fact in
                        GridRow {
                            Text(fact.name).foregroundStyle(Color.ghost.mutedForeground)
                            Text(fact.word)
                        }
                    }
                }
                .font(.geist(0.875 * rem))
            }
            if let next = card.next {
                Text(verbatim: next.text).font(.geist(0.875 * rem, weight: .medium)).foregroundStyle(GroupTint.color(next.tone))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(rem)
        .frame(width: 20 * rem, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.label)
    }
}
