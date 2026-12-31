import GhostShellKit
import SwiftUI

// A Mac menu cannot hold a text field, so Move to and Nest under open the page's search list as a popover from the menu item.
// iOS keeps its native submenus (https://github.com/kulesy/ghostshell/pull/161), so everything here is macOS only.

/// Which view draws the popover for a finding: the session line the menu opened from, or the pick bar. A session drawn twice has two lines, and only the one the menu came from shows it.
struct FindAnchorKey: EnvironmentKey {
    static let defaultValue = OrganiseModel.Finding.Anchor.bar
}

extension EnvironmentValues {
    var findAnchor: OrganiseModel.Finding.Anchor {
        get { self[FindAnchorKey.self] }
        set { self[FindAnchorKey.self] = newValue }
    }
}

/// A menu item that opens the search list, or the page's native submenu where a menu cannot hold a field.
struct FindMenuItem<Native: View>: View {
    @Environment(OrganiseModel.self) private var organise
    @Environment(\.findAnchor) private var anchor
    let kind: OrganiseModel.Finding.Kind
    let subject: OrganiseModel.Finding.Subject
    @ViewBuilder var native: Native

    var body: some View {
        #if os(macOS)
        Button { organise.finding = OrganiseModel.Finding(kind: kind, subject: subject, anchor: anchor) } label: {
            if kind == .places { Label("Move to", page: .folderInput) } else { Label("Nest under", page: .indentIncrease) }
        }
        #else
        native
        #endif
    }
}

#if os(macOS)
extension View {
    /// Shows the search list for a finding anchored on `anchor`, beside the view.
    func findPopover(_ anchor: OrganiseModel.Finding.Anchor, _ organise: OrganiseModel) -> some View {
        popover(isPresented: Binding(
            get: { organise.finding?.anchor == anchor },
            set: { if !$0, organise.finding?.anchor == anchor { organise.finding = nil } }
        ), arrowEdge: .trailing) {
            if let finding = organise.finding { FindPanel(finding: finding).environment(organise) }
        }
    }
}

/// The page's menu search: a field over a list, with the first result lit as soon as something is typed.
private struct FindPanel: View {
    @Environment(OrganiseModel.self) private var organise
    let finding: OrganiseModel.Finding
    @State private var query = ""
    @State private var marked: Int?
    @State private var width: CGFloat?
    @State private var height: CGFloat?
    @State private var listHeight: CGFloat = 0
    @State private var still: CGPoint?
    @FocusState private var focused: Bool
    private let metrics = GhostMetrics.current

    private struct Choice: Identifiable {
        var id: String
        var label: String
        var value: String?
    }

    private struct Block: Identifiable {
        var heading: String?
        var choices: [Choice]
        var id: String { heading ?? "loose:\(choices.first?.id ?? "")" }
    }

    private var prompt: String { finding.kind == .places ? "Search places" : "Search sessions" }
    private var title: String { finding.kind == .places ? "Move to" : "Nest under" }
    private var typed: Bool { !FindRules.words(query).isEmpty }

    private var blocks: [Block] {
        switch finding.kind {
        case .places:
            let entries = organise.places(finding)
            if typed { return [Block(heading: nil, choices: FindRules.places(entries, query).map { Choice(id: $0.section, label: $0.label, value: $0.value) })] }
            return FindRules.blocks(entries).map { block in Block(heading: block.heading, choices: block.items.map { Choice(id: $0.section, label: $0.label) }) }
        case .nest:
            let rows = organise.parents(finding)
            let found = typed ? FindRules.sessions(rows, query) : rows
            return [Block(heading: nil, choices: found.map { Choice(id: $0.id, label: $0.title.isEmpty ? SidebarOutline.untitled : $0.title) })]
        }
    }

    var body: some View {
        let shown = blocks
        let flat = shown.flatMap(\.choices)
        VStack(spacing: 0) {
            search(flat)
            if typed && flat.isEmpty {
                Text("Nothing matches.")
                    .font(.geist(0.875 * metrics.rem, relativeTo: .body))
                    .foregroundStyle(Color.ghost.mutedForeground)
                    .padding(.horizontal, 0.5 * metrics.rem)
                    .padding(.vertical, 1.5 * metrics.rem)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                list(shown, flat)
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .frame(minWidth: width == nil ? 13.2 * metrics.rem : nil, maxWidth: width == nil ? 26 * metrics.rem : nil)
        .background(Color.ghost.popover)
        // The width and height stay what the full list opened with, so typing does not move the panel or the field, which the popover would re-centre as it shrank. The page's width is never under its search box's 13.2rem.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if width == nil, $0 > 0 { width = $0 } }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if height == nil, !typed, listHeight > 0, $0 > 0 { height = $0 } }
        .onChange(of: query) { _, _ in marked = typed ? 0 : nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func search(_ flat: [Choice]) -> some View {
        HStack(spacing: 0.5 * metrics.rem) {
            PageIcon(.search, size: metrics.rem).opacity(0.5).foregroundStyle(Color.ghost.foreground)
            TextField(prompt, text: $query)
                .fieldSurface(Color.ghost.popover)
                .textFieldStyle(.plain)
                .font(.geist(0.875 * metrics.rem, relativeTo: .body))
                .foregroundStyle(Color.ghost.foreground)
                .focused($focused)
                .onSubmit { if let marked, flat.indices.contains(marked) { organise.choose(finding, flat[marked].id) } }
                .onKeyPress(keys: [.upArrow]) { _ in marked = FindRules.step(flat.count, from: marked, .up); return .handled }
                .onKeyPress(keys: [.downArrow]) { _ in marked = FindRules.step(flat.count, from: marked, .down); return .handled }
                .onKeyPress(keys: [.home]) { _ in marked = FindRules.step(flat.count, from: marked, .first); return .handled }
                .onKeyPress(keys: [.end]) { _ in marked = FindRules.step(flat.count, from: marked, .last); return .handled }
                .onEscape { organise.finding = nil }
                .accessibilityLabel(prompt)
        }
        .padding(.horizontal, 0.75 * metrics.rem)
        .frame(height: 2.25 * metrics.rem)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ghost.border).frame(height: 1) }
        .onAppear {
            focused = true
            still = NSEvent.mouseLocation
        }
    }

    /// Rows move under a still pointer as the list narrows or scrolls, and that must not take the light from the keyboard.
    private func pointerMoved() -> Bool {
        let at = NSEvent.mouseLocation
        defer { still = at }
        return at != still
    }

    private func list(_ blocks: [Block], _ flat: [Choice]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { n, block in
                        if n > 0 && (block.heading != nil || blocks[n - 1].heading != nil) {
                            Rectangle().fill(Color.ghost.border).frame(height: 1).padding(.vertical, 0.25 * metrics.rem).padding(.horizontal, -0.25 * metrics.rem)
                        }
                        if let heading = block.heading {
                            Text(heading)
                                .font(.geist(0.6875 * metrics.rem, weight: .medium, relativeTo: .caption))
                                .textCase(.uppercase)
                                .tracking(0.08 * 0.6875 * metrics.rem)
                                .foregroundStyle(Color.ghost.mutedForeground)
                                .lineLimit(1)
                                .padding(.horizontal, 0.5 * metrics.rem)
                                .frame(height: 2 * metrics.rem, alignment: .leading)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(block.choices) { choice in row(choice, at: flat.firstIndex { $0.id == choice.id }) }
                    }
                }
                .padding(0.25 * metrics.rem)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, 24 * metrics.rem))
            .onChange(of: marked) { _, now in if let now, flat.indices.contains(now) { proxy.scrollTo(flat[now].id) } }
        }
    }

    private func row(_ choice: Choice, at n: Int?) -> some View {
        let lit = n != nil && n == marked
        return Button { organise.choose(finding, choice.id) } label: {
            HStack(spacing: 0.5 * metrics.rem) {
                Text(choice.label).lineLimit(1)
                Spacer(minLength: 0)
                if let value = choice.value {
                    Text(value).foregroundStyle(lit ? Color.ghost.popover.opacity(0.7) : Color.ghost.mutedForeground).lineLimit(1).truncationMode(.tail)
                }
            }
            .font(.geist(0.875 * metrics.rem, relativeTo: .body))
            .foregroundStyle(lit ? Color.ghost.popover : Color.ghost.foreground)
            .padding(.horizontal, 0.5 * metrics.rem)
            .frame(height: 2 * metrics.rem)
            .background(lit ? Color.ghost.foreground : .clear, in: GhostShape(GhostRadius.sm))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover { if case .active = $0, pointerMoved(), let n { marked = n } }
        .id(choice.id)
        .accessibilityLabel(choice.label)
        .accessibilityValue(choice.value ?? "")
    }
}
#endif
