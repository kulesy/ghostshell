import GhostShellKit
import SwiftUI

/// The page's inline name form: the row becomes a field with its text selected. Return saves, and so does leaving the field with a changed name.
/// An unchanged or empty name cancels, which `OrganiseModel.submitName` decides.
struct SidebarNameField: View {
    @Environment(OrganiseModel.self) private var organise
    let naming: OrganiseModel.Naming
    var heading = false
    /// The projects rail's field: a row of the rail, 2rem tall, with the text where the row names start.
    var rail = false
    @State private var text: String
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool
    @State private var hadFocus = false
    private let metrics = GhostMetrics.current

    init(naming: OrganiseModel.Naming, heading: Bool = false, rail: Bool = false) {
        self.naming = naming
        self.heading = heading
        self.rail = rail
        _text = State(initialValue: naming.text)
    }

    // The page's phone field is as tall as a row, with a 2px ring (its border and an inset ring) and rounded corners.
    // A session row's field takes the row less the 2pt gap the page leaves between rows, so the list does not move when it opens.
    #if os(iOS)
    private var box: RoundedRectangle { RoundedRectangle(cornerRadius: 6) }
    private let fill = Color.ghost.background
    #else
    private var box: GhostShape { GhostShape(GhostRadius.md) }
    @Environment(\.colorScheme) private var scheme
    // The page's dark `.input`: its input colour at 30%.
    private var fill: Color { scheme == .dark ? Color.ghost.input.opacity(0.3) : .clear }
    #endif
    /// The rail says what is being named, as the page's field does. The other fields keep their short prompt.
    private var label: String { rail ? naming.title : naming.prompt }
    private var font: Font {
        if rail { return .geist(0.875 * metrics.rem, relativeTo: .body) }
        return heading ? .geist(metrics.headingFont, weight: .semibold, relativeTo: .caption) : .geist(metrics.rowFont, relativeTo: .body)
    }
    private var boxHeight: CGFloat {
        #if os(iOS)
        heading ? metrics.target : metrics.row - 2
        #else
        rail ? 2 * metrics.rem : metrics.input
        #endif
    }
    private var verticalPadding: CGFloat {
        #if os(iOS)
        heading ? 4 : 1
        #else
        rail ? 0 : 4
        #endif
    }
    private var leadingPadding: CGFloat {
        #if os(macOS)
        rail ? 1.75 * metrics.rem - 1 : 8
        #else
        8
        #endif
    }

    /// Runs a turn after Return or the focus loss, so the row is not removed from the list while the keyboard is still resigning.
    private func commit(away: Bool) {
        Task { @MainActor in organise.submitName(text, away: away) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(label, text: $text, selection: $selection)
                .focused($focused)
                .font(font)
                .foregroundStyle(Color.ghost.sidebarForeground)
                .submitLabel(.done)
                .textFieldStyle(.plain)
                .onSubmit { commit(away: false) }
                .onEscape { organise.cancelName() }
                .onChange(of: text) { _, new in
                    if new.count > naming.limit { text = String(new.prefix(naming.limit)) }
                    organise.draft = text
                }
                .onChange(of: focused) { _, now in
                    if now { hadFocus = true } else if hadFocus { commit(away: true) }
                }
                .padding(.leading, leadingPadding)
                .padding(.trailing, 8)
                .frame(minHeight: boxHeight)
                .background(fill, in: box)
                .overlay(box.strokeBorder(Color.ghost.ring, lineWidth: 2))
                .accessibilityLabel(label)
            if let problem = organise.namingProblem {
                Text(problem).font(.geist(12, relativeTo: .caption)).foregroundStyle(Color.ghost.destructive)
            }
        }
        .padding(.vertical, verticalPadding)
        .padding(.trailing, rail ? 0 : metrics.touch ? 8 : heading ? 6 : 0)
        .frame(minHeight: rail ? 2 * metrics.rem : metrics.field)
        .onAppear {
            focused = true
        }
        // A row that leaves the list mid-save, say archived on another device, takes its field with it, so the name ends there and the footer comes back.
        .onDisappear { if organise.naming?.id == naming.id { organise.cancelName() } }
        .task {
            // The selection is ignored until the field has taken focus, so it is set a beat later.
            try? await Task.sleep(for: .milliseconds(200))
            selection = TextSelection(range: text.startIndex..<text.endIndex)
        }
    }
}
